// 解码 Nyx 自有角色文档和角色包，供导入入口和插件结果校验共用。
import 'dart:typed_data';

import '../../domain/models/character_import_draft.dart';
import 'character_card_decoder.dart';
import 'charx_character_decoder.dart';

CharacterImportDraft decodeNyxCharacterImport(Uint8List bytes) =>
    isCharacterArchive(bytes)
    ? decodeCharacterArchive(bytes, nativeOnly: true)
    : decodeCharacterFile(bytes, nativeOnly: true);
