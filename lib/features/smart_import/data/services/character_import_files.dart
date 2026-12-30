// 协调角色卡与头像文件选择、后台解析及图片解码校验。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, debugPrint, kDebugMode;
import 'package:flutter/services.dart' show PlatformException;
import 'package:path_provider/path_provider.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/library/data/services/character_expression_assets.dart';
import 'package:nyx/features/library/data/services/character_portrait_validator.dart';
import 'package:nyx/features/library/data/services/nyx_character_import.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/smart_import/data/services/import_coordinator.dart';
import 'package:nyx/features/smart_import/data/services/plugin_import_payload_decoder.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

final class CharacterImportFiles {
  const CharacterImportFiles({
    this._pick = pickLocalDocument,
    this._pickFile = pickLocalFile,
    this._importers,
  });

  final PickLocalDocument _pick;
  final PickLocalFile _pickFile;
  final NyxImporterRegistry? _importers;

  Future<CharacterImportDraft?> pickCard() async {
    final debugFile = await _debugPendingImport();
    final LocalFile? file;
    try {
      file =
          (debugFile ??
          await _pickFile(
            extensions: const ['png', 'json', 'charx', 'nyxcard', 'zip'],
            maxBytes: null,
          ));
    } on LocalDocumentTooLarge {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    } on Exception {
      throw const CharacterImportException(CharacterImportIssue.unreadableFile);
    }
    if (file == null) return null;
    final selected = file;
    if (selected.bytes.isEmpty) {
      throw const CharacterImportException(CharacterImportIssue.unreadableFile);
    }
    Future<CharacterImportDraft> parseNative() async {
      final draft = await compute(decodeNyxCharacterImport, selected.bytes);
      return prepareCharacterImportPortrait(draft);
    }

    return ImportCoordinator(importers: _importers).dispatch(
      fileName: selected.name,
      bytes: selected.bytes,
      parseNative: parseNative,
      accepts: (result) => result.character != null,
      acceptsRejection: (_, _, kind) => kind == null || kind == 'character',
      onPluginError: (failure) {
        if (kDebugMode) {
          debugPrint(
            'NyxImportTrace importer error=${failure.runtimeType} code=${failure is PlatformException ? failure.code : '-'}',
          );
        }
      },
      onPluginHandled: (resolved) async {
        final decoded = await decodePluginCharacterPayload(
          resolved.result.character,
        );
        if (decoded == null) {
          throw const CharacterImportException(CharacterImportIssue.invalidCard);
        }
        final prepared = await prepareCharacterImportPortrait(decoded);
        if (!resolved.isCurrent()) {
          throw const CharacterImportException(
            CharacterImportIssue.unsupported,
          );
        }
        final extraResources = decodePluginCatalogPayload(
          resolved.result.catalog,
        );
        return prepared
            .withImportedResources(extraResources)
            .withImportLease(resolved.isCurrent);
      },
      onPluginRejected: (_) => throw const CharacterImportException(
        CharacterImportIssue.invalidCard,
      ),
      onUnhandledFallback: (importerFailure) async {
        try {
          return await parseNative();
        } on CharacterImportException catch (error) {
          if (error.issue != CharacterImportIssue.unsupported) rethrow;
          if (importerFailure case final CharacterImportException failure) {
            throw failure;
          }
          if (importerFailure case final PlatformException failure) {
            if (failure.code == 'response_too_large' ||
                failure.code == 'pending_limit') {
              throw const CharacterImportException(
                CharacterImportIssue.fileTooLarge,
              );
            }
            if (failure.code == 'callback_timeout') {
              throw const CharacterImportException(
                CharacterImportIssue.unreadableFile,
              );
            }
          }
          rethrow;
        }
      },
    );
  }

  Future<Uint8List?> pickPortrait() async {
    final bytes = await _read(['png', 'jpg', 'jpeg', 'webp']);
    if (bytes == null) return null;
    return prepareCharacterPortraitBytes(bytes);
  }

  /// 表情立绘保留原格式，避免把大图重编码成 PNG 后超过素材上限。
  Future<Uint8List?> pickExpression() async {
    final bytes = await _read(['png', 'jpg', 'jpeg', 'webp', 'gif']);
    if (bytes == null) return null;
    if (characterExpressionImageExtension(bytes) == null) {
      throw const CharacterImportException(
        CharacterImportIssue.invalidPortrait,
      );
    }
    return bytes;
  }

  Future<Uint8List?> _read(List<String> extensions) async {
    try {
      return await _pick(extensions: extensions, maxBytes: null);
    } on LocalDocumentTooLarge {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    } on Exception {
      throw const CharacterImportException(CharacterImportIssue.unreadableFile);
    }
  }
}

/// 仅调试构建：允许把卡片放在应用文档目录的 debug-import.json，
/// 绕开系统文件选择器完成导入验证。
Future<LocalFile?> _debugPendingImport() async {
  if (!kDebugMode) return null;
  try {
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/debug-import.json');
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;
    return (name: 'debug-import.json', bytes: bytes);
  } on Object {
    return null;
  }
}
