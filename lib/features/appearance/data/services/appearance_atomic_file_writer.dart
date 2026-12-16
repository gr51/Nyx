// 将外观字节暂存到同目录普通文件，并以一次重命名替换已提交文件。
import 'dart:io';
import 'dart:math';

class AppearanceAtomicFileWriter {
  const AppearanceAtomicFileWriter();

  Future<File> stage(Directory root, List<int> bytes) async {
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('外观文档目录不可用');
    }
    final random = Random.secure();
    final suffix = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final staged = File.fromUri(
      root.uri.resolve('.nyx-appearance-$suffix.tmp'),
    );
    await staged.create(exclusive: true);
    try {
      await staged.writeAsBytes(bytes, flush: true);
    } catch (_) {
      try {
        await staged.delete();
      } catch (_) {}
      rethrow;
    }
    return staged;
  }

  Future<void> publish(File staged, File destination) async {
    if (await FileSystemEntity.type(
              destination.parent.path,
              followLinks: false,
            ) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(staged.path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw const FileSystemException('外观暂存路径不是普通文件');
    }
    // 单次同目录 rename；不允许复制或先删除目标的降级方式。
    await staged.rename(destination.path);
  }
}
