// 协调角色卡与头像文件选择、后台解析及图片解码校验。
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:nyx/core/platform/local_documents.dart';

import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_card_decoder.dart';
import 'charx_character_decoder.dart';
import 'png_character_metadata.dart';

final class CharacterImportFiles {
  const CharacterImportFiles({this._pick = pickLocalDocument});

  final PickLocalDocument _pick;

  Future<CharacterImportDraft?> pickCard() async {
    final bytes = await _read(['png', 'json', 'charx']);
    if (bytes == null) return null;
    final draft = await compute(_decode, bytes);
    if (draft.portraitBytes case final portrait?) {
      await _validateDecode(portrait);
    }
    return draft;
  }

  Future<Uint8List?> pickPortrait() async {
    final bytes = await _read(['png']);
    if (bytes == null) return null;
    await compute(_inspectPortrait, bytes);
    await _validateDecode(bytes);
    return bytes;
  }

  Future<Uint8List?> _read(List<String> extensions) async {
    try {
      return await _pick(extensions: extensions, maxBytes: maxCardFileBytes);
    } on LocalDocumentTooLarge {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    } on Exception {
      throw const CharacterImportException(CharacterImportIssue.unreadableFile);
    }
  }
}

CharacterImportDraft _decode(Uint8List bytes) => isCharacterArchive(bytes)
    ? decodeCharacterArchive(bytes) : decodeCharacterFile(bytes);

void _inspectPortrait(Uint8List bytes) {
  inspectCharacterPng(bytes, readMetadata: false);
}

Future<void> _validateDecode(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    codec = await descriptor.instantiateCodec(
      targetWidth: descriptor.width > 128 ? 128 : descriptor.width,
    );
    final frame = await codec.getNextFrame();
    frame.image.dispose();
  } on Exception {
    throw const CharacterImportException(CharacterImportIssue.invalidPortrait);
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
