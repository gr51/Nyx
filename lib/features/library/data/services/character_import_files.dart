// 协调角色卡与头像文件选择、后台解析及图片解码校验。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, debugPrint, kDebugMode;
import 'package:flutter/services.dart' show PlatformException;
import 'package:path_provider/path_provider.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

import '../../domain/models/character_import_draft.dart';
import 'character_expression_assets.dart';
import 'character_portrait_validator.dart';
import 'nyx_character_import.dart';
import 'png_character_metadata.dart';

final class CharacterImportFiles {
  const CharacterImportFiles({
    this._pick = pickLocalDocument,
    this._pickFile = pickLocalFile,
  });

  final PickLocalDocument _pick;
  final PickLocalFile _pickFile;

  Future<CharacterImportDraft?> pickCard() async {
    final LocalFile? file;
    final debugFile = await _debugPendingImport();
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
    if (file.bytes.isEmpty) {
      throw const CharacterImportException(CharacterImportIssue.unreadableFile);
    }
    final CharacterImportDraft draft;
    try {
      if (debugFile == null && isPng(file.bytes)) {
        // 原生解码器仅接受 NyxCard JSON/ZIP；PNG 直接交由已注册导入插件，避免复制整图进 isolate 后立即抛 unsupported。
        throw const CharacterImportException(CharacterImportIssue.unsupported);
      }
      draft = debugFile != null
          ? await compute(decodeDebugCharacterImport, file.bytes)
          : await compute(decodeNyxCharacterImport, file.bytes);
    } on CharacterImportException catch (error) {
      if (error.issue != CharacterImportIssue.unsupported) rethrow;
      Object? importerFailure;
      final registry = NyxImporterRegistry.instance;
      await registry.applicationReady?.call();
      if (kDebugMode) {
        debugPrint(
        'NyxImportTrace input=${file.bytes.length} importers=${registry.importers.map((item) => item.id).join(',')}',
      );
      }
      final resolved = await registry.resolveWithLease(
        file.name,
        file.bytes,
        accepts: (result) => result.character != null,
        onError: (failure) {
          if (kDebugMode) {
            debugPrint(
            'NyxImportTrace importer error=${failure.runtimeType} code=${failure is PlatformException ? failure.code : '-'}',
          );
          }
          importerFailure ??= failure;
        },
      );
      if (kDebugMode) debugPrint('NyxImportTrace resolved=${resolved != null}');
      if (resolved == null) {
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
      final prepared = await prepareCharacterImportPortrait(
        resolved.result.character!,
      );
      if (!resolved.isCurrent()) rethrow;
      return prepared
          .withImportedResources(resolved.result.resources)
          .withImportLease(resolved.isCurrent);
    }
    return prepareCharacterImportPortrait(draft);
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
