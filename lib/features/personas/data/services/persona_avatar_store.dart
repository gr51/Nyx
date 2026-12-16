// 在应用文档目录的人设头像子目录保存不可变 PNG，以内容摘要命名并在读取时复核。
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/persona_limits.dart';

final class PersonaAvatarStore {
  const PersonaAvatarStore({
    this.documentsDirectory = getApplicationDocumentsDirectory,
  });

  static const directoryName = 'persona-avatars-v1';
  final Future<Directory> Function() documentsDirectory;

  static String idFor(List<int> png) => 'persona-avatar-${sha256.convert(png)}.png';

  Future<Directory> _root({required bool create}) async {
    final documents = await documentsDirectory();
    final base = documents.path.replaceFirst(
      RegExp(Platform.isWindows ? r'[/\]+$' : r'/+$'),
      '',
    );
    if (await FileSystemEntity.type(base, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Unavailable app storage');
    }
    final root = Directory.fromUri(documents.uri.resolve(directoryName));
    var type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound && create) {
      await root.create();
      type = await FileSystemEntity.type(root.path, followLinks: false);
    }
    if (type != FileSystemEntityType.directory) {
      throw const FileSystemException('Missing persona avatar storage');
    }
    return root;
  }

  AtomicDocumentFile _document(String id, {bool create = false}) =>
      AtomicDocumentFile(
        fileName: id,
        maxBytes: BoundedRasterImage.maxBytes,
        documentsDirectory: () => _root(create: create),
      );

  /// Normalizes [source] to a static PNG and stores it once per content.
  Future<String> importImage(Uint8List source) async {
    final bytes = await BoundedRasterImage.normalize(source);
    final id = idFor(bytes);
    final document = _document(id, create: true);
    await document.exclusive(() async {
      final existing = await document.read();
      if (existing == null) {
        await document.replace(expected: null, next: bytes);
      } else if (idFor(existing) != id) {
        await document.replace(expected: existing, next: bytes);
      }
    });
    return id;
  }

  Future<Uint8List> read(String id) async {
    if (!PersonaLimits.validAvatarId(id)) {
      throw const FormatException('Invalid persona avatar reference');
    }
    final bytes = await _document(id).read();
    if (bytes == null || idFor(bytes) != id) {
      throw const FileSystemException('Missing or damaged persona avatar');
    }
    await BoundedRasterImage.validatePng(bytes);
    return bytes;
  }
}
