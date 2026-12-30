// 统一协调各导入入口的路由顺序：Nyx 原生显式标识优先保护 → 已注册导入前插件 → 原生回退。
import 'dart:async';
import 'dart:typed_data';

import 'package:nyx/core/import/json_format_probe.dart';
import 'package:nyx/features/chat_resources/data/services/quick_phrase_codec.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/library/data/services/character_archive_reader.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/nyxcard_document_codec.dart';
import 'package:nyx/features/library/data/services/png_character_metadata.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

/// 仅依据 Nyx 自有显式格式标识判断是否为 Nyx 原生输入，不识别任何酒馆或第三方格式。
enum NyxNativeImportMarker {
  nyxCard,
  quickPhrase,
  resourceBundle,
  chatExport,
  modelConfiguration,
  pluginPackage,
}

NyxNativeImportMarker? detectNyxNativeMarker(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  if (isPng(bytes)) {
    try {
      final metadata = readCharacterPngDocument(bytes);
      if (metadata == null) return null;
      return probeJsonFormat(metadata).format == nyxCardDocumentFormat
          ? NyxNativeImportMarker.nyxCard
          : null;
    } catch (_) {
      return null;
    }
  }
  if (_looksLikeZip(bytes)) {
    try {
      final archive = CharacterArchiveReader(bytes);
      final card = archive.readFile('card.json');
      if (card != null) {
        return probeJsonFormat(card).format == nyxCardDocumentFormat
            ? NyxNativeImportMarker.nyxCard
            : null;
      }
      if (archive.containsFile('manifest.json') &&
          archive.filePaths.any(
            (path) => path.endsWith('.js') || path.endsWith('.mjs'),
          )) {
        return NyxNativeImportMarker.pluginPackage;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
  final clean = stripUtf8Bom(bytes);
  final first = clean.indexWhere((byte) => ![9, 10, 13, 32].contains(byte));
  if (first < 0 || clean[first] != 0x7b) return null;
  try {
    final markers = probeJsonFormat(clean);
    if (!markers.hasFormat) return null;
    return switch (markers.format) {
      nyxCardDocumentFormat => NyxNativeImportMarker.nyxCard,
      QuickPhraseCodec.format => NyxNativeImportMarker.quickPhrase,
      ResourceBundleMapper.format => NyxNativeImportMarker.resourceBundle,
      nyxChatExportFormat => NyxNativeImportMarker.chatExport,
      'nyx-model-configuration' => NyxNativeImportMarker.modelConfiguration,
      _ => null,
    };
  } catch (_) {
    return null;
  }
}

bool _looksLikeZip(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4b &&
    ((bytes[2] == 3 && bytes[3] == 4) ||
        (bytes[2] == 5 && bytes[3] == 6) ||
        (bytes[2] == 7 && bytes[3] == 8));

/// 统一协调单个文件的导入分发：
/// 1. 若带明确的 Nyx 原生标识且当前入口保护它，直接走原生解析，防止插件劫持原生格式；
/// 2. 否则询问已注册的导入前插件（handled / rejected / unhandled）；
/// 3. 插件全部 unhandled 时再走原生回退。
final class ImportCoordinator {
  const ImportCoordinator({this.importers});

  final NyxImporterRegistry? importers;

  NyxImporterRegistry get _registry => importers ?? NyxImporterRegistry.instance;

  Future<T> dispatch<T>({
    required String fileName,
    required Uint8List bytes,
    required Future<T> Function() parseNative,
    required bool Function(NyxImportResult result) accepts,
    required Future<T> Function(NyxImportHandled handled) onPluginHandled,
    required Never Function(NyxImportRejected rejected) onPluginRejected,
    required Future<T> Function(Object? pluginError) onUnhandledFallback,
    bool Function(NyxImporter importer, String reason, String? kind)?
    acceptsRejection,
    void Function(Object error)? onPluginError,
  }) async {
    if (detectNyxNativeMarker(bytes) != null) {
      return parseNative();
    }
    final outcome = await _registry.resolveOutcome(
      fileName,
      bytes,
      accepts: accepts,
      acceptsRejection: acceptsRejection,
      onError: onPluginError,
    );
    return switch (outcome) {
      NyxImportHandled() => onPluginHandled(outcome),
      NyxImportRejected() => onPluginRejected(outcome),
      NyxImportUnhandled(:final lastError) => onUnhandledFallback(lastError),
    };
  }
}
