// 解析 CHARX 根卡片和明确引用的 PNG 主头像，不安装或执行包内内容。
import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_archive_reader.dart';
import 'character_card_decoder.dart';
import 'png_character_metadata.dart';

bool isCharacterArchive(Uint8List bytes) => bytes.length >= 4 &&
    bytes[0] == 0x50 && bytes[1] == 0x4b && bytes[2] == 3 && bytes[3] == 4;

CharacterImportDraft decodeCharacterArchive(Uint8List bytes) {
  try {
    if (bytes.length > maxCardFileBytes) {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    }
    if (!isCharacterArchive(bytes)) throw const FormatException();
    final archive = CharacterArchiveReader(bytes);
    final document = archive.readFile('card.json');
    if (document == null) throw const FormatException();
    final card = decodeCharacterDocument(document, id: 'import-${sha256.convert(bytes)}');
    final root = jsonDecode(utf8.decode(document)) as Map<String, dynamic>;
    final fields = root['data'] is Map<String, dynamic> ? root['data'] as Map<String, dynamic> : root;
    return CharacterImportDraft(card: card, sourceDocument: document,
      portraitBytes: _portrait(fields['assets'], archive));
  } on CharacterImportException {
    rethrow;
  } catch (_) {
    throw const CharacterImportException(CharacterImportIssue.invalidCard);
  }
}

Uint8List? _portrait(Object? assets, CharacterArchiveReader archive) {
  if (assets is! List) return null;
  final icons = <(String, String)>[];
  for (final asset in assets) {
    if (asset is! Map<String, dynamic> || asset['type'] is! String ||
        (asset['type'] as String).toLowerCase() != 'icon' || asset['uri'] is! String) {
      continue;
    }
    final uri = (asset['uri'] as String).trim();
    String? path;
    for (final prefix in ['embeded://', 'embedded://', '__asset:']) {
      if (uri.toLowerCase().startsWith(prefix)) { path = uri.substring(prefix.length); break; }
    }
    if (path == null) continue;
    checkCharacterArchivePath(path);
    final ext = asset['ext'];
    final name = path.split('/').last;
    final extension = ext is String && ext.trim().isNotEmpty
        ? ext.trim().replaceFirst(RegExp(r'^\.'), '').toLowerCase()
        : name.substring(name.lastIndexOf('.') + 1).toLowerCase();
    if (extension == 'png') icons.add((asset['name'] is String ? asset['name'] as String : '', path));
  }
  if (icons.isEmpty) return null;
  final main = icons.where((icon) => icon.$1.toLowerCase() == 'main');
  final portrait = archive.readFile((main.isEmpty ? icons.first : main.first).$2);
  if (portrait != null) inspectCharacterPng(portrait, readMetadata: false);
  return portrait;
}
