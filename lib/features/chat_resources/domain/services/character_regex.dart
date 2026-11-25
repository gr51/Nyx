// 为角色卡正则分配稳定来源索引身份；导入身份不代表会话使用同意。
import 'dart:convert';
import 'package:crypto/crypto.dart';

const maxCharacterRegexSourceEntries = 256;
String? characterRegexRuleId(String characterId, int index) {
  if (characterId.isEmpty || index < 0 || index >= maxCharacterRegexSourceEntries) return null;
  final digest = sha256.convert(utf8.encode(characterId)).toString().substring(0, 24);
  return 'card-regex-$digest-$index';
}
int? characterRegexRuleIndex(String characterId, String id) {
  final index = int.tryParse(id.substring(id.lastIndexOf('-') + 1));
  return index != null && characterRegexRuleId(characterId, index) == id ? index : null;
}
bool isCharacterRegexRuleId(String id) {
  final matched = RegExp(r'^card-regex-[0-9a-f]{24}-([0-9]|[1-9][0-9]{1,2})$').firstMatch(id);
  return matched != null && matched.group(0) == id && int.parse(matched.group(1)!) < maxCharacterRegexSourceEntries;
}
