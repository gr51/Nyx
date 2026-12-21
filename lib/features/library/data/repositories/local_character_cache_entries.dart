part of 'local_character_repository.dart';

final class _CardCacheEntry {
  const _CardCacheEntry({
    required this.length,
    required this.modifiedMicros,
    required this.portraitType,
    required this.portraitLength,
    required this.portraitModifiedMicros,
    required this.card,
  });

  final int length;
  final int modifiedMicros;
  final FileSystemEntityType portraitType;
  final int? portraitLength;
  final int? portraitModifiedMicros;
  final CharacterCard card;
}

final class _PublicDataCacheEntry {
  const _PublicDataCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.data,
  });
  final int size;
  final int modifiedMicros;
  final Map<String, Object?> data;
}

final class _PublicDocumentCacheEntry {
  const _PublicDocumentCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.bytes,
  });
  final int size;
  final int modifiedMicros;
  final Uint8List bytes;
}

final class _SummaryCacheEntry {
  const _SummaryCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.name,
  });
  final int size;
  final int modifiedMicros;
  final String name;
}

Future<Uint8List> _projectPublicDocumentAsync(
  Uint8List source,
  String characterId,
) => Isolate.run(
  () => projectCharacterPublicDocument(source, characterId: characterId),
);

final class _ProjectedDocumentCacheEntry {
  const _ProjectedDocumentCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.content,
  });
  final int size;
  final int modifiedMicros;
  final Map<String, Object?> content;
}

String _projectionFieldsHash(List<String> fields) {
  var hash = 0x811c9dc5;
  for (final field in fields) {
    for (final unit in field.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    hash ^= 0x1f;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

Map<String, Object?>? _projectDecodedMapFields(
  Object? decoded,
  List<String> fields,
) {
  if (decoded is! Map) return null;
  final projected = <String, Object?>{};
  for (final path in fields) {
    final segments = path.split('.');
    Object? cursor = decoded;
    var found = true;
    for (final segment in segments) {
      if (cursor is Map && cursor.containsKey(segment)) {
        cursor = cursor[segment];
      } else {
        found = false;
        break;
      }
    }
    if (!found) continue;
    var target = projected;
    for (var i = 0; i < segments.length - 1; i++) {
      final segment = segments[i];
      final existing = target[segment];
      if (existing is Map<String, Object?>) {
        target = existing;
      } else {
        final next = <String, Object?>{};
        target[segment] = next;
        target = next;
      }
    }
    target[segments.last] = cursor;
  }
  return projected;
}

Map<String, Object?>? _projectFieldsFromPublicBytes(
  Uint8List publicBytes,
  List<String> fields,
) => _projectDecodedMapFields(jsonDecode(utf8.decode(publicBytes)), fields);

Future<Map<String, Object?>?> _projectFieldsFromPublicBytesAsync(
  Uint8List publicBytes,
  List<String> fields,
) => Isolate.run(() => _projectFieldsFromPublicBytes(publicBytes, fields));

Map<String, Object?>? _projectPublicAndFields(
  Uint8List source,
  String characterId,
  List<String> fields,
) {
  final publicBytes = projectCharacterPublicDocument(
    source,
    characterId: characterId,
  );
  return _projectFieldsFromPublicBytes(publicBytes, fields);
}

Future<Map<String, Object?>?> _projectPublicAndFieldsAsync(
  Uint8List source,
  String characterId,
  List<String> fields,
) => Isolate.run(() => _projectPublicAndFields(source, characterId, fields));

Uint8List _prepareReplacedCardDocument({
  required Uint8List source,
  required Uint8List before,
  required Uint8List snapshot,
  required String characterId,
  required Uint8List? offlineAssets,
}) {
  final current = projectCharacterPublicDocument(
    source,
    characterId: characterId,
  );
  if (!sameCharacterPublicDocument(before, current)) {
    throw const CharacterSaveException(CharacterSaveIssue.conflict);
  }
  final next = replaceCharacterPublicDocument(
    source,
    snapshot,
    characterId: characterId,
    currentPublicDocument: current,
  );
  if (offlineAssets != null) {
    CharacterOfflineAssetDocument.decode(offlineAssets, next);
  }
  return next;
}

Future<Uint8List> _prepareReplacedCardDocumentAsync({
  required Uint8List source,
  required Uint8List before,
  required Uint8List snapshot,
  required String characterId,
  required Uint8List? offlineAssets,
}) => Isolate.run(
  () => _prepareReplacedCardDocument(
    source: source,
    before: before,
    snapshot: snapshot,
    characterId: characterId,
    offlineAssets: offlineAssets,
  ),
);

final class _VariableSnapshotCacheEntry {
  const _VariableSnapshotCacheEntry({
    required this.size,
    required this.modifiedMicros,
    required this.generation,
    required this.snapshot,
  });
  final int size;
  final int modifiedMicros;
  final String generation;
  final VariableSnapshot snapshot;
}

/// 在独立 isolate 中提取公开数据。闭包必须是顶层函数的局部闭包，
/// 否则会连同仓库实例一起被发送，仓库持有的 Future 不可跨 isolate 传递。
Future<Map<String, Object?>?> _extractPublicDataAsync(Uint8List source) =>
    Isolate.run(() => _extractPublicData(source));

Map<String, Object?>? _extractPublicData(Uint8List source) {
  final root = jsonDecode(utf8.decode(source));
  if (root is! Map<String, dynamic>) return null;
  // 原生叙事卡不把保留扩展提供给酒馆脚本、正则和世界书适配器。
  if (root['format'] == 'nyxcard') return const {};
  final spec = root['spec'];
  final fields = (spec == 'chara_card_v2' || spec == 'chara_card_v3')
      ? root['data']
      : root;
  if (fields is! Map<String, dynamic>) return null;
  return <String, Object?>{
    if (fields['extensions'] is Map<String, dynamic>)
      'extensions': fields['extensions'],
    if (fields['character_book'] is Map<String, dynamic>)
      'character_book': fields['character_book'],
  };
}

/// 独立 isolate 解码角色离线素材侧车（跳过重复读取角色主文档与逐图魔数重检）。
Future<Map<String, Uint8List>> _decodeOfflineAssetBundleAsync(
  Uint8List stored,
) => Isolate.run(() => _decodeOfflineAssetBundleFast(stored));

Map<String, Uint8List> _decodeOfflineAssetBundleFast(Uint8List stored) {
  final raw = jsonDecode(utf8.decode(stored));
  if (raw is! Map<String, dynamic>) {
    throw const FormatException('Invalid character offline asset bundle');
  }
  final result = <String, Uint8List>{};
  for (final entry in raw.entries) {
    final text = entry.value;
    if (text is! String) continue;
    final bytes = base64Decode(text);
    if (bytes.isNotEmpty) {
      result[entry.key] = bytes;
    }
  }
  return result;
}

const _asyncDocumentThresholdBytes = 64 * 1024;
const _asyncPrepareImportThresholdBytes = 16 * 1024;

Future<CharacterCard> _decodeCharacterDocumentAsync(
  Uint8List bytes,
  String id,
) => bytes.length >= _asyncDocumentThresholdBytes
    ? Isolate.run(() => decodeCharacterDocument(bytes, id: id))
    : Future.value(decodeCharacterDocument(bytes, id: id));

/// 大卡沿用完整信封与原生配置校验，只将解码计算移出界面 isolate。
Future<NyxCardNativeBlueprint?> _decodeNativeBlueprintAsync(Uint8List source) =>
    source.length >= _asyncDocumentThresholdBytes
    ? Isolate.run(() => _decodeNativeBlueprint(source))
    : Future.value(_decodeNativeBlueprint(source));

NyxCardNativeBlueprint? _decodeNativeBlueprint(Uint8List source) {
  final envelope = decodeNyxCardDocument(source);
  return envelope is NyxCardDocumentSuccess
      ? decodeNyxCardNativeBlueprint(envelope)
      : null;
}

Future<Uint8List> _prepareImportDocumentAsync(Uint8List bytes, String id) =>
    bytes.length >= _asyncPrepareImportThresholdBytes
    ? Isolate.run(() => CharacterVariableDocument.prepareImport(bytes, id))
    : Future.value(CharacterVariableDocument.prepareImport(bytes, id));

Future<Uint8List> _encodeOfflineAssetsAsync(
  Uint8List source,
  Map<String, Uint8List> assets,
) => Isolate.run(() => CharacterOfflineAssetDocument.encode(assets, source));

Future<Uint8List?> _backfillOfflineAssetsAsync(
  Uint8List source,
  Uint8List? expected,
  Map<String, Uint8List> assets,
) => Isolate.run(() {
  final existing = expected == null
      ? const <String, Uint8List>{}
      : CharacterOfflineAssetDocument.decode(expected, source);
  final declared = CharacterOfflineAssetDocument.declaredPaths(source).toSet();
  final selection = CharacterOfflineAssetSelection();
  for (final entry in existing.entries) {
    selection.add(entry.key, entry.value);
  }
  for (final entry in assets.entries) {
    // 保留已有同路径素材；只补现存卡仍声明且放得下的缺项。
    if (declared.contains(entry.key) &&
        selection.canAdd(entry.key, entry.value.length) &&
        isUsableCharacterOfflineAsset(entry.key, entry.value)) {
      selection.add(entry.key, entry.value);
    }
  }
  final next = selection.toMap();
  if (next.length == existing.length) return null;
  return CharacterOfflineAssetDocument.encode(next, source);
});

Future<Uint8List?> _encodeEmptyNativeScriptFilesAsync(Uint8List source) =>
    source.length >= _asyncDocumentThresholdBytes
    ? Isolate.run(() => _encodeEmptyNativeScriptFiles(source))
    : Future.value(_encodeEmptyNativeScriptFiles(source));

Uint8List? _encodeEmptyNativeScriptFiles(Uint8List source) {
  if (CharacterNativeScriptDocument.blueprintOf(source) == null) return null;
  return CharacterNativeScriptDocument.encode(const {}, source);
}

Future<Uint8List> _encodeNativeScriptFilesAsync(
  Uint8List source,
  Map<String, Uint8List> files,
) => Isolate.run(() => CharacterNativeScriptDocument.encode(files, source));

Future<Uint8List?> _backfillNativeScriptFilesAsync(
  Uint8List source,
  Uint8List? expected,
  Map<String, Uint8List> files,
) => Isolate.run(() {
  final existing = expected == null
      ? const <String, Uint8List>{}
      : CharacterNativeScriptDocument.decode(expected, source);
  final script = CharacterNativeScriptDocument.blueprintOf(source);
  final selection = <String, Uint8List>{...existing};
  for (final entry in files.entries) {
    if (script?.files.contains(entry.key) ?? false) {
      selection.putIfAbsent(entry.key, () => entry.value);
    }
  }
  if (selection.length == existing.length) return null;
  return CharacterNativeScriptDocument.encode(selection, source);
});
