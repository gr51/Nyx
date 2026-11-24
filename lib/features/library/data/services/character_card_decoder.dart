// 解码 JSON 或 PNG 角色卡，校验字段并映射为统一的导入草稿。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'png_character_metadata.dart';

CharacterImportDraft decodeCharacterFile(Uint8List bytes) {
  if (bytes.length > maxCardFileBytes) _tooLarge();
  if (isPng(bytes)) {
    final metadata = inspectCharacterPng(bytes);
    if (metadata == null) {
      throw const CharacterImportException(
        CharacterImportIssue.missingCardMetadata,
      );
    }
    final document = _decodeMetadata(metadata);
    return CharacterImportDraft(
      card: decodeCharacterDocument(document, id: _idFor(bytes)),
      sourceDocument: document,
      portraitBytes: bytes,
    );
  }
  if (!_looksLikeJson(bytes)) {
    throw const CharacterImportException(CharacterImportIssue.unsupported);
  }
  final (format, fields) = _cardFields(_jsonObject(bytes));
  return CharacterImportDraft(
    card: _mapCard(fields, format: format, id: _idFor(bytes)),
    sourceDocument: bytes,
    portraitBytes: _embeddedPortrait(fields['avatar']),
  );
}

CharacterCard decodeCharacterDocument(Uint8List bytes, {required String id}) {
  final (format, fields) = _cardFields(_jsonObject(bytes));
  return _mapCard(fields, format: format, id: id);
}

String _idFor(Uint8List bytes) => 'import-${sha256.convert(bytes)}';

bool _looksLikeJson(Uint8List bytes) {
  final bom =
      bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf;
  for (var index = bom ? 3 : 0; index < bytes.length; index++) {
    switch (bytes[index]) {
      case 9 || 10 || 13 || 32:
        continue;
      default:
        return bytes[index] == 0x7b; // {
    }
  }
  return false;
}

Uint8List _decodeMetadata(Uint8List text) {
  if (_looksLikeJson(text)) return text;
  try {
    return base64Decode(utf8.decode(text).trim());
  } on FormatException {
    _invalidCard();
  }
}

Map<String, dynamic> _jsonObject(Uint8List bytes) {
  if (bytes.length > maxCardDocumentBytes) _tooLarge();
  try {
    final root = jsonDecode(utf8.decode(bytes));
    if (root is Map<String, dynamic>) return root;
  } on FormatException {
    _invalidCard();
  }
  _invalidCard();
}

(CharacterCardFormat, Map<String, dynamic>) _cardFields(
  Map<String, dynamic> root,
) {
  final format = switch (root['spec']) {
    'chara_card_v3' => CharacterCardFormat.v3,
    'chara_card_v2' => CharacterCardFormat.v2,
    'chara_card_v1' || null => CharacterCardFormat.v1,
    _ => throw const CharacterImportException(CharacterImportIssue.unsupported),
  };
  final fields = format == CharacterCardFormat.v1 ? root : root['data'];
  if (fields is! Map<String, dynamic>) _invalidCard();
  if (format == CharacterCardFormat.v1 &&
      (fields['description'] is! String || fields['first_mes'] is! String)) {
    _invalidCard();
  }
  return (format, fields);
}

CharacterCard _mapCard(
  Map<String, dynamic> fields, {
  required String id,
  required CharacterCardFormat format,
}) {
  final name = _text(fields, 'name').trim();
  if (name.isEmpty || name.length > 160) _invalidCard();
  final description = _text(fields, 'description');
  final opening = _text(fields, 'first_mes');
  final personality = _text(fields, 'personality');
  final scenario = _text(fields, 'scenario');
  if ([
    description,
    opening,
    personality,
    scenario,
  ].any((text) => text.length > 64 * 1024)) {
    _tooLarge();
  }
  final tags = fields['tags'];
  final book = fields['character_book'];
  final entries = book is Map<String, dynamic> ? book['entries'] : null;
  return CharacterCard(
    id: id,
    name: name,
    description: description,
    openingMessage: opening,
    personality: personality,
    scenario: scenario,
    tags: tags is List
        ? List.unmodifiable(
            tags
                .whereType<String>()
                .map((tag) => tag.trim())
                .where((tag) => tag.isNotEmpty && tag.length <= 120)
                .take(64),
          )
        : const [],
    format: format,
    source: TestCharacterSource.imported,
    hasLorebook: entries is List && entries.isNotEmpty,
  );
}

String _text(Map<String, dynamic> fields, String key) {
  final value = fields[key];
  if (value == null) return '';
  if (value is! String) _invalidCard();
  return value;
}

Uint8List? _embeddedPortrait(Object? avatar) {
  const prefix = 'data:image/png;base64,';
  if (avatar is! String || !avatar.startsWith(prefix)) return null;
  try {
    final bytes = base64Decode(avatar.substring(prefix.length));
    inspectCharacterPng(bytes, readMetadata: false);
    return bytes;
  } on FormatException {
    throw const CharacterImportException(CharacterImportIssue.invalidPortrait);
  }
}

Never _invalidCard() =>
    throw const CharacterImportException(CharacterImportIssue.invalidCard);

Never _tooLarge() =>
    throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
