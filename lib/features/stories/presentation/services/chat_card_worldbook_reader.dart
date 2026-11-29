// 将当前会话选中的世界书投影为角色卡脚本可读取的现代契约。
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_resource_dto_mapper.dart';

import '../../domain/models/chat_resource_selection.dart';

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
    this._chatNames,
    this._isCurrent,
    this._revisions,
    this._activation,
    this._catalogRevision,
  );

  final Map<String, Worldbook> _books;
  final String? _primary;
  final List<String?> _chatNames;
  final bool Function() _isCurrent;
  final Map<String, String> _revisions;
  final String _activation;
  int _catalogRevision;
  final _projectionRevisions = <String, ({String name, String revision})>{};
  int _cacheBump = 0;
  bool _revoked = false;
  static const maxPageEntries = 64;
  static const maxBookEntries = 1000;
  static const maxLegacyReadBytes = 1024 * 1024;

  /// Flat legacy reads use the card transport budget. Each entry
  /// still has the strict JSON boundary; modern pages retain their 256 KiB cap.
  static List<Object?> copyEntries(List<Object?> entries) {
    if (entries.length > maxBookEntries) KernelProtocol.fail(KernelError.limit);
    final copied = <Object?>[];
    var bytes = 2;
    try {
      for (final entry in entries) {
        // Bound depth/nodes before encoding.
        final value = KernelProtocol.copyJson(entry);
        bytes +=
            utf8.encode(jsonEncode(value)).length + (copied.isEmpty ? 0 : 1);
        if (bytes > maxLegacyReadBytes) KernelProtocol.fail(KernelError.limit);
        copied.add(value);
      }
    } on KernelFailure {
      rethrow;
    } on Object {
      KernelProtocol.fail(KernelError.invalid);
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
    return _revisions[name] ?? KernelProtocol.fail(KernelError.unavailable);
  }

  /// A transport revision proves which frozen book was read, not write authority.
  Worldbook bookAtRevision(String name, String revision) {
    _check();
    final base = revisionForName(name);
    final projection = _projectionRevisions[revision];
    if (revision != base &&
        (projection == null || projection.name != name || projection.revision != base)) {
      KernelProtocol.fail(KernelError.stale);
    }
    return _books[name] ?? KernelProtocol.fail(KernelError.unavailable);
  }

  /// Loads the real catalog once, retaining only books referenced by the
  /// captured selection. No book bodies are sent in a synchronous name cache.
  static Future<ChatCardWorldbookReader> load({
    required ResourceCatalogRepository repository,
    required ChatResourceSelection selection,
    required bool Function() isCurrent,
    required bool Function() requestCurrent,
  }) async {
    void check() {
      if (!isCurrent() || !requestCurrent()) {
        KernelProtocol.fail(KernelError.stale);
      }
    }

    check();
    final ResourceCatalogSnapshot catalog;
    try {
      catalog = await repository.read();
    } on Object {
      check();
      KernelProtocol.fail(KernelError.unavailable);
    }
    check();

    final primaryId = selection.characterWorldbookId;
    // Match resource compilation order: prepend the card book only if the
    // session did not already select it at an explicit position.
    final scopedIds = {
      if (primaryId != null && !selection.worldbookIds.contains(primaryId))
        primaryId,
      ...selection.worldbookIds,
    };
    final byId = <String, Worldbook>{};
    for (final book in catalog.worldbooks) {
      if (!scopedIds.contains(book.id)) continue;
      if (byId.containsKey(book.id)) {
        KernelProtocol.fail(KernelError.unavailable);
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
      if (!isValidName(name)) KernelProtocol.fail(KernelError.unavailable);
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

  /// Only `current` is supported. Nyx stores a card primary and separate
  /// session selections; it has no additional character binding list.
  Map<String, Object?> getCharWorldbookNames(String character) {
    _check();
    if (character != 'current') KernelProtocol.fail(KernelError.unavailable);
    return Map.unmodifiable({
      'primary': _primary,
      'additional': const <String>[],
    });
  }

  /// Projects the singular `current` chat binding only when it is unambiguous.
  /// Null means no explicit selection; a deleted or multiple selection cannot
  /// be represented and fails instead.
  String? getChatWorldbookName(String chat) {
    _check();
    if (chat != 'current') KernelProtocol.fail(KernelError.unavailable);
    if (_chatNames.isEmpty) return null;
    if (_chatNames.length != 1 || _chatNames.single == null) {
      KernelProtocol.fail(KernelError.unavailable);
    }
    return _chatNames.single;
  }

  /// Promise counterpart: projects only the named book's entries, in catalog
  /// order. Imported UIDs are retained and generated UIDs are book-local.
  ///
  /// Includes the public strategy (keys as strings), position (including
  /// author-note and outlet types), role/depth/order, probability, recursion
  /// and timed effects. `enabled` is the stored flag, not a claim that Nyx can
  /// activate every imported strategy. Unknown positions and invalid UIDs fail
  /// the read. Outlet names, raw source/extra, group rules, match overrides,
  /// filters, automation and settings/budgets are outside this projection.
  Future<List<Map<String, Object?>>> getWorldbook(
    String name, {
    required bool Function() requestCurrent,
  }) async {
    _check(requestCurrent);
    if (!isValidName(name)) KernelProtocol.fail(KernelError.invalid);
    final book = _books[name];
    if (book == null) KernelProtocol.fail(KernelError.unavailable);
    final List<Map<String, Object?>> entries;
    try {
      final mapped = KernelResourceDtoMapper.worldbookEntries(book);
      entries = (KernelProtocol.copyJson(mapped) as List<Object?>).cast();
    } on KernelFailure {
      rethrow;
    } on Object {
      KernelProtocol.fail(KernelError.unavailable);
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
      KernelProtocol.fail(KernelError.stale);
    }
    if (!_projectionRevisions.containsKey(token) && _projectionRevisions.length >= 64) {
      KernelProtocol.fail(KernelError.limit);
    }
    _projectionRevisions[token] = (name: name, revision: base);
    return _page(entries, offset: offset, revision: revision,
        currentRevision: token, requestCurrent: requestCurrent);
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
      KernelProtocol.fail(KernelError.invalid);
    }
    final book = _books[name];
    if (book == null) KernelProtocol.fail(KernelError.unavailable);
    final currentRevision = _revisions[name]!;
    if (revision != null && revision != currentRevision) {
      KernelProtocol.fail(KernelError.stale);
    }
    // UID assignment always sees the complete frozen book, never just a page.
    return _page(KernelResourceDtoMapper.worldbookEntries(book),
        offset: offset, revision: revision, currentRevision: currentRevision,
        requestCurrent: requestCurrent);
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
      KernelProtocol.fail(KernelError.invalid);
    }
    final total = mapped.length;
    if (total > maxBookEntries) KernelProtocol.fail(KernelError.limit);
    if (offset > total) KernelProtocol.fail(KernelError.invalid);
    try {
      Map<String, Object?> page(int count) => KernelProtocol.object({
        'entries': mapped.sublist(offset, offset + count),
        'nextOffset': offset + count < total ? offset + count : null,
        'total': total,
        'revision': currentRevision,
      });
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
        } on KernelFailure catch (failure) {
          if (failure.code != KernelError.limit) rethrow;
          high = middle - 1;
        }
      }
      _check(requestCurrent);
      return accepted;
    } on KernelFailure {
      rethrow;
    } on Object {
      KernelProtocol.fail(KernelError.unavailable);
    }
  }

  void _check([bool Function()? requestCurrent]) {
    if (_revoked || !_isCurrent()) {
      _revoked = true;
      KernelProtocol.fail(KernelError.stale);
    }
    if (requestCurrent != null && !requestCurrent()) {
      KernelProtocol.fail(KernelError.stale);
    }
  }
}
