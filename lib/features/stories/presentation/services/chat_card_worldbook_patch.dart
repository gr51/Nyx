// 为角色卡世界书编辑准备无损草稿，并要求共享确认与可信最终发布门禁。
import 'dart:async';

import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_json.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_rules.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_resource_dto_mapper.dart';

import '../../domain/models/chat_resource_selection.dart';

/// Trusted native integration only. Hold the catalog publication boundary,
/// compare [expectedCatalogRevision], and enforce [checkCurrent] at the actual
/// publication point while invoking [update] exactly once. The latter calls the
/// real ResourceCatalogRepository.update with the captured book revision (CAS).
///
/// The existing local repository CANNOT meet this contract: its queued file IO
/// has no final cancellation hook. Checking before/after `await update()` is NOT
/// an implementation of this contract. Leave the callback absent, and keep
/// worldbook.replace disabled, until repository/host integration supplies it.
/// Trusted UI confirmation for one exact prepared worldbook edit. The user
/// must see the complete before/after entry DTOs and explicitly accept that
/// a shared catalog resource will change.
typedef ChatCardWorldbookConfirm = FutureOr<bool> Function(
  ChatCardWorldbookPreparedEdit proposal, {
  required bool Function() isCurrent,
  required Future<void> revoked,
});

typedef ChatCardWorldbookGuardedPublisher =
    Future<ResourceCatalogSnapshot> Function({
      required int expectedCatalogRevision,
      required void Function() checkCurrent,
      required Future<ResourceCatalogSnapshot> Function() update,
    });

/// This is a field-update planner, not full replace/create/delete support.
/// Payloads must retain the complete reader projection, UID set and entry order.
/// Raw imported metadata never comes from scripts: copyWith retains the original
/// book source, entry sourceKey/document, Nyx IDs and non-public settings.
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
  });

  final ResourceCatalogRepository repository;
  final Object? Function() currentContextIdentity;
  final ChatResourceSelection Function() currentSelection;
  final bool Function() isCurrent;
  final ChatCardWorldbookGuardedPublisher? publishGuarded;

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
    if (!KernelProtocol.revision(expectedCatalogRevision) ||
        !KernelProtocol.revision(expectedBookRevision)) {
      KernelProtocol.fail(KernelError.invalid);
    }
    if (selection.characterWorldbookId != bookId &&
        !selection.worldbookIds.contains(bookId)) {
      KernelProtocol.fail(KernelError.denied);
    }
    // Freeze untrusted input before the first asynchronous gap.
    final payload = KernelProtocol.copyJson(entries);
    if (payload is! List<Object?>) KernelProtocol.fail(KernelError.invalid);
    final snapshot = await repository.read();
    check();
    if (snapshot.revision != expectedCatalogRevision) _conflict();
    final books = snapshot.worldbooks.where((book) => book.id == bookId);
    if (books.length != 1) KernelProtocol.fail(KernelError.unavailable);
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

  /// Call ONLY from trusted UI after displaying this exact draft and explicitly
  /// confirming that the selected shared book affects other sessions too.
  /// Never derive this boolean from script JSON or an existing read permission.
  ChatCardWorldbookApproval approve(
    ChatCardWorldbookPreparedEdit edit, {
    required bool confirmedSharedMutation,
  }) {
    _checkEdit(edit);
    if (!confirmedSharedMutation) KernelProtocol.fail(KernelError.denied);
    return ChatCardWorldbookApproval._(edit);
  }

  /// One attempt per prepared edit. Missing final-publication integration fails
  /// closed BEFORE calling the repository; there is deliberately no fallback.
  /// Revocation after an unsafe publisher starts IO cannot roll back a write.
  /// A stale/error result never claims the catalog was restored or unchanged.
  Future<ResourceCatalogSnapshot> commit(
    ChatCardWorldbookPreparedEdit edit, {
    required ChatCardWorldbookApproval approval,
  }) async {
    _checkEdit(edit);
    if (!identical(approval._edit, edit) || approval._revoked) {
      KernelProtocol.fail(KernelError.denied);
    }
    if (edit._attempted) KernelProtocol.fail(KernelError.denied);
    edit._attempted = true;
    final publish = publishGuarded;
    if (publish == null) KernelProtocol.fail(KernelError.unavailable);
    void check() {
      _checkEdit(edit);
      if (approval._revoked) KernelProtocol.fail(KernelError.stale);
    }

    check();
    final current = await repository.read();
    check();
    final books = current.worldbooks.where((book) => book.id == edit.before.id);
    if (current.revision != edit.catalogRevision ||
        books.length != 1 ||
        books.single != edit.before) {
      _conflict();
    }
    // An unchanged round trip needs no publication or revision churn.
    if (!edit.hasChanges) return current;
    var invoked = false;
    var finished = false;
    ResourceCatalogSnapshot? updated;
    try {
      final result = await publish(
        expectedCatalogRevision: edit.catalogRevision,
        checkCurrent: check,
        update: () async {
          check();
          if (invoked || finished) KernelProtocol.fail(KernelError.denied);
          invoked = true;
          updated = await repository.updateGuarded(
            edit.after,
            expectedRevision: edit.catalogRevision,
            checkCurrent: check,
          );
          check();
          return updated!;
        },
      );
      check();
      // Do not accept a publisher's fabricated success without the CAS result.
      if (!invoked || !identical(updated, result)) {
        KernelProtocol.fail(KernelError.unavailable);
      }
      final saved = result.worldbooks.where((book) => book.id == edit.after.id);
      if (saved.length != 1 ||
          result.revision <= edit.catalogRevision ||
          saved.single.revision <= edit.before.revision ||
          saved.single != edit.after.withRevision(saved.single.revision)) {
        KernelProtocol.fail(KernelError.unavailable);
      }
      return result;
    } finally {
      finished = true;
    }
  }

  void _checkEdit(ChatCardWorldbookPreparedEdit edit) {
    if (!identical(edit._owner, this)) KernelProtocol.fail(KernelError.denied);
    if (edit._revoked) KernelProtocol.fail(KernelError.stale);
    try {
      _check(edit._contextIdentity, edit.selection, edit._requestCurrent);
    } on KernelFailure {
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
    if (!current) KernelProtocol.fail(KernelError.stale);
  }
}

/// Native review data only; do not serialize these source-bearing models to JS.
final class ChatCardWorldbookPreparedEdit {
  ChatCardWorldbookPreparedEdit._(
    this._owner,
    this._contextIdentity,
    this.selection,
    this.catalogRevision,
    this.before,
    this.after,
    this._requestCurrent,
  );
  final ChatCardWorldbookPatch _owner;
  final Object _contextIdentity;
  final ChatResourceSelection selection;
  final int catalogRevision;
  final Worldbook before;
  final Worldbook after;
  final bool Function() _requestCurrent;
  bool _attempted = false;
  bool _revoked = false;
  bool get hasChanges => before != after;
  void revoke() => _revoked = true;
}

/// Opaque approval bound to one exact prepared draft, not a reusable grant.
final class ChatCardWorldbookApproval {
  ChatCardWorldbookApproval._(this._edit);
  final ChatCardWorldbookPreparedEdit _edit;
  bool _revoked = false;
  void revoke() => _revoked = true;
}

Worldbook _map(Worldbook before, List<Object?> payload) {
  _checkProvenance(before);
  final baseline = KernelResourceDtoMapper.worldbookEntries(before);
  if (payload.length != baseline.length) {
    KernelProtocol.fail(KernelError.invalid);
  }
  final ids = <Object?>{};
  final entries = <WorldbookEntry>[];
  for (var index = 0; index < baseline.length; index++) {
    final raw = payload[index];
    if (raw is! Map<String, Object?>) KernelProtocol.fail(KernelError.invalid);
    final original = baseline[index];
    // Same sequence preserves generated native UIDs as well as imported UIDs.
    if (raw['uid'] != original['uid'] || !ids.add(raw['uid'])) {
      KernelProtocol.fail(KernelError.invalid);
    }
    _sameShape(raw, original);
    entries.add(_entry(before.entries[index], original, raw));
  }
  final after = before.copyWith(entries: entries);
  switch (checkWorldbook(after)) {
    case WorldbookProblem.invalid:
      KernelProtocol.fail(KernelError.invalid);
    case WorldbookProblem.tooLarge:
      KernelProtocol.fail(KernelError.limit);
    case null:
      // Do not accept an edit the existing public projection would normalize
      // away (for example a numeric zero effect instead of the public null).
      if (!_same(KernelResourceDtoMapper.worldbookEntries(after), payload)) {
        KernelProtocol.fail(KernelError.invalid);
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
    KernelProtocol.fail(KernelError.unavailable);
  }
  final sourceKeys = <String>{};
  for (final entry in book.entries) {
    final document = entry.compatibility.document;
    final key = entry.compatibility.sourceKey;
    if (document == null && key == null) continue;
    if (document == null || key == null || !sourceKeys.add(key)) {
      KernelProtocol.fail(KernelError.unavailable);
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
      KernelProtocol.fail(KernelError.unavailable);
    }
  }
}

/// Exact public shape: absent fields, unknown edits and `extra` are rejected.
/// The reader does not expose extra; preserving it is the stored source's job.
void _sameShape(Map<String, Object?> next, Map<String, Object?> before) {
  KernelProtocol.keys(next, before.keys.toSet());
  for (final key in before.keys) {
    final value = before[key];
    if (value is Map<String, Object?>) {
      final nested = next[key];
      if (nested is! Map<String, Object?>) {
        KernelProtocol.fail(KernelError.invalid);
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
      KernelProtocol.fail(KernelError.unavailable);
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
        _ => KernelProtocol.fail(KernelError.invalid),
      },
    );
  }
  final position = next['position'] as Map<String, Object?>;
  final oldPosition = before['position'] as Map<String, Object?>;
  if (position['type'] != oldPosition['type']) {
    // AN/outlet metadata is retained but not editable through this bounded API.
    if (stored.compatibility.position != null) {
      KernelProtocol.fail(KernelError.unavailable);
    }
    result = result.copyWith(
      position: switch (position['type']) {
        'before_character_definition' => WorldbookPosition.beforeCharacter,
        'after_character_definition' => WorldbookPosition.afterCharacter,
        'before_example_messages' => WorldbookPosition.examplesTop,
        'after_example_messages' => WorldbookPosition.examplesBottom,
        'at_depth' => WorldbookPosition.atDepth,
        _ => KernelProtocol.fail(KernelError.unavailable),
      },
    );
  }
  if (position['role'] != oldPosition['role']) {
    result = result.copyWith(
      role: switch (position['role']) {
        'system' => PromptRole.system,
        'user' => PromptRole.user,
        'assistant' => PromptRole.assistant,
        _ => KernelProtocol.fail(KernelError.invalid),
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
      KernelProtocol.fail(KernelError.invalid);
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
    value is String ? value : KernelProtocol.fail(KernelError.invalid);
bool _bool(Object? value) =>
    value is bool ? value : KernelProtocol.fail(KernelError.invalid);
int _int(Object? value) =>
    value is int ? value : KernelProtocol.fail(KernelError.invalid);
int? _timing(Object? value) => value == null ? null : _int(value);
List<String> _strings(Object? value) {
  if (value is! List || value.any((item) => item is! String)) {
    KernelProtocol.fail(KernelError.invalid);
  }
  return value.cast<String>();
}

Never _conflict() =>
    throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
