// 将图像生成配置持久化到本地文件，API Key 单独保存在安全存储中。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/image_generation_config.dart';
import '../../domain/repositories/image_generation_repository.dart';

final class LocalImageGenerationConfigRepository
    implements ImageGenerationConfigRepository {
  LocalImageGenerationConfigRepository({
    this.documentsDirectory = getApplicationDocumentsDirectory,
    FlutterSecureStorage? secureStorage,
  }) : _secure = secureStorage ?? const FlutterSecureStorage();

  final Future<Directory> Function() documentsDirectory;
  final FlutterSecureStorage _secure;

  static const _fileName = 'image-generation-config-v1.json';
  static const _secretPrefix = 'nyx.image_gen.api_key.';

  Future<File> _file() async {
    final root = await documentsDirectory();
    return File('${root.path}/app-state-v1/$_fileName');
  }

  @override
  Future<ImageGenerationConfiguration> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return const ImageGenerationConfiguration();
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return const ImageGenerationConfiguration();
      final rawProfiles = decoded['profiles'];
      final profiles = <ImageGenerationProfile>[];
      if (rawProfiles is List) {
        for (final item in rawProfiles) {
          if (item is! Map) continue;
          final map = item.cast<String, Object?>();
          final id = (map['id'] as String?)?.trim() ?? '';
          String? secret;
          if (id.isNotEmpty) {
            try {
              secret = await _secure.read(key: '$_secretPrefix$id');
            } catch (_) {
              secret = null;
            }
          }
          profiles.add(
            ImageGenerationProfile.fromJson(map, secretApiKey: secret),
          );
        }
      }
      return ImageGenerationConfiguration(
        profiles: List.unmodifiable(profiles),
        activeProfileId: decoded['activeProfileId'] as String?,
      );
    } catch (_) {
      return const ImageGenerationConfiguration();
    }
  }

  @override
  Future<void> save(ImageGenerationConfiguration configuration) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    for (final profile in configuration.profiles) {
      try {
        if (profile.apiKey.trim().isEmpty) {
          await _secure.delete(key: '$_secretPrefix${profile.id}');
        } else {
          await _secure.write(
            key: '$_secretPrefix${profile.id}',
            value: profile.apiKey,
          );
        }
      } catch (_) {
        // 某些测试或受限环境安全存储不可用时静默跳过，避免阻断保存。
      }
    }
    final payload = <String, Object?>{
      'version': 1,
      'activeProfileId': configuration.activeProfileId,
      'profiles': [
        for (final p in configuration.profiles) p.toJson(includeSecret: false),
      ],
    };
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(payload), flush: true);
    await tmp.rename(file.path);
  }
}
