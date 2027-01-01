// 按 sessionId 旁路保存会话视觉演员表、画廊与参考图文件，不修改聊天会话版本号。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/session_visual_cast.dart';
import '../../domain/repositories/image_generation_repository.dart';

final class LocalSessionVisualRepository
    implements SessionVisualRepository, SessionVisualImageCleanup {
  const LocalSessionVisualRepository({
    this.documentsDirectory = getApplicationDocumentsDirectory,
  });

  final Future<Directory> Function() documentsDirectory;

  static const _stateDir = 'image-studio/sessions';
  static const _mediaDir = 'image-studio/media';

  static String _safeKey(String sessionId) =>
      sessionId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  Future<File> _sessionFile(String sessionId) async {
    final root = await documentsDirectory();
    return File('${root.path}/$_stateDir/${_safeKey(sessionId)}.json');
  }

  @override
  Future<SessionVisualState> load(String sessionId) async {
    try {
      final file = await _sessionFile(sessionId);
      if (!await file.exists()) return SessionVisualState(sessionId: sessionId);
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return SessionVisualState(sessionId: sessionId);
      return SessionVisualState.fromJson(
        sessionId,
        decoded.cast<String, Object?>(),
      );
    } catch (_) {
      return SessionVisualState(sessionId: sessionId);
    }
  }

  @override
  Future<void> save(SessionVisualState state) async {
    final file = await _sessionFile(state.sessionId);
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(state.toJson()), flush: true);
    await tmp.rename(file.path);
  }

  @override
  Future<String> saveImageBytes(Uint8List bytes) async {
    final root = await documentsDirectory();
    final ext = _detectExtension(bytes);
    final hash = sha256.convert(bytes).toString();
    final relative = '$_mediaDir/$hash.$ext';
    final target = File('${root.path}/$relative');
    if (!await target.exists()) {
      await target.parent.create(recursive: true);
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
    }
    return relative;
  }

  @override
  Future<Uint8List?> readImageBytes(String relativePath) async {
    if (relativePath.isEmpty || relativePath.contains('..')) return null;
    final root = await documentsDirectory();
    final file = File('${root.path}/$relativePath');
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<void> deleteSession(String sessionId) async {
    final file = await _sessionFile(sessionId);
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  @override
  Future<bool> deleteImageIfUnreferenced(
    String relativePath, {
    required bool Function() inUse,
  }) async {
    if (!RegExp(r'^image-studio/media/[a-f0-9]{64}\.(?:png|webp|jpg)$')
            .hasMatch(relativePath) ||
        inUse()) {
      return false;
    }

    final root = await documentsDirectory();
    final statesDirectory = Directory('${root.path}/$_stateDir');
    if (await statesDirectory.exists()) {
      await for (final entity in statesDirectory.list(followLinks: false)) {
        if (entity is! File ||
            !(entity.path.endsWith('.json') ||
                entity.path.endsWith('.json.tmp'))) {
          continue;
        }
        try {
          final decoded = jsonDecode(await entity.readAsString());
          if (decoded is! Map) return false;
          final state = decoded.cast<String, Object?>();
          final members = state['members'];
          if (members is! List) return false;
          for (final member in members) {
            if (member is! Map) return false;
            final paths = member['referenceImagePaths'];
            if (paths is! List) return false;
            if (paths.contains(relativePath)) return false;
          }
          for (final key in const ['gallery', 'candidates']) {
            final records = state[key];
            if (records is! List) {
              if (key == 'candidates' && records == null) continue;
              return false;
            }
            for (final record in records) {
              if (record is! Map) return false;
              if (key == 'candidates' &&
                  record['status'] == ImageCandidateStatus.discarded.id) {
                continue;
              }
              if (record['imagePath'] == relativePath) return false;
              if (record['imagePath'] is! String) return false;
            }
          }
          if (state['stageBackgroundPath'] == relativePath ||
              state['stageSpritePath'] == relativePath) {
            return false;
          }
        } catch (_) {
          return false;
        }
      }
    }

    final imageFile = File('${root.path}/$relativePath');
    if (!await imageFile.exists() || inUse()) return false;
    await imageFile.delete();
    return true;
  }

  static String _detectExtension(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    return 'jpg';
  }
}
