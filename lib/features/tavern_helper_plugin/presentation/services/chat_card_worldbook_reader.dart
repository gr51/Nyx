// 将当前会话选中的世界书投影为角色卡脚本可读取的现代契约。
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'package:nyx/features/chat_resources/data/services/worldbook_json.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_resource_dto_mapper.dart';

import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';

/// A detached, read-only worldbook view for one authorized card activation.
///
/// The host supplies a live `isCurrent` guard (via [load]) for the activation,
/// session/selection and catalog freshness, plus a separate guard for each
/// asynchronous operation's lease and deadline. The host must recheck authority
/// before publishing results (including a JS name cache) and clear that cache
/// when the scope expires. Never reuse a reader or its names across scopes.
final class ChatCardWorldbookReader {
  ChatCardWorldbookReader._(
    this._books,
    this._primary,
    this._additionalNames,
    this._globalNames,
    this._chatNames,
    this._isCurrent,
    this._revisions,
    this._activation,
    this._catalogRevision,
  );

  final Map<String, Worldbook> _books;
  final String? _primary;
  final List<String?> _additionalNames;
  final List<String?> _globalNames;
  final List<String?> _chatNames;
  final bool Function() _isCurrent;
  final Map<String, String> _revisions;
  final String _activation;
  int _catalogRevision;
  final _projectionRevisions = <String, ({String name, String revision})>{};
  // Only one encoded raw view is retained; revision changes always discard it.
  ({String name, String revision, String document})? _documentCache;
  int _cacheBump = 0;
  bool _revoked = false;
  static const maxPageEntries = 64;
  static const maxBookEntries = 1000;
  static const maxLegacyReadBytes = 1024 * 1024;
  // Raw ST documents use the normal 256 KiB RPC envelope. Keep each UTF-16
  // chunk well below it so UTF-8 expansion and the response envelope fit.
  static const maxDocumentChunkChars = 32 * 1024;
  // Character-book projection retains the original and adds ST entry fields;
  // this output budget is separate from the unchanged 8 MiB source boundary.
  static const maxDocumentBytes = 24 * 1024 * 1024;
  // 256 KiB / 8192 节点是完整原生信封的预算，Map 的键也计节点；为两层传输身份留出余量。
  static const _maxPageBytes = TavernProtocol.maxBytes - 4096;
  static const _maxPageNodes = 8192 - 512;

  /// Flat legacy reads use the card transport budget. Each entry
  /// still has the strict JSON boundary; modern pages retain their 256 KiB cap.
  static List<Object?> copyEntries(List<Object?> entries) {
    if (entries.length > maxBookEntries) TavernProtocol.fail(TavernError.limit);
    final copied = <Object?>[];
    var bytes = 2;
    try {
      for (final entry in entries) {
        // Bound depth/nodes before encoding.
        final value = TavernProtocol.copyJson(entry);
        bytes +=
            utf8.encode(jsonEncode(value)).length + (copied.isEmpty ? 0 : 1);
        if (bytes > maxLegacyReadBytes) TavernProtocol.fail(TavernError.limit);
        copied.add(value);
      }
    } on TavernFailure {
      rethrow;
    } on Object {
      TavernProtocol.fail(TavernError.invalid);
    }
    return List<Object?>.unmodifiable(copied);
  }

  /// Mirrors the public reader's name boundary, including generated aliases.
  static bool isValidName(String name) =>
      name.length <= 4096 && name.trim().isNotEmpty && !name.contains('\u0000');

  int get catalogRevision {
    _check();
    return _catalogRevision;
  }

  String revisionForName(String name) {
    _check();
    return _revisions[name] ?? TavernProtocol.fail(TavernError.unavailable);
  }

  /// A transport revision proves which frozen book was read, not write authority.
  Worldbook bookAtRevision(String name, String revision) {
    _check();
    final base = revisionForName(name);
    final projection = _projectionRevisions[revision];
    if (revision != base &&
        (projection == null ||
            projection.name != name ||
            projection.revision != base)) {
      TavernProtocol.fail(TavernError.stale);
    }
    return _books[name] ?? TavernProtocol.fail(TavernError.unavailable);
  }

  /// Loads the real catalog once, retaining books bound by defaults, character
  /// and session, plus explicitly approved resources. [characterId] is the
  /// current prompt character's opaque ID; the legacy primary remains fallback.
  /// No book bodies are sent in a synchronous name cache.
  static Future<ChatCardWorldbookReader> load({
    required ResourceCatalogRepository repository,
    required ChatResourceSelection selection,
    String? characterId,
    required bool Function() isCurrent,
    required bool Function() requestCurrent,
    Set<String> approvedCatalogBookIds = const {},
  }) async {
    void check() {
      if (!isCurrent() || !requestCurrent()) {
        TavernProtocol.fail(TavernError.stale);
      }
    }

    check();
    final ResourceCatalogSnapshot catalog;
    try {
      catalog = selection.effectiveCatalog(await repository.read());
    } on Object {
      check();
      TavernProtocol.fail(TavernError.unavailable);
    }
    check();

    final binding = catalog.worldbookBindingForCharacter(
      characterId ?? catalog.projectedCharacterId,
      legacyPrimaryId: selection.characterWorldbookId,
    );
    final primaryId = binding.primaryId;
    // Keep the same owner order and de-duplication as resource compilation.
    final scopedIds = {
      if (primaryId != null && !selection.worldbookIds.contains(primaryId))
        primaryId,
      ...binding.additionalIds,
      ...catalog.defaultWorldbookIds,
      ...selection.worldbookIds,
      ...approvedCatalogBookIds,
    };
    final byId = <String, Worldbook>{};
    for (final book in catalog.worldbooks) {
      if (!scopedIds.contains(book.id)) continue;
      if (byId.containsKey(book.id)) {
        TavernProtocol.fail(TavernError.unavailable);
      }
      byId[book.id] = book;
    }

    final counts = <String, int>{};
    for (final book in byId.values) {
      counts.update(book.name, (count) => count + 1, ifAbsent: () => 1);
    }
    // Reserve even ambiguous literal names so a generated alias cannot make a
    // request for one of those names silently resolve to an unrelated book.
    final used = counts.keys.toSet();
    final byName = <String, Worldbook>{};
    final namesById = <String, String>{};
    for (final id in scopedIds) {
      final book = byId[id];
      if (book == null) continue;
      var name = book.name;
      if (counts[name] != 1) {
        final base = '$name [$id]';
        name = base;
        for (var suffix = 2; !used.add(name); suffix++) {
          name = '$base #$suffix';
        }
      }
      if (!isValidName(name)) TavernProtocol.fail(TavernError.unavailable);
      namesById[id] = name;
      byName[name] = book;
    }
    final random = Random.secure();
    final activation = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final revisions = <String, String>{
      for (final (index, entry) in byName.entries.indexed)
        entry.key:
            'wb1-$activation-$index-${catalog.revision}-${entry.value.revision}',
    };
    final reader = ChatCardWorldbookReader._(
      Map<String, Worldbook>.of(byName),
      namesById[primaryId],
      [for (final id in binding.additionalIds) namesById[id]],
      [for (final id in catalog.defaultWorldbookIds) namesById[id]],
      [for (final id in selection.worldbookIds) namesById[id]],
      isCurrent,
      Map<String, String>.of(revisions),
      activation,
      catalog.revision,
    );
    reader._check(requestCurrent);
    return reader;
  }

  /// Synchronous discovery over the loaded scope. Duplicate display names
  /// receive distinct aliases; pass the returned string to [getWorldbook].
  List<String> getWorldbookNames() {
    _check();
    return List.unmodifiable(_books.keys);
  }

  List<String> getGlobalWorldbookNames() {
    _check();
    return _boundNames(_globalNames);
  }

  /// The supplied character ID scopes the primary and ordered additional books.
  Map<String, Object?> getCharWorldbookNames(String character) {
    _check();
    if (character != 'current') TavernProtocol.fail(TavernError.unavailable);
    return Map.unmodifiable({
      'primary': _primary,
      'additional': _boundNames(_additionalNames),
    });
  }

  List<String> _boundNames(List<String?> names) {
    if (names.any((name) => name == null)) {
      TavernProtocol.fail(TavernError.unavailable);
    }
    return List<String>.unmodifiable(names.cast<String>());
  }

  /// Projects the singular `current` chat binding only when it is unambiguous.
  /// Null means no explicit selection; a deleted or multiple selection cannot
  /// be represented and fails instead.
  String? getChatWorldbookName(String chat) {
    _check();
    if (chat != 'current') TavernProtocol.fail(TavernError.unavailable);
    if (_chatNames.isEmpty) return null;
    if (_chatNames.length != 1 || _chatNames.single == null) {
      TavernProtocol.fail(TavernError.unavailable);
    }
    return _chatNames.single;
  }

  Future<Map<String, Object?>> getWorldbookDocumentPage(
    String name, {
    required int offset,
    String? revision,
    required bool Function() requestCurrent,
  }) async {
    _check(requestCurrent);
    if (!isValidName(name) ||
        offset < 0 ||
        offset > maxDocumentBytes ||
        (revision != null && revision.length > 256)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    if (revision == null && offset != 0) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final book = _books[name];
    if (book == null) TavernProtocol.fail(TavernError.unavailable);
    final currentRevision = _revisions[name];
    if (currentRevision == null ||
        (revision != null && revision != currentRevision)) {
      TavernProtocol.fail(TavernError.stale);
    }
    final source = book.source;
    if (source == null) {
      if (offset != 0) TavernProtocol.fail(TavernError.invalid);
      _check(requestCurrent);
      return {
        'name': name,
        'offset': 0,
        'nextOffset': null,
        'total': 0,
        'revision': currentRevision,
        'chunk': null,
      };
    }
    var cached = _documentCache;
    if (cached == null ||
        cached.name != name ||
        cached.revision != currentRevision) {
      _documentCache = null;
      final root = readWorldbookDocument(source.document);
      final document = jsonEncode(toSillyTavernDocument(root));
      if (utf8.encode(document).length > maxDocumentBytes) {
        TavernProtocol.fail(TavernError.limit);
      }
      _check(requestCurrent);
      cached = (name: name, revision: currentRevision, document: document);
      _documentCache = cached;
    }
    final document = cached.document;
    if (offset > document.length) TavernProtocol.fail(TavernError.invalid);
    var end = min(offset + maxDocumentChunkChars, document.length);
    // Never split a surrogate pair across independently JSON-encoded pages.
    if (end < document.length &&
        end > offset &&
        document.codeUnitAt(end - 1) >= 0xd800 &&
        document.codeUnitAt(end - 1) <= 0xdbff &&
        document.codeUnitAt(end) >= 0xdc00 &&
        document.codeUnitAt(end) <= 0xdfff) {
      end--;
    }
    final chunk = document.substring(offset, end);
    _check(requestCurrent);
    return TavernProtocol.object({
      'name': name,
      'offset': offset,
      'nextOffset': end < document.length ? end : null,
      'total': document.length,
      'revision': currentRevision,
      'chunk': chunk,
    });
  }

  /// Projects an ST character-book array into SillyTavern's raw object shape.
  /// The original card book remains available under originalData.
  static Map<String, dynamic> toSillyTavernDocument(Map<String, dynamic> root) {
    final book = stWorldbookIn(root);
    if (book == null) TavernProtocol.fail(TavernError.unavailable);
    final entries = book['entries'];
    if (entries is! List) return root;
    final projected = <String, dynamic>{};
    for (final (index, value) in entries.indexed) {
      if (value is! Map<String, dynamic>) continue;
      final id = value['id'] is num ? value['id'] : index;
      final extensions = value['extensions'] is Map<String, dynamic>
          ? value['extensions'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final converted = <String, dynamic>{
        'uid': id,
        'key': value['keys'] is List ? value['keys'] : const <Object?>[],
        'keysecondary': value['secondary_keys'] is List
            ? value['secondary_keys']
            : const <Object?>[],
        'comment': value['comment'] is String ? value['comment'] : '',
        'addMemo':
            value['comment'] is String &&
            (value['comment'] as String).isNotEmpty,
        'content': value['content'] is String ? value['content'] : '',
        'constant': value['constant'] == true,
        'selective': value['selective'] == true,
        'order': value['insertion_order'],
        'position':
            extensions['position'] ??
            (value['position'] == 'before_char' ? 0 : 1),
        'excludeRecursion': extensions['exclude_recursion'] ?? false,
        'preventRecursion': extensions['prevent_recursion'] ?? false,
        'delayUntilRecursion': extensions['delay_until_recursion'] ?? false,
        'disable': value['enabled'] != true,
        'displayIndex': extensions['display_index'] ?? index,
        'probability': extensions['probability'] ?? 100,
        'useProbability': extensions['useProbability'] ?? true,
        'depth': extensions['depth'] ?? 4,
        'selectiveLogic': extensions['selectiveLogic'] ?? 0,
        'outletName': extensions['outlet_name'] ?? '',
        'group': extensions['group'] ?? '',
        'groupOverride': extensions['group_override'] ?? false,
        'groupWeight': extensions['group_weight'] ?? 100,
        'scanDepth': extensions['scan_depth'],
        'caseSensitive': extensions['case_sensitive'],
        'matchWholeWords': extensions['match_whole_words'],
        'useGroupScoring': extensions['use_group_scoring'],
        'automationId': extensions['automation_id'] ?? '',
        'role': extensions['role'] ?? 0,
        'vectorized': extensions['vectorized'] ?? false,
        'sticky': extensions['sticky'],
        'cooldown': extensions['cooldown'],
        'delay': extensions['delay'],
        'extensions': extensions,
        'triggers': extensions['triggers'] ?? const <Object?>[],
        'matchPersonaDescription':
            extensions['match_persona_description'] ?? false,
        'matchCharacterDescription':
            extensions['match_character_description'] ?? false,
        'matchCharacterPersonality':
            extensions['match_character_personality'] ?? false,
        'matchCharacterDepthPrompt':
            extensions['match_character_depth_prompt'] ?? false,
        'matchScenario': extensions['match_scenario'] ?? false,
        'matchCreatorNotes': extensions['match_creator_notes'] ?? false,
        'ignoreBudget': extensions['ignore_budget'] ?? false,
      };
      if (!value.containsKey('keys')) converted.remove('key');
      if (!value.containsKey('content')) converted.remove('content');
      if (!value.containsKey('insertion_order')) converted.remove('order');
      projected['$id'] = converted;
    }
    final originalData = <String, dynamic>{
      ...book,
      'entries': [
        for (final (index, value) in entries.indexed)
          if (value is Map<String, dynamic>)
            {...value, 'id': value['id'] ?? index}
          else
            value,
      ],
    };
    return {
      ...book,
      'entries': projected,
      'originalData': book['originalData'] ?? originalData,
    };
  }

  static const maxSourceBytes = 8 * 1024 * 1024;

  Future<List<Map<String, Object?>>> getWorldbook(
    String name, {
    required bool Function() requestCurrent,
  }) async {
    _check(requestCurrent);
    if (!isValidName(name)) TavernProtocol.fail(TavernError.invalid);
    final book = _books[name];
    if (book == null) TavernProtocol.fail(TavernError.unavailable);
    final List<Map<String, Object?>> entries;
    try {
      final mapped = TavernResourceDtoMapper.worldbookEntries(book);
      entries = (TavernProtocol.copyJson(mapped) as List<Object?>).cast();
    } on TavernFailure {
      rethrow;
    } on Object {
      TavernProtocol.fail(TavernError.unavailable);
    }
    _check(requestCurrent);
    return entries;
  }

  Worldbook? bookForName(String name) {
    _check();
    return _books[name];
  }

  void replaceCachedBook(String name, Worldbook book, {int? catalogRevision}) {
    _check();
    if (!_books.containsKey(name)) return;
    _books[name] = book;
    _catalogRevision = catalogRevision ?? book.revision;
    _cacheBump++;
    _projectionRevisions.clear();
    _documentCache = null;
    for (final (index, entry) in _books.entries.indexed) {
      _revisions[entry.key] =
          'wb1-$_activation-u$_cacheBump-$index-$_catalogRevision-${entry.value.revision}';
    }
  }

  /// Legacy DTO paging retains its field/filter semantics, sharing the same
  /// frozen book and catalog CAS baseline as the modern projection.
  Future<Map<String, Object?>> getProjectedPage(
    String name, {
    required List<Map<String, Object?>> entries,
    required Map<String, Object?> options,
    required int offset,
    String? revision,
    required bool Function() requestCurrent,
  }) async {
    _check(requestCurrent);
    final base = revisionForName(name);
    final digest = sha256.convert(utf8.encode(jsonEncode(options))).toString();
    final token = 'wbl-${sha256.convert(utf8.encode('$base:$digest'))}';
    if (revision != null && revision != token) {
      TavernProtocol.fail(TavernError.stale);
    }
    if (!_projectionRevisions.containsKey(token) &&
        _projectionRevisions.length >= 64) {
      TavernProtocol.fail(TavernError.limit);
    }
    _projectionRevisions[token] = (name: name, revision: base);
    return _page(
      entries,
      offset: offset,
      revision: revision,
      currentRevision: token,
      requestCurrent: requestCurrent,
    );
  }

  /// Internal transport page. The revision is scoped to this reader activation,
  /// the selected book and its frozen catalog; it is never a session revision.
  /// Every page, including its envelope, retains the existing JSON budget.
  Future<Map<String, Object?>> getWorldbookPage(
    String name, {
    required int offset,
    String? revision,
    required bool Function() requestCurrent,
  }) async {
    _check(requestCurrent);
    if (!isValidName(name) || offset < 0 || (offset != 0 && revision == null)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final book = _books[name];
    if (book == null) TavernProtocol.fail(TavernError.unavailable);
    final currentRevision = _revisions[name]!;
    if (revision != null && revision != currentRevision) {
      TavernProtocol.fail(TavernError.stale);
    }
    // UID assignment always sees the complete frozen book, never just a page.
    return _page(
      TavernResourceDtoMapper.worldbookEntries(book),
      offset: offset,
      revision: revision,
      currentRevision: currentRevision,
      requestCurrent: requestCurrent,
    );
  }

  Map<String, Object?> _page(
    List<Map<String, Object?>> mapped, {
    required int offset,
    required String? revision,
    required String currentRevision,
    required bool Function() requestCurrent,
  }) {
    _check(requestCurrent);
    if (offset < 0 || (offset != 0 && revision == null)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final total = mapped.length;
    if (total > maxBookEntries) TavernProtocol.fail(TavernError.limit);
    if (offset > total) TavernProtocol.fail(TavernError.invalid);
    try {
      Map<String, Object?> page(int count) {
        final value = TavernProtocol.object({
          'entries': mapped.sublist(offset, offset + count),
          'nextOffset': offset + count < total ? offset + count : null,
          'total': total,
          'revision': currentRevision,
        });
        if (utf8.encode(jsonEncode(value)).length > _maxPageBytes) {
          TavernProtocol.fail(TavernError.limit);
        }
        var nodes = 0;
        void visit(Object? item) {
          if (++nodes > _maxPageNodes) TavernProtocol.fail(TavernError.limit);
          if (item is Map) {
            for (final child in item.values) {
              if (++nodes > _maxPageNodes) {
                TavernProtocol.fail(TavernError.limit);
              }
              visit(child);
            }
          } else if (item is List) {
            for (final child in item) {
              visit(child);
            }
          }
        }

        visit(value);
        return value;
      }

      if (offset == total) {
        final empty = page(0);
        _check(requestCurrent);
        return empty;
      }
      // A single over-budget entry fails rather than truncating its content.
      var low = 1;
      var high = min(maxPageEntries, total - offset);
      var accepted = page(low);
      while (low < high) {
        final middle = (low + high + 1) ~/ 2;
        try {
          accepted = page(middle);
          low = middle;
        } on TavernFailure catch (failure) {
          if (failure.code != TavernError.limit) rethrow;
          high = middle - 1;
        }
      }
      _check(requestCurrent);
      return accepted;
    } on TavernFailure {
      rethrow;
    } on Object {
      TavernProtocol.fail(TavernError.unavailable);
    }
  }

  void _check([bool Function()? requestCurrent]) {
    if (_revoked || !_isCurrent()) {
      _revoked = true;
      _documentCache = null;
      TavernProtocol.fail(TavernError.stale);
    }
    if (requestCurrent != null && !requestCurrent()) {
      TavernProtocol.fail(TavernError.stale);
    }
  }
}
