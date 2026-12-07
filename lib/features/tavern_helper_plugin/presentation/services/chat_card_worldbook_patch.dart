// 为角色卡世界书编辑准备无损草稿，并要求共享确认与可信最终发布门禁。
import 'dart:async';
import 'dart:convert';

import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_json.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_rules.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_resource_dto_mapper.dart';

import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';

/// Trusted UI confirmation for one exact prepared worldbook edit. The user
/// must see the complete before/after entry DTOs and explicitly accept that
/// a shared catalog resource will change.
typedef ChatCardWorldbookConfirm = FutureOr<bool> Function(
  ChatCardWorldbookPreparedEdit proposal, {
  required bool Function() isCurrent,
  required Future<void> revoked,
});

/// Trusted publication integration must invoke update exactly once; the
/// repository enforces the synchronous request gate and the two CAS revisions.
typedef ChatCardWorldbookGuardedPublisher =
    Future<ResourceCatalogSnapshot> Function({
      required int expectedCatalogRevision,
      required void Function() checkCurrent,
      required Future<ResourceCatalogSnapshot> Function() update,
    });

/// A prepared catalog or current-session binding change reviewed by native UI.
enum ChatCardWorldbookAction { update, create, delete, rebind, createAndBind }

/// Plans bounded entry edits, catalog management and real current-chat bindings.
/// Raw imported metadata is never accepted as script input.
/// Context identity must be the host's captured document/session activation
/// token. The current/operation guards must include monotonic revocation and
/// deadline checks, so leaving and returning to an equal selection cannot revive
/// authority. No wall-clock timeout or script-provided approval is invented here.
final class ChatCardWorldbookPatch {
  ChatCardWorldbookPatch({
    required this.repository,
    required this.currentContextIdentity,
    required this.currentSelection,
    required this.isCurrent,
    this.publishGuarded,
    Set<String> approvedCatalogBookIds = const {},
  }) : approvedCatalogBookIds = Set.unmodifiable(approvedCatalogBookIds);

  final ResourceCatalogRepository repository;
  final Object? Function() currentContextIdentity;
  final ChatResourceSelection Function() currentSelection;
  final bool Function() isCurrent;
  final ChatCardWorldbookGuardedPublisher? publishGuarded;
  final Set<String> approvedCatalogBookIds;

  /// Native host resolves reader aliases to a selected stable book ID, captures
  /// the read revision/context, and passes the same operation lease throughout.
  /// A fresh catalog is compared with BOTH revisions, so a stale public read can
  /// never silently replace a newer draft. Preparation performs no writes.
  Future<ChatCardWorldbookPreparedEdit> prepare({
    required Object contextIdentity,
    required ChatResourceSelection selection,
    required String bookId,
    required int expectedCatalogRevision,
    required int expectedBookRevision,
    required Object? entries,
    required bool Function() requestCurrent,
  }) async {
    void check() => _check(contextIdentity, selection, requestCurrent);
    check();
    if (!TavernProtocol.revision(expectedCatalogRevision) ||
        !TavernProtocol.revision(expectedBookRevision)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    if (selection.characterWorldbookId != bookId &&
        !selection.worldbookIds.contains(bookId) &&
        !approvedCatalogBookIds.contains(bookId)) {
      TavernProtocol.fail(TavernError.denied);
    }
    // Freeze untrusted input before the first asynchronous gap.
    final payload = TavernProtocol.copyJson(entries);
    if (payload is! List<Object?>) TavernProtocol.fail(TavernError.invalid);
    final snapshot = selection.effectiveCatalog(await repository.read());
    check();
    if (snapshot.revision != expectedCatalogRevision) _conflict();
    final books = snapshot.worldbooks.where((book) => book.id == bookId);
    if (books.length != 1) TavernProtocol.fail(TavernError.unavailable);
    final before = books.single;
    if (before.revision != expectedBookRevision) _conflict();
    final after = _map(before, payload);
    check();
    return ChatCardWorldbookPreparedEdit._(
      this,
      contextIdentity,
      selection,
      snapshot.revision,
      before,
      after,
      requestCurrent,
    );
  }

  /// 已由世界书导入器验证的完整文档仍须与当前会话冻结书及目录修订一致。
  Future<ChatCardWorldbookPreparedEdit> prepareDocument({
    required Object contextIdentity,
    required ChatResourceSelection selection,
    required Worldbook baseline,
    required Worldbook draft,
    required int expectedCatalogRevision,
    required bool Function() requestCurrent,
  }) async {
    void check() => _check(contextIdentity, selection, requestCurrent);
    check();
    if (selection.characterWorldbookId != baseline.id &&
        !selection.worldbookIds.contains(baseline.id) &&
        !approvedCatalogBookIds.contains(baseline.id)) {
      TavernProtocol.fail(TavernError.denied);
    }
    if (draft.id != baseline.id ||
        draft.name != baseline.name ||
        draft.revision != baseline.revision) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final current = selection.effectiveCatalog(await repository.read());
    check();
    if (current.revision != expectedCatalogRevision ||
        current.worldbooks
                .where((book) => book.id == baseline.id)
                .singleOrNull !=
            baseline) {
      _conflict();
    }
    return ChatCardWorldbookPreparedEdit._(
      this,
      contextIdentity,
      selection,
      expectedCatalogRevision,
      baseline,
      draft,
      requestCurrent,
    );
  }

  static const maxSparseBytes = 8 * 1024 * 1024;
  static const maxSparseEntries = 1000;
  static const maxSparseEntryBytes = 192 * 1024;

  /// Freeze every untrusted record against the unchanged per-frame JSON budget;
  /// the host-owned aggregate is separately bounded and never re-sent as a frame.
  static List<Map<String, Object?>> freezeSparse(Iterable<Object?> patches) {
    final result = <Map<String, Object?>>[];
    var bytes = 2;
    final uids = <int>{};
    for (final raw in patches) {
      final value = TavernProtocol.object(raw);
      final uid = value['uid'];
      if (uid is! int || uid < 0 || !uids.add(uid)) {
        TavernProtocol.fail(TavernError.invalid);
      }
      final size = utf8.encode(jsonEncode(value)).length;
      bytes += size + (result.isEmpty ? 0 : 1);
      if (size > maxSparseEntryBytes ||
          bytes > maxSparseBytes ||
          result.length >= maxSparseEntries) {
        TavernProtocol.fail(TavernError.limit);
      }
      result.add(value);
    }
    return List.unmodifiable(result);
  }

  /// Sparse field updates use the exact frozen reader book, not a freshly read
  /// revision attached to an old DTO. Neither planning nor chunk admission writes.
  Future<ChatCardWorldbookPreparedEdit> prepareSparse({
    required Object contextIdentity,
    required ChatResourceSelection selection,
    required Worldbook baseline,
    required int expectedCatalogRevision,
    required Iterable<Object?> patches,
    required bool Function() requestCurrent,
    bool allowAppend = false,
  }) async {
    void check() => _check(contextIdentity, selection, requestCurrent);
    check();
    if (!TavernProtocol.revision(expectedCatalogRevision) ||
        !TavernProtocol.revision(baseline.revision)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    if (selection.characterWorldbookId != baseline.id &&
        !selection.worldbookIds.contains(baseline.id) &&
        !approvedCatalogBookIds.contains(baseline.id)) {
      TavernProtocol.fail(TavernError.denied);
    }
    final payload = freezeSparse(patches);
    final snapshot = selection.effectiveCatalog(await repository.read());
    check();
    final books = snapshot.worldbooks.where((book) => book.id == baseline.id);
    if (snapshot.revision != expectedCatalogRevision ||
        books.length != 1 ||
        books.single != baseline) {
      _conflict();
    }
    final after = _mapSparse(baseline, payload, allowAppend: allowAppend);
    check();
    return ChatCardWorldbookPreparedEdit._(
      this,
      contextIdentity,
      selection,
      expectedCatalogRevision,
      baseline,
      after,
      requestCurrent,
    );
  }

  /// Catalog names are resolved by the native host from this exact snapshot.
  /// Unlike selected-book edits, management always requires a fresh UI decision.
  Future<ChatCardWorldbookPreparedEdit> prepareManagement({
    required Object contextIdentity,
    required ChatResourceSelection selection,
    required ResourceCatalogSnapshot baseline,
    required ChatCardWorldbookAction action,
    required String name,
    required Worldbook? original,
    required Iterable<Object?> entries,
    required bool Function() requestCurrent,
    ChatResourceSelection? nextSelection,
  }) async {
    void check() => _check(contextIdentity, selection, requestCurrent);
    check();
    if (name.trim().isEmpty || name.length > 4096 || name.contains('\u0000')) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final payload = freezeSparse(entries);
    final current = selection.effectiveCatalog(await repository.read());
    check();
    if (current.revision != baseline.revision ||
        (original != null &&
            current.worldbooks
                    .where((book) => book.id == original.id)
                    .singleOrNull !=
                original)) {
      _conflict();
    }
    Worldbook? result;
    if (action == ChatCardWorldbookAction.rebind) {
      if (nextSelection == null || payload.isNotEmpty) {
        TavernProtocol.fail(TavernError.invalid);
      }
      // A null original represents clearing the current-chat binding. The
      // session selection owner still publishes the exact next selection.
      result = original;
    } else if (action == ChatCardWorldbookAction.delete) {
      if (original == null || payload.isNotEmpty) {
        TavernProtocol.fail(TavernError.invalid);
      }
    } else {
      if (original == null &&
          current.worldbooks.any((book) => book.name == name)) {
        _conflict();
      }
      final base =
          original ??
          Worldbook(id: newOpaqueId(), name: name, entries: const []);
      final originalUids = TavernResourceDtoMapper.worldbookEntries(base)
          .map((entry) => entry['uid'])
          .toSet();
      final incomingUids = <int>{};
      final changes = <Map<String, Object?>>[];
      for (final (index, entry) in payload.indexed) {
        TavernProtocol.keys(entry, const {'uid', 'create'});
        final uid = entry['uid'];
        final fields = entry['create'];
        if (uid is! int ||
            fields is! Map<String, Object?> ||
            !incomingUids.add(uid)) {
          TavernProtocol.fail(TavernError.invalid);
        }
        changes.add(
          originalUids.contains(uid)
              ? {'uid': uid, ...fields, 'index': index}
              : {...entry, 'index': index},
        );
      }
      for (final uid in originalUids) {
        if (!incomingUids.contains(uid)) {
          changes.add({'uid': uid, 'remove': true});
        }
      }
      final draft = _mapSparse(base, changes, allowAppend: true);
      result = Worldbook(
        id: draft.id,
        name: draft.name,
        entries: draft.entries,
        source: draft.source,
        revision: original?.revision ?? 0,
      );
    }
    if (action == ChatCardWorldbookAction.createAndBind) {
      nextSelection = selection.withIds(ResourceKind.worldbook, [result!.id]);
    }
    check();
    return ChatCardWorldbookPreparedEdit._management(
      this,
      contextIdentity,
      selection,
      baseline.revision,
      original,
      result,
      requestCurrent,
      action,
      nextSelection,
    );
  }

  /// Call ONLY from trusted UI after displaying this exact draft and explicitly
  /// confirming that the selected shared book affects other sessions too.
  /// Never derive this boolean from script JSON or an existing read permission.
  ChatCardWorldbookApproval approve(
    ChatCardWorldbookPreparedEdit edit, {
    required bool confirmedSharedMutation,
  }) {
    _checkEdit(edit);
    if (!confirmedSharedMutation) TavernProtocol.fail(TavernError.denied);
    return ChatCardWorldbookApproval._(edit);
  }

  /// One attempt per prepared edit. Missing final-publication integration fails
  /// closed BEFORE calling the repository; there is deliberately no fallback.
  /// Revocation after an unsafe publisher starts IO cannot roll back a write.
  /// A stale/error result never claims the catalog was restored or unchanged.
  Future<ResourceCatalogSnapshot> commit(
    ChatCardWorldbookPreparedEdit edit, {
    required ChatCardWorldbookApproval approval,
    Future<void> Function(
      ChatResourceSelection selection,
      void Function() checkCurrent,
    )?
    publishBinding,
    void Function(ResourceCatalogSnapshot snapshot)? onCatalogPublished,
    Future<void> Function(
      ChatResourceSelection selection,
      void Function() checkCurrent,
    )?
    publishSession,
  }) async {
    _checkEdit(edit);
    if (!identical(approval._edit, edit) || approval._revoked) {
      TavernProtocol.fail(TavernError.denied);
    }
    if (edit._attempted) TavernProtocol.fail(TavernError.denied);
    edit._attempted = true;
    final publish = publishGuarded;
    void check() {
      _checkEdit(edit);
      if (approval._revoked) TavernProtocol.fail(TavernError.stale);
    }

    check();
    final current = edit.selection.effectiveCatalog(await repository.read());
    check();
    final original = edit.originalBook;
    final books = current.worldbooks.where((book) => book.id == original?.id);
    if (current.revision != edit.catalogRevision ||
        (original != null && (books.length != 1 || books.single != original))) {
      _conflict();
    }
    if (publishSession != null) {
      if (!edit.hasChanges) return current;
      var selection = edit.nextSelection ?? edit.selection;
      if (edit.action != ChatCardWorldbookAction.rebind) {
        final bodies = edit.selection.bodyOverrides;
        final hidden = edit.selection.hiddenResourceIds.toSet();
        final targetId = edit.resultBook?.id ?? edit.before.id;
        final saved = edit.resultBook?.withRevision(
          (original?.revision ?? 0) + 1,
        );
        if (saved == null) {
          hidden.add(targetId);
          selection = selection.withIds(
            ResourceKind.worldbook,
            selection.worldbookIds.where((id) => id != targetId),
          );
          if (selection.characterWorldbookId == targetId) {
            selection = selection.withCharacterWorldbook(null);
          }
        } else {
          hidden.remove(targetId);
        }
        selection = selection.withBodies(
          ResourceCatalogSnapshot(
            revision: current.revision + 1,
            presets: bodies?.presets ?? const [],
            worldbooks: [
              for (final book in bodies?.worldbooks ?? const <Worldbook>[])
                if (book.id != targetId) book,
              ?saved,
            ],
            regexRules: bodies?.regexRules ?? const [],
          ),
          hiddenResourceIds: hidden,
        );
      }
      // 正文、隐藏与绑定由同一会话 CAS 一次落盘，不调用共享目录写入。
      await publishSession(selection, check);
      return selection.effectiveCatalog(current);
    }
    if (edit.nextSelection != null && publishBinding == null) {
      TavernProtocol.fail(TavernError.unavailable);
    }
    // An unchanged round trip needs no publication or revision churn.
    if (!edit.hasChanges) return current;
    if (edit.action == ChatCardWorldbookAction.rebind) {
      await publishBinding!(edit.nextSelection!, check);
      return current;
    }
    if (publish == null) TavernProtocol.fail(TavernError.unavailable);
    var invoked = false;
    var finished = false;
    ResourceCatalogSnapshot? updated;
    try {
      final result = await publish(
        expectedCatalogRevision: edit.catalogRevision,
        checkCurrent: check,
        update: () async {
          check();
          if (invoked || finished) TavernProtocol.fail(TavernError.denied);
          invoked = true;
          updated = await switch (edit.action) {
            ChatCardWorldbookAction.create ||
            ChatCardWorldbookAction.createAndBind => repository.addGuarded(
              edit.after,
              expectedRevision: edit.catalogRevision,
              checkCurrent: check,
            ),
            ChatCardWorldbookAction.delete => repository.deleteGuarded(
              edit.before,
              expectedRevision: edit.catalogRevision,
              checkCurrent: check,
            ),
            ChatCardWorldbookAction.update => repository.updateGuarded(
              edit.after,
              expectedRevision: edit.catalogRevision,
              checkCurrent: check,
            ),
            ChatCardWorldbookAction.rebind => throw StateError('invalid'),
          };
          // The repository checked the lease synchronously at publication.
          // A returned snapshot is committed, even if its transport now closes.
          return updated!;
        },
      );
      // Do not accept a publisher's fabricated success without the CAS result.
      if (!invoked || !identical(updated, result)) {
        TavernProtocol.fail(TavernError.unavailable);
      }
      final target = edit.resultBook ?? edit.before;
      final saved = result.worldbooks.where((book) => book.id == target.id);
      if (result.revision <= edit.catalogRevision ||
          (edit.action == ChatCardWorldbookAction.delete
              ? saved.isNotEmpty
              : saved.length != 1 ||
                    saved.single.revision <=
                        (edit.originalBook?.revision ?? 0) ||
                    saved.single !=
                        edit.after.withRevision(saved.single.revision))) {
        TavernProtocol.fail(TavernError.unavailable);
      }
      // Catalog and session selection have different durable owners. Record
      // this real publication before a subsequent binding can fail or revoke.
      onCatalogPublished?.call(result);
      if (edit.nextSelection != null) {
        await publishBinding!(edit.nextSelection!, check);
      }
      return result;
    } finally {
      finished = true;
    }
  }

  void _checkEdit(ChatCardWorldbookPreparedEdit edit) {
    if (!identical(edit._owner, this)) TavernProtocol.fail(TavernError.denied);
    if (edit._revoked) TavernProtocol.fail(TavernError.stale);
    try {
      _check(edit._contextIdentity, edit.selection, edit._requestCurrent);
    } on TavernFailure {
      edit._revoked = true;
      rethrow;
    }
  }

  void _check(
    Object identity,
    ChatResourceSelection selection,
    bool Function() requestCurrent,
  ) {
    var current = false;
    try {
      current =
          isCurrent() &&
          requestCurrent() &&
          identical(currentContextIdentity(), identity) &&
          currentSelection() == selection;
    } catch (_) {
      // A failing authority provider is never permission to publish.
    }
    if (!current) TavernProtocol.fail(TavernError.stale);
  }
}

/// Native review data only; do not serialize these source-bearing models to JS.
final class ChatCardWorldbookPreparedEdit {
  ChatCardWorldbookPreparedEdit._(
    this._owner,
    this._contextIdentity,
    this.selection,
    this.catalogRevision,
    Worldbook before,
    Worldbook after,
    this._requestCurrent,
  ) : originalBook = before,
      resultBook = after,
      action = ChatCardWorldbookAction.update,
      isManagement = false,
      nextSelection = null;

  ChatCardWorldbookPreparedEdit._management(
    this._owner,
    this._contextIdentity,
    this.selection,
    this.catalogRevision,
    this.originalBook,
    this.resultBook,
    this._requestCurrent,
    this.action,
    this.nextSelection,
  ) : isManagement = true;
  final ChatCardWorldbookPatch _owner;
  final Object _contextIdentity;
  final ChatResourceSelection selection;
  final int catalogRevision;
  final Worldbook? originalBook;
  final Worldbook? resultBook;
  final ChatCardWorldbookAction action;
  final bool isManagement;
  final ChatResourceSelection? nextSelection;
  Worldbook get before => originalBook ?? (throw StateError('invalid'));
  Worldbook get after => resultBook ?? (throw StateError('invalid'));
  final bool Function() _requestCurrent;
  bool _attempted = false;
  bool _revoked = false;
  bool get hasChanges =>
      originalBook != resultBook ||
      (nextSelection != null && nextSelection != selection);
  void revoke() => _revoked = true;
}

/// Opaque approval bound to one exact prepared draft, not a reusable grant.
final class ChatCardWorldbookApproval {
  ChatCardWorldbookApproval._(this._edit);
  final ChatCardWorldbookPreparedEdit _edit;
  bool _revoked = false;
  void revoke() => _revoked = true;
}

Worldbook _mapSparse(
  Worldbook before,
  List<Map<String, Object?>> payload, {
  required bool allowAppend,
}) {
  _checkProvenance(before);
  final original = TavernResourceDtoMapper.worldbookEntries(before);
  final byUid = <int, Map<String, Object?>>{};
  final additions = <(int, Map<String, Object?>)>[];
  final removed = <int>{};
  final positions = <int, int>{};
  final originalUids = original.map((entry) => entry['uid']).toSet();
  final addedUids = <int>{};
  for (final patch in payload) {
    final uid = patch['uid']! as int;
    if (patch.containsKey('remove') || patch.containsKey('index')) {
      if (!allowAppend) TavernProtocol.fail(TavernError.unavailable);
      if (patch.containsKey('remove')) {
        TavernProtocol.keys(patch, const {'uid', 'remove'});
        if (patch['remove'] != true) TavernProtocol.fail(TavernError.invalid);
        removed.add(uid);
        continue;
      }
      final position = patch['index'];
      if (position is! int || position < 0) {
        TavernProtocol.fail(TavernError.invalid);
      }
      positions[uid] = position;
    }
    final fieldsPatch = {...patch}..remove('index');
    if (!fieldsPatch.containsKey('create')) {
      byUid[uid] = fieldsPatch;
      continue;
    }
    if (!allowAppend) TavernProtocol.fail(TavernError.unavailable);
    TavernProtocol.keys(fieldsPatch, const {'uid', 'create'});
    final fields = fieldsPatch['create'];
    if (originalUids.contains(uid) ||
        !addedUids.add(uid) ||
        fields is! Map<String, Object?>) {
      TavernProtocol.fail(TavernError.invalid);
    }
    additions.add((uid, fields));
  }
  if (!originalUids.containsAll(removed)) {
    TavernProtocol.fail(TavernError.invalid);
  }
  if (before.entries.length - removed.length + additions.length >
      ResourceCatalogLimits.entries) {
    TavernProtocol.fail(TavernError.limit);
  }
  final entries = <WorldbookEntry>[];
  final expected = <Map<String, Object?>>[];
  for (var index = 0; index < original.length; index++) {
    final dto = original[index];
    if (removed.contains(dto['uid'])) continue;
    final patch = byUid.remove(dto['uid']);
    final next = patch == null ? dto : _mergeSparse(dto, patch);
    entries.add(
      patch == null
          ? before.entries[index]
          : _entry(before.entries[index], dto, next),
    );
    expected.add(next);
  }
  if (byUid.isNotEmpty) TavernProtocol.fail(TavernError.invalid);
  final source = additions.isEmpty
      ? before.source
      : _appendEntries(before, additions, entries, expected);
  if (positions.isNotEmpty) {
    final ordered = <int, (WorldbookEntry, Map<String, Object?>)>{};
    if (positions.length != entries.length) {
      TavernProtocol.fail(TavernError.invalid);
    }
    for (var index = 0; index < entries.length; index++) {
      final position = positions[expected[index]['uid']];
      if (position == null ||
          position >= entries.length ||
          ordered.containsKey(position)) {
        TavernProtocol.fail(TavernError.invalid);
      }
      ordered[position] = (entries[index], expected[index]);
    }
    entries.clear();
    expected.clear();
    for (var index = 0; index < ordered.length; index++) {
      entries.add(ordered[index]!.$1);
      expected.add(ordered[index]!.$2);
    }
  }
  var after = Worldbook(
    id: before.id,
    name: before.name,
    entries: entries,
    source: source,
    revision: before.revision,
  );
  if (removed.isNotEmpty || positions.isNotEmpty) {
    after = _freezeStructuralSource(after, expected);
  }
  switch (checkWorldbook(after)) {
    case WorldbookProblem.invalid:
      TavernProtocol.fail(TavernError.invalid);
    case WorldbookProblem.tooLarge:
      TavernProtocol.fail(TavernError.limit);
    case null:
      if (!_same(TavernResourceDtoMapper.worldbookEntries(after), expected)) {
        TavernProtocol.fail(TavernError.invalid);
      }
      return after;
  }
}

/// Freeze public UIDs before deleting or reordering native entries. Rebuild only
/// source membership/order from the lossless exporter; keep every Nyx identity,
/// compatibility strategy and unknown source field belonging to retained entries.
Worldbook _freezeStructuralSource(
  Worldbook after,
  List<Map<String, Object?>> expected,
) {
  final root = exportStWorldbookDocument(after);
  final book = stWorldbookIn(root)!;
  final rawEntries = book['entries'];
  final values = <(String, Map<String, dynamic>)>[
    if (rawEntries is Map<String, dynamic>)
      for (final item in rawEntries.entries)
        if (item.value is Map<String, dynamic>)
          (item.key, item.value as Map<String, dynamic>),
    if (rawEntries is List<dynamic>)
      for (final (index, value) in rawEntries.indexed)
        if (value is Map<String, dynamic>) ('$index', value),
  ];
  if (values.length != after.entries.length) {
    TavernProtocol.fail(TavernError.invalid);
  }
  for (var index = 0; index < values.length; index++) {
    final raw = values[index].$2;
    final uid = expected[index]['uid'];
    raw[rawEntries is List ? 'id' : 'uid'] = uid;
    if (raw.containsKey('uid')) raw['uid'] = uid;
  }
  final document = jsonEncode(root);
  // Enforce the same byte/node limits used for persisted imported sources.
  readWorldbookDocument(document);
  return Worldbook(
    id: after.id,
    name: after.name,
    revision: after.revision,
    source: WorldbookSource(
      document: document,
      projectedName: after.name,
      bookSettings: worldbookBookSettingsFromBook(book),
    ),
    entries: [
      for (var index = 0; index < values.length; index++)
        after.entries[index].copyWith(
          compatibility: after.entries[index].compatibility.copyWith(
            document: () => jsonEncode(values[index].$2),
            sourceKey: () => values[index].$1,
          ),
        ),
    ],
  );
}

/// Persist newly assigned compatibility UIDs without taking raw ST JSON from
/// scripts. Extend the original source in its existing map/list representation;
/// previous source entries, keys, and wrappers are left intact.
WorldbookSource _appendEntries(
  Worldbook before,
  List<(int, Map<String, Object?>)> additions,
  List<WorldbookEntry> entries,
  List<Map<String, Object?>> expected,
) {
  final prior = before.source;
  final root = prior == null
      ? <String, dynamic>{'name': before.name, 'entries': <String, dynamic>{}}
      : readWorldbookDocument(prior.document);
  final rawEntries = stWorldbookIn(root)?['entries'];
  if (rawEntries is! Map<String, dynamic> && rawEntries is! List<dynamic>) {
    TavernProtocol.fail(TavernError.unavailable);
  }
  final defaults = TavernResourceDtoMapper.worldbookEntries(
    Worldbook(
      id: before.id,
      name: before.name,
      entries: [WorldbookEntry(id: 'default')],
    ),
  ).single;
  for (final (uid, fields) in additions) {
    if (fields['name'] is! String ||
        fields['content'] is! String ||
        fields.keys.any((key) => key == 'uid' || !defaults.containsKey(key))) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final raw = <String, Object?>{};
    final String sourceKey;
    if (rawEntries is List<dynamic>) {
      sourceKey = '${rawEntries.length}';
      raw['id'] = uid;
      raw['enabled'] = true;
      raw['position'] = 'before_char';
      raw['keys'] = const <String>[];
      rawEntries.add(raw);
    } else {
      final map = rawEntries as Map<String, dynamic>;
      var key = '$uid';
      for (var suffix = 1; map.containsKey(key); suffix++) {
        key = 'nyx-$uid-$suffix';
      }
      sourceKey = key;
      raw['uid'] = uid;
      raw['disable'] = false;
      raw['position'] = 0;
      raw['key'] = const <String>[];
      map[key] = raw;
    }
    final blank = WorldbookEntry(
      id: newOpaqueId(),
      compatibility: WorldbookEntryCompatibility(
        document: jsonEncode(raw),
        sourceKey: sourceKey,
      ),
    );
    final baseline = <String, Object?>{...defaults, 'uid': uid};
    final dto = _mergeSparse(baseline, fields);
    entries.add(_entry(blank, baseline, dto));
    expected.add(dto);
  }
  final document = jsonEncode(root);
  // Preserve the original source's validation limits, including its node bound.
  final book = stWorldbookIn(readWorldbookDocument(document))!;
  return WorldbookSource(
    document: document,
    projectedName: prior?.projectedName ?? before.name,
    bookSettings: worldbookBookSettingsFromBook(book),
  );
}

/// Only public fields are accepted. Native source/extra are never script input.
Map<String, Object?> _mergeSparse(
  Map<String, Object?> before,
  Map<String, Object?> patch,
) {
  const aliases = {
    'comment',
    'keys',
    'key',
    'type',
    'constant',
    'depth',
    'order',
    'filters',
    'filter',
    'logic',
    'scan_depth',
    'exclude_recursion',
    'prevent_recursion',
    'delay_until_recursion',
    'sticky',
    'cooldown',
    'delay',
  };
  if (patch.keys.any(
    (key) => !before.containsKey(key) && !aliases.contains(key),
  )) {
    TavernProtocol.fail(TavernError.unavailable);
  }
  Map<String, Object?> merge(
    Map<String, Object?> base,
    Map<String, Object?> value,
  ) {
    final result = <String, Object?>{...base};
    for (final item in value.entries) {
      if (!base.containsKey(item.key)) TavernProtocol.fail(TavernError.invalid);
      final old = base[item.key];
      if (old is Map<String, Object?>) {
        if (item.value is! Map<String, Object?>) {
          TavernProtocol.fail(TavernError.invalid);
        }
        result[item.key] = merge(old, item.value! as Map<String, Object?>);
      } else {
        result[item.key] = item.value;
      }
    }
    return result;
  }

  final modern = <String, Object?>{
    for (final item in patch.entries)
      if (before.containsKey(item.key) && item.key != 'position')
        item.key: item.value,
  };
  final position = patch['position'];
  if (patch.containsKey('position')) {
    if (position is String) {
      if (position.startsWith('at_depth_as_')) {
        modern['position'] = {
          'type': 'at_depth',
          'role': position.substring(12),
        };
      } else {
        modern['position'] = {'type': position};
      }
    } else {
      modern['position'] = position;
    }
  }
  final result = merge(before, modern);
  void put(String key, Object? value) {
    if (modern.containsKey(key) && !_same(modern[key], value)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    result[key] = value;
  }

  void nested(String parent, String key, Object? value) {
    final fields = result[parent]! as Map<String, Object?>;
    final supplied = modern[parent];
    if (supplied is Map &&
        supplied.containsKey(key) &&
        !_same(supplied[key], value)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    result[parent] = {...fields, key: value};
  }

  void alias(String first, String second, void Function(Object?) apply) {
    if (patch.containsKey(first) &&
        patch.containsKey(second) &&
        !_same(patch[first], patch[second])) {
      TavernProtocol.fail(TavernError.invalid);
    }
    if (patch.containsKey(first) || patch.containsKey(second)) {
      apply(patch.containsKey(first) ? patch[first] : patch[second]);
    }
  }

  if (patch.containsKey('comment')) put('name', patch['comment']);
  alias('keys', 'key', (value) => nested('strategy', 'keys', value));
  if (patch.containsKey('type')) nested('strategy', 'type', patch['type']);
  if (patch.containsKey('constant')) {
    final type = _bool(patch['constant']) ? 'constant' : 'selective';
    if (patch.containsKey('type') && patch['type'] != type) {
      TavernProtocol.fail(TavernError.invalid);
    }
    nested('strategy', 'type', type);
  }
  alias('filters', 'filter', (value) {
    final strategy = result['strategy']! as Map<String, Object?>;
    final secondary = strategy['keys_secondary']! as Map<String, Object?>;
    final supplied = (modern['strategy'] as Map?)?['keys_secondary'];
    if (supplied is Map &&
        supplied.containsKey('keys') &&
        !_same(supplied['keys'], value)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    result['strategy'] = {
      ...strategy,
      'keys_secondary': {...secondary, 'keys': value},
    };
  });
  if (patch.containsKey('logic')) {
    final strategy = result['strategy']! as Map<String, Object?>;
    final secondary = strategy['keys_secondary']! as Map<String, Object?>;
    final supplied = (modern['strategy'] as Map?)?['keys_secondary'];
    if (supplied is Map &&
        supplied.containsKey('logic') &&
        supplied['logic'] != patch['logic']) {
      TavernProtocol.fail(TavernError.invalid);
    }
    result['strategy'] = {
      ...strategy,
      'keys_secondary': {...secondary, 'logic': patch['logic']},
    };
  }
  if (patch.containsKey('scan_depth')) {
    nested('strategy', 'scan_depth', patch['scan_depth']);
  }
  for (final key in ['depth', 'order']) {
    if (patch.containsKey(key)) nested('position', key, patch[key]);
  }
  for (final (alias, key) in [
    ('exclude_recursion', 'prevent_incoming'),
    ('prevent_recursion', 'prevent_outgoing'),
    ('delay_until_recursion', 'delay_until'),
  ]) {
    if (patch.containsKey(alias)) {
      final value = patch[alias];
      nested(
        'recursion',
        key,
        alias == 'delay_until_recursion' && value == false ? null : value,
      );
    }
  }
  for (final key in ['sticky', 'cooldown', 'delay']) {
    if (patch.containsKey(key)) nested('effect', key, patch[key]);
  }
  return result;
}

Worldbook _map(Worldbook before, List<Object?> payload) {
  _checkProvenance(before);
  final baseline = TavernResourceDtoMapper.worldbookEntries(before);
  if (payload.length != baseline.length) {
    TavernProtocol.fail(TavernError.invalid);
  }
  final ids = <Object?>{};
  final entries = <WorldbookEntry>[];
  for (var index = 0; index < baseline.length; index++) {
    final raw = payload[index];
    if (raw is! Map<String, Object?>) TavernProtocol.fail(TavernError.invalid);
    final original = baseline[index];
    // Same sequence preserves generated native UIDs as well as imported UIDs.
    if (raw['uid'] != original['uid'] || !ids.add(raw['uid'])) {
      TavernProtocol.fail(TavernError.invalid);
    }
    _sameShape(raw, original);
    entries.add(_entry(before.entries[index], original, raw));
  }
  final after = before.copyWith(entries: entries);
  switch (checkWorldbook(after)) {
    case WorldbookProblem.invalid:
      TavernProtocol.fail(TavernError.invalid);
    case WorldbookProblem.tooLarge:
      TavernProtocol.fail(TavernError.limit);
    case null:
      // Do not accept an edit the existing public projection would normalize
      // away (for example a numeric zero effect instead of the public null).
      if (!_same(TavernResourceDtoMapper.worldbookEntries(after), payload)) {
        TavernProtocol.fail(TavernError.invalid);
      }
      return after;
  }
}

void _checkProvenance(Worldbook book) {
  final source = book.source;
  final rawEntries = source == null
      ? null
      : stWorldbookIn(readWorldbookDocument(source.document))?['entries'];
  if (source != null && rawEntries is! Map && rawEntries is! List) {
    TavernProtocol.fail(TavernError.unavailable);
  }
  final sourceKeys = <String>{};
  for (final entry in book.entries) {
    final document = entry.compatibility.document;
    final key = entry.compatibility.sourceKey;
    if (document == null && key == null) continue;
    if (document == null || key == null || !sourceKeys.add(key)) {
      TavernProtocol.fail(TavernError.unavailable);
    }
    final index = int.tryParse(key);
    final original = rawEntries is Map
        ? rawEntries[key]
        : rawEntries is List &&
              index != null &&
              '$index' == key &&
              index >= 0 &&
              index < rawEntries.length
        ? rawEntries[index]
        : null;
    if (!_same(original, readWorldbookDocument(document))) {
      TavernProtocol.fail(TavernError.unavailable);
    }
  }
}

/// Exact public shape: absent fields, unknown edits and `extra` are rejected.
/// The reader does not expose extra; preserving it is the stored source's job.
void _sameShape(Map<String, Object?> next, Map<String, Object?> before) {
  TavernProtocol.keys(next, before.keys.toSet());
  for (final key in before.keys) {
    final value = before[key];
    if (value is Map<String, Object?>) {
      final nested = next[key];
      if (nested is! Map<String, Object?>) {
        TavernProtocol.fail(TavernError.invalid);
      }
      _sameShape(nested, value);
    }
  }
}

WorldbookEntry _entry(
  WorldbookEntry stored,
  Map<String, Object?> before,
  Map<String, Object?> next,
) {
  var result = stored;
  if (next['name'] != before['name']) {
    result = result.copyWith(name: _string(next['name']));
  }
  if (next['content'] != before['content']) {
    result = result.copyWith(content: _string(next['content']));
  }
  if (next['enabled'] != before['enabled']) {
    result = result.copyWith(enabled: _bool(next['enabled']));
  }
  if (next['probability'] != before['probability']) {
    result = result.copyWith(
      probability: _int(next['probability']),
      compatibility: result.compatibility.copyWith(useProbability: true),
    );
  }
  final strategy = next['strategy'] as Map<String, Object?>;
  final oldStrategy = before['strategy'] as Map<String, Object?>;
  if (strategy['type'] != oldStrategy['type']) {
    // Vector matching is outside the executable subset; do not drop its flag.
    if (stored.compatibility.vectorized ||
        !const {'constant', 'selective'}.contains(strategy['type'])) {
      TavernProtocol.fail(TavernError.unavailable);
    }
    result = result.copyWith(constant: strategy['type'] == 'constant');
  }
  if (!_same(strategy['keys'], oldStrategy['keys'])) {
    result = result.copyWith(keys: _strings(strategy['keys']));
  }
  if (strategy['scan_depth'] != oldStrategy['scan_depth']) {
    final depth = strategy['scan_depth'];
    final scan = depth == 'same_as_global' ? null : _int(depth);
    result = result.copyWith(scanDepth: () => scan);
  }
  final secondary = strategy['keys_secondary'] as Map<String, Object?>;
  final oldSecondary = oldStrategy['keys_secondary'] as Map<String, Object?>;
  if (!_same(secondary['keys'], oldSecondary['keys'])) {
    result = result.copyWith(secondaryKeys: _strings(secondary['keys']));
  }
  if (secondary['logic'] != oldSecondary['logic']) {
    result = result.copyWith(
      logic: switch (secondary['logic']) {
        'and_any' => WorldbookKeyLogic.andAny,
        'and_all' => WorldbookKeyLogic.andAll,
        'not_all' => WorldbookKeyLogic.notAll,
        'not_any' => WorldbookKeyLogic.notAny,
        _ => TavernProtocol.fail(TavernError.invalid),
      },
    );
  }
  final position = next['position'] as Map<String, Object?>;
  final oldPosition = before['position'] as Map<String, Object?>;
  if (position['type'] != oldPosition['type']) {
    // AN/outlet metadata is retained but not editable through this bounded API.
    if (stored.compatibility.position != null) {
      TavernProtocol.fail(TavernError.unavailable);
    }
    result = result.copyWith(
      position: switch (position['type']) {
        'before_character_definition' => WorldbookPosition.beforeCharacter,
        'after_character_definition' => WorldbookPosition.afterCharacter,
        'before_example_messages' => WorldbookPosition.examplesTop,
        'after_example_messages' => WorldbookPosition.examplesBottom,
        'at_depth' => WorldbookPosition.atDepth,
        _ => TavernProtocol.fail(TavernError.unavailable),
      },
    );
  }
  if (position['role'] != oldPosition['role']) {
    result = result.copyWith(
      role: switch (position['role']) {
        'system' => PromptRole.system,
        'user' => PromptRole.user,
        'assistant' => PromptRole.assistant,
        _ => TavernProtocol.fail(TavernError.invalid),
      },
    );
  }
  if (position['depth'] != oldPosition['depth']) {
    result = result.copyWith(depth: _int(position['depth']));
  }
  if (position['order'] != oldPosition['order']) {
    result = result.copyWith(order: _int(position['order']));
  }
  final recursion = next['recursion'] as Map<String, Object?>;
  final oldRecursion = before['recursion'] as Map<String, Object?>;
  if (recursion['prevent_incoming'] != oldRecursion['prevent_incoming']) {
    result = result.copyWith(
      excludeRecursion: _bool(recursion['prevent_incoming']),
    );
  }
  if (recursion['prevent_outgoing'] != oldRecursion['prevent_outgoing']) {
    result = result.copyWith(
      preventRecursion: _bool(recursion['prevent_outgoing']),
    );
  }
  if (recursion['delay_until'] != oldRecursion['delay_until']) {
    final delay = recursion['delay_until'];
    if (delay != null &&
        (delay is! num || delay < 1 || delay > WorldbookEntry.maxTiming)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    result = result.copyWith(
      delayUntilRecursion: delay != null,
      compatibility: result.compatibility.copyWith(
        recursionDelayLevel: () => delay as num?,
      ),
    );
  }
  final effect = next['effect'] as Map<String, Object?>;
  final oldEffect = before['effect'] as Map<String, Object?>;
  if (effect['sticky'] != oldEffect['sticky']) {
    result = result.copyWith(sticky: () => _timing(effect['sticky']));
  }
  if (effect['cooldown'] != oldEffect['cooldown']) {
    result = result.copyWith(cooldown: () => _timing(effect['cooldown']));
  }
  if (effect['delay'] != oldEffect['delay']) {
    result = result.copyWith(delay: () => _timing(effect['delay']));
  }
  return result;
}

bool _same(Object? a, Object? b) {
  if (a is List && b is List) {
    return a.length == b.length &&
        a.indexed.every((pair) => _same(pair.$2, b[pair.$1]));
  }
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && _same(a[key], b[key]));
  }
  return a == b;
}

String _string(Object? value) =>
    value is String ? value : TavernProtocol.fail(TavernError.invalid);
bool _bool(Object? value) =>
    value is bool ? value : TavernProtocol.fail(TavernError.invalid);
int _int(Object? value) =>
    value is int ? value : TavernProtocol.fail(TavernError.invalid);
int? _timing(Object? value) => value == null ? null : _int(value);
List<String> _strings(Object? value) {
  if (value is! List || value.any((item) => item is! String)) {
    TavernProtocol.fail(TavernError.invalid);
  }
  return value.cast<String>();
}

Never _conflict() =>
    throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
