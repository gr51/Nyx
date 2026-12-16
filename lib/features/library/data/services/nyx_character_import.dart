// 解码 Nyx 自有角色文档和角色包，供导入入口和插件结果校验共用。
import 'dart:typed_data';

import '../../domain/models/character_import_draft.dart';
import 'character_card_decoder.dart';
import 'charx_character_decoder.dart';

CharacterImportDraft decodeNyxCharacterImport(
  Uint8List bytes, {
  bool nativeOnly = true,
}) => isCharacterArchive(bytes)
    ? decodeCharacterArchive(bytes, nativeOnly: nativeOnly)
    : decodeCharacterFile(bytes, nativeOnly: nativeOnly);

/// 调试导入：允许直接按内建解码器解析酒馆 JSON/PNG 卡。
CharacterImportDraft decodeDebugCharacterImport(Uint8List bytes) =>
    decodeNyxCharacterImport(bytes, nativeOnly: false);
