// 首次启动时将随包自带的原生角色卡导入本地角色库并收编其附带资源，且尊重后续删除操作。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nyx/features/chat_resources/data/services/character_resource_adopter.dart';
import 'package:nyx/features/chat_resources/data/services/imported_character_resources.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/repositories/character_repository.dart';
import 'nyx_character_import.dart';

abstract final class NyxDefaultCharacters {
  static const bundledAssetPaths = <String>[
    'assets/characters/builtin/fogport_belltower.nyxcard',
  ];

  /// 每次首次启动完成自带卡落盘后递增，供已打开的角色库页面即时刷新。
  static final ValueNotifier<int> seededRevision = ValueNotifier<int>(0);

  static const _markerDirName = 'app-state-v1';
  static const _markerFileName = 'nyx-builtin-cards-seed-v1.json';

  /// 仅在尚未执行过内置原生卡初始化时导入自带 `.nyxcard`，并记录一次性标记避免复活已删卡片。
  static Future<bool> seedIfNeeded({
    required CharacterRepository characters,
    required ResourceCatalogRepository resources,
    Future<Directory> Function() documentsDirectory =
        getApplicationDocumentsDirectory,
    AssetBundle? bundle,
  }) async {
    final marker = await _markerFile(documentsDirectory);
    if (await marker.exists()) return false;

    final assetBundle = bundle ?? rootBundle;
    var importedAny = false;

    for (final assetPath in bundledAssetPaths) {
      final data = await assetBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final draft = await compute(decodeNyxCharacterImport, bytes);
      final saved = await characters.saveImport(draft);
      if (saved.added) {
        importedAny = true;
      }
      try {
        await adoptImportedCharacterResources(resources, draft);
      } on Object {
        // 附带目录资源收编失败不阻塞自带卡落盘。
      }
      try {
        await CharacterResourceAdopter(resources).adopt(draft);
      } on Object {
        // 附带世界书/正则收编失败不阻塞自带卡落盘。
      }
    }

    await _writeMarker(marker);
    if (importedAny) {
      seededRevision.value++;
    }
    return importedAny;
  }

  static Future<File> _markerFile(
    Future<Directory> Function() documentsDirectory,
  ) async {
    final root = await documentsDirectory();
    return File('${root.path}/$_markerDirName/$_markerFileName');
  }

  static Future<void> _writeMarker(File marker) async {
    await marker.parent.create(recursive: true);
    await marker.writeAsString(
      jsonEncode(<String, Object?>{
        'version': 1,
        'assets': bundledAssetPaths,
      }),
      flush: true,
    );
  }
}
