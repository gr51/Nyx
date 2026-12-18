// 按字节签名和 Nyx 原生显式 format 标记识别文件；兼容格式交由已注册导入前插件处理。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/import/json_format_probe.dart';
import 'package:nyx/features/chat_resources/data/services/quick_phrase_codec.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/library/data/services/character_archive_reader.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/nyxcard_document_codec.dart';
import 'package:nyx/features/library/data/services/png_character_metadata.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_exchange.dart';

import '../../domain/models/smart_import_detection.dart';
import 'smart_import_json_probe.dart';

/// 优先级：PNG/ZIP → 原生 format →（非 nativeOnly 时）单文件脚本引导；
/// 其余兼容格式由导入协调器先交已注册插件解析，宿主不再嗅探酒馆格式字段。
SmartImportDetection detectSmartImport(
  Uint8List bytes, {
  bool nativeOnly = false,
}) {
  if (isPng(bytes)) {
    try {
      final metadata = readCharacterPngDocument(bytes);
      if (metadata == null) {
        if (nativeOnly) {
          return const SmartImportDetection(SmartImportKind.unknown);
        }
        return const SmartImportDetection(
          SmartImportKind.unknown,
          unknownReason: SmartImportUnknownReason.pngWithoutCard,
        );
      }
      final markers = probeSmartJson(metadata);
      if (markers.format == nyxCardDocumentFormat) {
        return const SmartImportDetection(SmartImportKind.character);
      }
      return const SmartImportDetection(
        SmartImportKind.unknown,
        unknownReason: SmartImportUnknownReason.unrecognized,
      );
    } on CharacterImportException catch (failure) {
      throw SmartImportException(
        failure.issue == CharacterImportIssue.fileTooLarge
            ? SmartImportIssue.tooLarge
            : SmartImportIssue.unreadable,
      );
    }
  }
  if (_zip(bytes)) {
    if (_emptyZip(bytes)) {
      return const SmartImportDetection(
        SmartImportKind.unknown,
        unknownReason: SmartImportUnknownReason.unrelatedZip,
      );
    }
    try {
      final archive = CharacterArchiveReader(bytes);
      if (archive.containsFile('card.json')) {
        if (probeSmartJson(archive.readFile('card.json')!).format ==
            nyxCardDocumentFormat) {
          return const SmartImportDetection(SmartImportKind.character);
        }
        return const SmartImportDetection(
          SmartImportKind.unknown,
          unknownReason: SmartImportUnknownReason.unrecognized,
        );
      }
      if (archive.containsFile('manifest.json') &&
          archive.filePaths.any(
            (path) => path.endsWith('.js') || path.endsWith('.mjs'),
          )) {
        return const SmartImportDetection(SmartImportKind.plugin);
      }
      return const SmartImportDetection(
        SmartImportKind.unknown,
        unknownReason: SmartImportUnknownReason.unrelatedZip,
      );
    } on CharacterImportException catch (failure) {
      throw SmartImportException(
        failure.issue == CharacterImportIssue.fileTooLarge
            ? SmartImportIssue.tooLarge
            : SmartImportIssue.unreadable,
      );
    } on FormatException {
      throw const SmartImportException(SmartImportIssue.unreadable);
    }
  }
  final clean = withoutSmartImportBom(bytes);
  final first = clean.indexWhere((byte) => ![9, 10, 13, 32].contains(byte));
  if (first < 0 || (clean[first] != 0x7b && clean[first] != 0x5b)) {
    return const SmartImportDetection(
      SmartImportKind.unknown,
      unknownReason: SmartImportUnknownReason.unrecognized,
    );
  }
  final markers = probeSmartJson(clean);
  if (markers.hasFormat) {
    final kind = switch (markers.format) {
      nyxCardDocumentFormat => SmartImportKind.character,
      QuickPhraseCodec.format => SmartImportKind.quickPhrase,
      ResourceBundleMapper.format => SmartImportKind.resourceBundle,
      nyxChatExportFormat => SmartImportKind.chatHistory,
      'nyx-model-configuration' => SmartImportKind.modelConfiguration,
      _ => SmartImportKind.unknown,
    };
    if (kind == SmartImportKind.modelConfiguration &&
        bytes.length > ModelConfigurationExchange.maxBytes) {
      throw const SmartImportException(SmartImportIssue.tooLarge);
    }
    if (kind != SmartImportKind.unknown) return SmartImportDetection(kind);
  }
  if (nativeOnly || markers.hasFormat || markers.hasSpec) {
    return const SmartImportDetection(
      SmartImportKind.unknown,
      unknownReason: SmartImportUnknownReason.unrecognized,
    );
  }
  final Object? root;
  try {
    root = jsonDecode(utf8.decode(clean));
  } on FormatException {
    throw const SmartImportException(SmartImportIssue.unreadable);
  }
  if (root is Map &&
      root['type'] == 'script' &&
      root['name'] is String &&
      root['content'] is String) {
    return const SmartImportDetection(SmartImportKind.tavernHelperScript);
  }
  return const SmartImportDetection(
    SmartImportKind.unknown,
    unknownReason: SmartImportUnknownReason.unrecognized,
  );
}

Uint8List withoutSmartImportBom(Uint8List bytes) =>
    bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf
    ? Uint8List.sublistView(bytes, 3)
    : bytes;

bool _zip(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4b &&
    ((bytes[2] == 3 && bytes[3] == 4) ||
        (bytes[2] == 5 && bytes[3] == 6) ||
        (bytes[2] == 7 && bytes[3] == 8));

bool _emptyZip(Uint8List bytes) {
  if (bytes.length < 22 || bytes[2] != 5 || bytes[3] != 6) {
    return false;
  }
  final data = ByteData.sublistView(bytes);
  return bytes.length == 22 + data.getUint16(20, Endian.little) &&
      bytes.sublist(4, 20).every((byte) => byte == 0);
}
