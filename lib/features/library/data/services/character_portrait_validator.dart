// 校验角色头像能否实际解码，供各类角色卡导入入口共用。
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../domain/models/character_import_draft.dart';

Future<void> validateCharacterPortrait(Uint8List bytes) async {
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
