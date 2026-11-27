// 在应用文档目录内有界读取全局外观，通过同目录重命名发布整份快照。
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../domain/models/appearance_defaults.dart';
import '../../domain/repositories/appearance_repository.dart';
import '../services/appearance_atomic_file_writer.dart';
import '../services/appearance_defaults_mapper.dart';

final class LocalAppearanceRepository implements AppearanceSettingsRepository {
  const LocalAppearanceRepository({
    this.documentsDirectory = getApplicationDocumentsDirectory,
    this.atomicWriter = const AppearanceAtomicFileWriter(),
  });

  final AppearanceAtomicFileWriter atomicWriter;

  final Future<Directory> Function() documentsDirectory;
  static const fileName = 'nyx-appearance.json';

  Future<void> _checkDirectory(Directory root) async {
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('外观文档目录不可用');
    }
  }

  Future<AppearanceSettings?> _read(File target) async {
    final root = target.parent;
    await _checkDirectory(root);
    final type = await FileSystemEntity.type(target.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      // type 在某些访问错误时也会返回 notFound，由可读的目录清单确认缺失。
      await for (final child in root.list(followLinks: false)) {
        final name = child.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if ((Platform.isWindows ? name.toLowerCase() : name) == fileName) {
          throw const FileSystemException('无法读取已有外观文件');
        }
      }
      return null;
    }
    if (type != FileSystemEntityType.file) {
      throw const FileSystemException('外观路径不是普通文件');
    }
    final handle = await target.open();
    try {
      final bytes = await handle.read(AppearanceDefaultsMapper.maxBytes + 1);
      return AppearanceDefaultsMapper.decodeSettings(bytes);
    } finally {
      await handle.close();
    }
  }

  @override
  Future<AppearanceDefaults?> load() async => (await loadSettings())?.defaults;

  @override
  Future<AppearanceSettings?> loadSettings() async {
    final root = await documentsDirectory();
    return _read(File.fromUri(root.uri.resolve(fileName)));
  }

  @override
  Future<void> save(AppearanceDefaults defaults) async =>
      _save(AppearanceDefaultsMapper.encode(defaults));

  @override
  Future<void> saveSettings(AppearanceSettings settings) async =>
      _save(AppearanceDefaultsMapper.encodeSettings(settings));

  Future<void> _save(List<int> bytes) async {
    final root = await documentsDirectory();
    final target = File.fromUri(root.uri.resolve(fileName));
    await _checkDirectory(root);
    final staged = await atomicWriter.stage(root, bytes);
    try {
      // 写入期间若主文件变成损坏或未来版本，仍不得覆盖。
      await _read(target);
      await atomicWriter.publish(staged, target);
    } finally {
      // 只清理本次创建的暂存文件；绝不在替换失败时先删除目标再重试。
      try {
        await _checkDirectory(root);
        if (await FileSystemEntity.type(staged.path, followLinks: false) ==
            FileSystemEntityType.file) {
          await staged.delete();
        }
      } on FileSystemException {
        // 清理失败不改变发布结果，后续加载不会读取暂存文件。
      }
    }
  }
}
