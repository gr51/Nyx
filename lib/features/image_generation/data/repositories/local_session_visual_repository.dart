// 按 sessionId 旁路保存会话视觉演员表、画廊与参考图文件，不修改聊天会话版本号。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/session_visual_cast.dart';
import '../../domain/repositories/image_generation_repository.dart';

final class LocalSessionVisualRepository implements SessionVisualRepository {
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
