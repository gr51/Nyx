// 验证短语交换保持正文空白、重新分配身份并跳过自动执行和命令内容。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/quick_phrase_codec.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
void main(){
  test('本机短语无损交换而不保留身份',(){const value=QuickPhrase(id:'old',name:'名字',actionName:' 动作 ',text:' 正文\n');final preview=QuickPhraseCodec.decode(QuickPhraseCodec.encode([value]));expect(preview.phrases.single.id,isNot('old'));expect(preview.phrases.single.revision,0);expect(preview.phrases.single.actionName,' 动作 ');expect(preview.phrases.single.text,' 正文\n');});
  test('酒馆快捷回复仅纯文本进入可选列表',(){final preview=QuickPhraseCodec.decode(utf8.encode(jsonEncode({'version':2,'name':'集合','qrList':[{'label':'纯文本','message':'你好'},{'label':'命令','message':'/send hi'},{'label':'宏','message':'{{char}}'},{'label':'自动','message':'你好','executeOnStartup':true}]})));expect(preview.phrases,hasLength(1));expect(preview.skipped,hasLength(3));});
  test('重复键与本机危险文本拒绝',(){expect(()=>QuickPhraseCodec.decode(utf8.encode('{"version":1,"version":2}')),throwsA(isA<QuickPhraseExchangeException>()));expect(()=>QuickPhraseCodec.encode([const QuickPhrase(id:'x',name:'短语',actionName:'动作',text:'{{char}}')]),throwsA(isA<QuickPhraseExchangeException>()));});
}
