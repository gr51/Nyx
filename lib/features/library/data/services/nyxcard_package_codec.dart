// 编解码 NyxCard v1 ZIP，独立校验被动素材与原生执行域的完整文件快照。
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/local_document_port.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_export.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_archive_reader.dart';
import 'character_card_encoder.dart';
import 'character_native_script_document.dart';
import 'nyx_card_script_codec.dart';
import 'character_offline_assets.dart';
import 'character_offline_image.dart';
import 'nyxcard_document_codec.dart';
import 'png_character_metadata.dart';

const _cardEntry = 'card.json';
// 托管封面与作者声明及素材侧车分开；仅识别这个固定包内名。
const _coverEntry = '_nyx/portrait.png';
final _maxExportBytes = min(maxCardFileBytes, maxLocalDocumentSaveBytes);

// 素材路径只允许 ASCII，ZIP 头中的文件名长度与字符数相同。
int _overhead(String path) => 76 + 2 * path.length;
int _storedBytes(Map<String, Uint8List> entries) => entries.entries.fold<int>(
  22,
  (total, entry) => total + _overhead(entry.key) + entry.value.length,
);

/// archive、card 和 sourceDocument 由统一 ZIP 入口的一次预检与解析提供。
CharacterImportDraft decodeNyxCardPackage({
  required CharacterArchiveReader archive,
  required Uint8List sourceDocument,
  required CharacterCard card,
}) {
  if (card.format != CharacterCardFormat.nyxCard) _invalidImport();
  final result = decodeNyxCardDocument(sourceDocument);
  if (result is! NyxCardDocumentSuccess) _invalidImport();
  try {
    final declarations = _assetDeclarations(result.document);
    final paths = declarations.keys.toSet();
    final script = CharacterNativeScriptDocument.blueprintOf(sourceDocument);
    final scriptPaths = script?.files.toSet() ?? const <String>{};
    final hasCover = archive.fileSize(_coverEntry) != null;
    // 两个文件域分别声明、分别限额，不把脚本或执行域素材送进兼容离线目录。
    if (archive.filePaths.any(
      (path) => path != _cardEntry && path != _coverEntry &&
          !paths.contains(path) && !scriptPaths.contains(path),
    )) {
      _invalidImport();
    }
    if (archive.filePaths.length >
        CharacterOfflineAssetSelection.maxEntries +
            NyxCardScriptCodec.limits.fileCount + 2) {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    }
    final scriptSizes = <String, int>{};
    for (final path in scriptPaths) {
      final size = archive.fileSize(path);
      if (size == null) _invalidImport();
      scriptSizes[path] = size;
    }
    CharacterNativeScriptDocument.checkFileSizes(script, scriptSizes);
    final nativeScriptFiles = CharacterNativeScriptDocument.validateFiles(script, {
      for (final path in scriptPaths) path: archive.readFile(path) ?? _invalidImport(),
    });
    final selection = CharacterOfflineAssetSelection();
    for (final path in paths) {
      final size = archive.fileSize(path);
      if (size == null) _invalidImport();
      if (!selection.canAdd(path, size)) {
        throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
      }
      final bytes = archive.readFile(path);
      if (bytes == null || !isUsableCharacterOfflineAsset(path, bytes)) {
        _invalidImport();
      }
      if (!selection.add(path, bytes)) {
        throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
      }
    }
    final assets = selection.toMap();
    final cover = hasCover ? archive.readFile(_coverEntry) : null;
    if (hasCover &&
        (cover == null || !isStaticCharacterOfflineImage(_coverEntry, cover))) {
      _invalidImport();
    }
    final portraitPath = _portraitPath(declarations);
    return CharacterImportDraft(
      card: card,
      sourceDocument: sourceDocument,
      portraitBytes: cover ?? assets[portraitPath],
      portraitNeedsNormalization: cover == null && portraitPath != null &&
          characterOfflineImageExtension(portraitPath) != 'png',
      portraitIsOptional: hasCover || portraitPath != null,
      offlineAssets: assets,
      nativeScriptFiles: nativeScriptFiles,
    );
  } on NyxCardScriptLimitException {
    throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
  } on FormatException {
    _invalidImport();
  }
}

/// .nyxcard 的新导出使用 ZIP；旧的 v1 JSON 仍由 JSON 解码入口读取。
Future<CharacterExportDocument> encodeNyxCardPackageExport(
  CharacterCard card, {
  required Uint8List? sourceDocument,
  required Uint8List? portraitBytes,
  Map<String, Uint8List> offlineAssets = const {},
  Map<String, List<int>> nativeScriptFiles = const {},
}) => Isolate.run(() => _encodePackage(
  card,
  sourceDocument: sourceDocument,
  portraitBytes: portraitBytes,
  offlineAssets: offlineAssets,
  nativeScriptFiles: nativeScriptFiles,
));

CharacterExportDocument _encodePackage(
  CharacterCard card, {
  required Uint8List? sourceDocument,
  required Uint8List? portraitBytes,
  required Map<String, Uint8List> offlineAssets,
  required Map<String, List<int>> nativeScriptFiles,
}) {
  final metadata = encodeNyxCharacterCardExport(
    card,
    sourceDocument: sourceDocument,
  );
  try {
    final result = decodeNyxCardDocument(metadata.bytes);
    if (result is! NyxCardDocumentSuccess) {
      throw const CharacterExportException(CharacterExportIssue.invalidCard);
    }
    final declarations = _assetDeclarations(result.document);
    final scriptFiles = CharacterNativeScriptDocument.validateFiles(
      CharacterNativeScriptDocument.blueprintOf(metadata.bytes),
      nativeScriptFiles,
    );
    final entries = <String, Uint8List>{
      _cardEntry: metadata.bytes,
      ...scriptFiles,
    };
    final selection = CharacterOfflineAssetSelection();
    for (final path in declarations.keys) {
      final bytes = offlineAssets[path];
      if (bytes == null || !isUsableCharacterOfflineAsset(path, bytes)) {
        throw const CharacterExportException(CharacterExportIssue.unsupportedResources);
      }
      if (!selection.add(path, bytes)) {
        throw const CharacterExportException(CharacterExportIssue.tooLarge);
      }
      entries[path] = bytes;
    }
    // 托管头像只来自仓库固定私有文件；不读取 avatar 或卡片中的任意路径。
    if (portraitBytes != null) {
      try {
        final cleanPortrait = rewriteCharacterPngForExport(
          portraitBytes,
          maxBytes: _maxExportBytes - _storedBytes(entries) - _overhead(_coverEntry),
        );
        if (!isStaticCharacterOfflineImage(_coverEntry, cleanPortrait)) {
          throw const CharacterExportException(CharacterExportIssue.invalidPortrait);
        }
        entries[_coverEntry] = cleanPortrait;
      } on CharacterImportException catch (error) {
        throw CharacterExportException(
          error.issue == CharacterImportIssue.fileTooLarge
              ? CharacterExportIssue.tooLarge
              : CharacterExportIssue.invalidPortrait,
        );
      }
    }
    if (_storedBytes(entries) > _maxExportBytes) {
      throw const CharacterExportException(CharacterExportIssue.tooLarge);
    }
    final archive = Archive();
    for (final entry in entries.entries) {
      archive.addFile(ArchiveFile.noCompress(entry.key, entry.value.length, entry.value));
    }
    final encoded = ZipEncoder().encode(archive, modified: DateTime.utc(1980));
    if (encoded == null || encoded.isEmpty) {
      throw const CharacterExportException(CharacterExportIssue.invalidCard);
    }
    if (encoded.length > _maxExportBytes) {
      throw const CharacterExportException(CharacterExportIssue.tooLarge);
    }
    final bytes = encoded is Uint8List ? encoded : Uint8List.fromList(encoded);
    // 同一目录规则也用于导出，防止相互遮挡的声明生成无法回导的 ZIP。
    CharacterArchiveReader(bytes);
    return (suggestedName: metadata.suggestedName, bytes: bytes);
  } on CharacterImportException catch (error) {
    throw CharacterExportException(
      error.issue == CharacterImportIssue.fileTooLarge
          ? CharacterExportIssue.tooLarge
          : CharacterExportIssue.unsupportedResources,
    );
  } on NyxCardScriptLimitException {
    throw const CharacterExportException(CharacterExportIssue.tooLarge);
  } on FormatException {
    throw const CharacterExportException(CharacterExportIssue.unsupportedResources);
  }
}

Map<String, Map<String, Object?>> _assetDeclarations(Map<String, Object?> root) {
  final value = root['assets'];
  if (value == null) return const {};
  if (value is! List<Object?> || value.length > CharacterOfflineAssetSelection.maxEntries) {
    throw const FormatException('Invalid native assets');
  }
  final result = <String, Map<String, Object?>>{};
  final folded = <String>{};
  for (final item in value) {
    if (item is! Map<String, Object?> || item['uri'] is! String) {
      throw const FormatException('Invalid native asset declaration');
    }
    final path = embeddedCharacterAssetPath(item['uri'] as String);
    if (path == null || !isCharacterOfflineAssetPath(path)) {
      throw const FormatException('Invalid native asset path');
    }
    final foldedPath = path.toLowerCase();
    if (foldedPath.startsWith('_nyx/') ||
        foldedPath.startsWith('native/') ||
        foldedPath.startsWith('$_cardEntry/') ||
        !folded.add(foldedPath)) {
      throw const FormatException('Conflicting native asset path');
    }
    final extension = characterOfflineImageExtension(path);
    final mime = compatibilityAssetMimeTypes[extension];
    final type = item['type'];
    if (mime == null || type is! String ||
        !(extension == 'woff' || extension == 'woff2'
            ? type == 'font'
            : _imageTypes.contains(type))) {
      throw const FormatException('Invalid native asset type');
    }
    final ext = item['ext'];
    if (ext != null && ext != extension) {
      throw const FormatException('Invalid native asset extension');
    }
    for (final key in const ['mimeType', 'mime_type', 'mime']) {
      if (item.containsKey(key) && item[key] != mime) {
        throw const FormatException('Invalid native asset MIME');
      }
    }
    result[path] = item;
  }
  for (final path in folded) {
    var separator = path.indexOf('/');
    while (separator >= 0) {
      if (folded.contains(path.substring(0, separator))) {
        throw const FormatException('Conflicting native asset path');
      }
      separator = path.indexOf('/', separator + 1);
    }
  }
  return result;
}

String? _portraitPath(Map<String, Map<String, Object?>> declarations) {
  String? first;
  for (final entry in declarations.entries) {
    if (entry.value['type'] != 'icon' ||
        !_portraitExtensions.contains(characterOfflineImageExtension(entry.key))) {
      continue;
    }
    if (entry.value['name'] == 'main') return entry.key;
    first ??= entry.key;
  }
  return first;
}

const _imageTypes = {'icon', 'image', 'background', 'emotion', 'expression'};
const _portraitExtensions = {'png', 'jpg', 'jpeg', 'webp'};

Never _invalidImport() =>
    throw const CharacterImportException(CharacterImportIssue.invalidCard);
