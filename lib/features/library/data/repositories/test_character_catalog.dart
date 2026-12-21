// 只读加载应用私有测试角色目录并校验卡片与本地头像。
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/character_card.dart';
import '../../domain/repositories/read_only_character_catalog.dart';
import '../../domain/models/character_import_limits.dart';
import '../services/character_card_decoder.dart';
import '../services/png_character_metadata.dart';

final class TestCharacterCatalog implements ReadOnlyCharacterCatalog {
  const TestCharacterCatalog({
    this._documentsDirectory = getApplicationDocumentsDirectory,
  });

  static const directoryName = 'nyx-test-characters-v1';
  static const maxCards = 16;
  static const maxTotalBytes = 32 * 1024 * 1024;
  static final _cardName = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}\.json$');

  final Future<Directory> Function() _documentsDirectory;

  @override
  Future<List<CharacterCard>> load() async {
    final documents = await _documentsDirectory();
    if (await FileSystemEntity.type(documents.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid documents directory');
    }
    final root = Directory.fromUri(documents.uri.resolve('$directoryName/'));
    final rootType = await FileSystemEntity.type(root.path, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) return const [];
    if (rootType != FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid test character directory');
    }

    final entries = <String, File>{};
    await for (final entity in root.list(followLinks: false)) {
      final name = entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      if (entity is Link || entity is Directory) {
        throw const FileSystemException('Invalid test character entry');
      }
      if (entity is! File || !_cardName.hasMatch(name)) {
        throw const FileSystemException('Invalid test character filename');
      }
      if (entries.containsKey(name)) {
        throw const FileSystemException('Duplicate test character filename');
      }
      entries[name] = entity;
      if (entries.length > maxCards) {
        throw const FileSystemException('Too many test characters');
      }
    }

    final cards = <CharacterCard>[];
    var totalBytes = 0;
    for (final entry in entries.entries) {
      final bytes = await _readBounded(entry.value, maxCardDocumentBytes, root);
      totalBytes += bytes.length;
      if (totalBytes > maxTotalBytes) {
        throw const FileSystemException('Test character catalog is too large');
      }
      final digest = sha256.convert(bytes).toString();
      var card = decodeCharacterDocument(
        bytes,
        id: 'test-$digest',
      ).withSource(TestCharacterSource.test);
      final portraitName =
          '${entry.key.substring(0, entry.key.length - 5)}.png';
      final portraitPath = await _portraitPath(root, portraitName);
      if (portraitPath != null) {
        final portraitBytes = await _readBounded(
          File(portraitPath),
          maxCardFileBytes,
          root,
        );
        totalBytes += portraitBytes.length;
        if (totalBytes > maxTotalBytes) {
          throw const FileSystemException(
            'Test character catalog is too large',
          );
        }
        inspectCharacterPng(portraitBytes, readMetadata: false);
        card = card.withPortraitPath(portraitPath);
      }
      cards.add(card);
    }
    cards.sort((a, b) => a.id.compareTo(b.id));
    return List.unmodifiable(cards);
  }

  Future<String?> _portraitPath(Directory root, String name) async {
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}\.png$').hasMatch(name)) {
      throw const FileSystemException('Invalid test portrait filename');
    }
    final file = File.fromUri(root.uri.resolve(name));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw const FileSystemException('Invalid test portrait file');
    }
    return file.path;
  }

  Future<Uint8List> _readBounded(
    File file,
    int maxBytes,
    Directory root,
  ) async {
    await _checkRoot(root);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('Invalid test character file');
    }
    if (await file.length() > maxBytes) {
      throw const FileSystemException('Test character file is too large');
    }
    final output = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, maxBytes + 1)) {
      if (chunk.length > maxBytes - output.length) {
        throw const FileSystemException('Test character file is too large');
      }
      output.add(chunk);
    }
    await _checkRoot(root);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException(
        'Test character file changed while reading',
      );
    }
    return output.takeBytes();
  }

  Future<void> _checkRoot(Directory root) async {
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Test character directory changed');
    }
  }
}
