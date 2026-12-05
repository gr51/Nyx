// 按字节签名和确定的结构优先级识别文件，不以试跑宽松导入器判定种类。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/features/chat_resources/data/services/quick_phrase_codec.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_import_files.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/data/services/character_archive_reader.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/nyxcard_document_codec.dart';
import 'package:nyx/features/library/data/services/png_character_metadata.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/models/character_import_limits.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_exchange.dart';
import 'package:nyx/features/plugins/data/services/plugin_archive_validator.dart';
import 'package:nyx/features/stories/data/services/chat_jsonl_codec.dart';

import '../../domain/models/smart_import_detection.dart';
import 'smart_import_json_probe.dart';

/// 优先级：PNG/ZIP → 原生 format → 角色 spec → JSONL 首行 →
/// 酒馆助手单文件脚本 → 旧角色卡 → prompts 预设 → entries 世界书 → findRegex 正则。
/// Nyx 信封不降级；作者 format 扩展仅随明确 V2/V3 spec 兼容；ZIP 中角色优先。
SmartImportDetection detectSmartImport(Uint8List bytes) {
  if (bytes.length > maxCardFileBytes) {
    throw const SmartImportException(SmartImportIssue.tooLarge);
  }
  if (isPng(bytes)) {
    return inspectCharacterPng(bytes) == null
        ? const SmartImportDetection(
            SmartImportKind.unknown,
            unknownReason: SmartImportUnknownReason.pngWithoutCard,
          )
        : const SmartImportDetection(SmartImportKind.character);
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
        return const SmartImportDetection(SmartImportKind.character);
      }
      if (archive.containsFile('manifest.json') &&
          archive.filePaths.any(
            (path) => path.endsWith('.js') || path.endsWith('.mjs'),
          )) {
        const limits = PluginPackageLimits();
        if (archive.entryCount > limits.fileCount ||
            archive.uncompressedBytes > limits.totalBytes ||
            archive.largestFileBytes > limits.fileBytes) {
          throw const SmartImportException(SmartImportIssue.tooLarge);
        }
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
  final markers = probeSmartJson(
    Uint8List.sublistView(
      clean,
      0,
      clean.length > maxCardDocumentBytes ? maxCardDocumentBytes : clean.length,
    ),
  );
  if (markers.hasFormat) {
    final kind = switch (markers.format) {
      nyxCardDocumentFormat => SmartImportKind.character,
      QuickPhraseCodec.format => SmartImportKind.quickPhrase,
      ResourceBundleMapper.format => SmartImportKind.resourceBundle,
      'nyx-model-configuration' => SmartImportKind.modelConfiguration,
      _ => SmartImportKind.unknown,
    };
    if (kind == SmartImportKind.character &&
        bytes.length > maxCardDocumentBytes) {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    }
    if (kind == SmartImportKind.modelConfiguration &&
        bytes.length > ModelConfigurationExchange.maxBytes) {
      throw const SmartImportException(SmartImportIssue.tooLarge);
    }
    if (kind == SmartImportKind.quickPhrase &&
        bytes.length > QuickPhraseCodec.maxBytes) {
      throw const QuickPhraseExchangeException(
        QuickPhraseExchangeIssue.tooLarge,
      );
    }
    if (kind == SmartImportKind.resourceBundle &&
        bytes.length > ResourceBundleMapper.maxBytes) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    if (kind != SmartImportKind.unknown) return SmartImportDetection(kind);
  }
  // 未知 format 是另一种交换信封，不按同时出现的 spec 猜测为角色卡。
  if (markers.hasFormat) {
    return const SmartImportDetection(
      SmartImportKind.unknown,
      unknownReason: SmartImportUnknownReason.unrecognized,
    );
  }
  if (markers.hasSpec) {
    final cardFormat = characterCardFormatForEnvelope(
      hasFormat: markers.hasFormat,
      format: markers.format,
      hasSpec: markers.hasSpec,
      spec: markers.spec,
    );
    if (cardFormat != null) {
      if (bytes.length > maxCardDocumentBytes) {
        throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
      }
      return const SmartImportDetection(SmartImportKind.character);
    }
    // 未来的角色卡 spec 交给角色导入器报告不支持，不回退成其他资源。
    final spec = markers.spec;
    if (spec is String && spec.startsWith('chara_card_')) {
      if (bytes.length > maxCardDocumentBytes) {
        throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
      }
      return const SmartImportDetection(SmartImportKind.character);
    }
    if (spec != 'lorebook_v3') {
      return const SmartImportDetection(
        SmartImportKind.unknown,
        unknownReason: SmartImportUnknownReason.unrecognized,
      );
    }
  }
  // Only decode the first line to recognize a chat; its body may be opaque or
  // invalid here, and belongs exclusively to the chat import confirmation flow.
  final lineEnd = clean.indexOf(10);
  final headerEnd = lineEnd < 0 ? clean.length : lineEnd;
  if (markers.chatHeader && headerEnd > ChatJsonlCodec.maxLineBytes) {
    throw const SmartImportException(SmartImportIssue.tooLarge);
  }
  if (!markers.hasSpec && headerEnd <= ChatJsonlCodec.maxLineBytes) {
    try {
      final header = jsonDecode(utf8.decode(clean.sublist(0, headerEnd)));
      if (header is Map &&
          header['user_name'] is String &&
          header['character_name'] is String &&
          header['chat_metadata'] is Map) {
        if (bytes.length > ChatJsonlCodec.maxBytes) {
          throw const SmartImportException(SmartImportIssue.tooLarge);
        }
        return const SmartImportDetection(SmartImportKind.chatHistory);
      }
    } on FormatException {
      // A pretty-printed JSON document is not a JSONL header.
    }
  }
  // 原生格式和 JSONL 有各自的预算；普通 JSON 不在扫描范围之外解码。
  if (bytes.length > maxCardDocumentBytes) {
    throw const SmartImportException(SmartImportIssue.tooLarge);
  }
  final Object? root;
  try {
    root = jsonDecode(utf8.decode(clean));
  } on FormatException {
    throw const SmartImportException(SmartImportIssue.unreadable);
  }
  final SmartImportKind kind;
  if (root is Map) {
    final data = root['data'];
    final legacy = !root.containsKey('format') && !root.containsKey('spec');
    if (legacy &&
        root['type'] == 'script' &&
        root['name'] is String &&
        root['content'] is String) {
      kind = SmartImportKind.tavernHelperScript;
    } else if (legacy &&
        root['name'] is String &&
        root['description'] is String &&
        root['first_mes'] is String) {
      kind = SmartImportKind.character;
    } else if (root['prompts'] is List) {
      kind = SmartImportKind.preset;
    } else if (_entries(root['entries']) ||
        (data is Map && _entries(data['entries']))) {
      kind = SmartImportKind.worldbook;
    } else if (root['findRegex'] is String) {
      kind = SmartImportKind.regex;
    } else {
      kind = SmartImportKind.unknown;
    }
  } else if (root is List &&
      root.isNotEmpty &&
      root.any((item) => item is Map && item['findRegex'] is String)) {
    kind = SmartImportKind.regex;
  } else {
    kind = SmartImportKind.unknown;
  }
  if ((kind == SmartImportKind.preset ||
          kind == SmartImportKind.worldbook ||
          kind == SmartImportKind.regex) &&
      bytes.length > ResourceImportFiles.maxFileBytes) {
    throw const ResourceImportException(ResourceImportIssue.tooLarge);
  }
  return SmartImportDetection(kind);
}

Uint8List withoutSmartImportBom(Uint8List bytes) =>
    bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf
    ? Uint8List.sublistView(bytes, 3)
    : bytes;

bool _entries(Object? value) => value is List || value is Map;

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
