// 把插件读到的当前会话消息编码成 SillyTavern 可导入的 JSONL 聊天记录。
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/stories/data/models/st_chat_document.dart';
import 'package:nyx/features/stories/data/services/st_chat_jsonl_codec.dart';

typedef TavernMessageReader = Future<List<NyxPluginMessage>> Function();

/// 导出时读取的署名；返回空白值时沿用构造参数。
typedef TavernNameReader =
    Future<({String userName, String characterName})> Function();

/// 只导出消息正文、角色和候选回复；变量、资源与插件状态不进入文件。
final class TavernChatExporter implements NyxExporter {
  const TavernChatExporter(
    this._readMessages, {
    this.userName = 'User',
    this.characterName = 'Assistant',
    this.readNames,
  });

  /// 宿主单次读取的消息上限。
  static const maxMessages = 1024;

  final TavernMessageReader _readMessages;
  final String userName;
  final String characterName;
  final TavernNameReader? readNames;

  @override
  String get id => 'st-chat-jsonl';

  @override
  String get label => '导出为酒馆聊天记录';

  @override
  String get fileName => 'chat.jsonl';

  @override
  String get mimeType => 'application/json';

  @override
  Future<List<int>> export() async {
    final messages = await _readMessages();
    final names = await readNames?.call();
    String pick(String? value, String fallback) =>
        value == null || value.trim().isEmpty ? fallback : value.trim();
    return encodeTavernChat(
      messages,
      userName: pick(names?.userName, userName),
      characterName: pick(names?.characterName, characterName),
    );
  }
}

/// 第一行是 ST 头部，其后每条消息一行；系统消息以隐藏系统楼层写出。
List<int> encodeTavernChat(
  List<NyxPluginMessage> messages, {
  required String userName,
  required String characterName,
}) {
  final header = StChatHeader.fromJson({
    'user_name': userName,
    'character_name': characterName,
    'chat_metadata': <String, Object?>{},
  });
  final rows = [
    for (final message in messages)
      StChatMessage.fromJson(_row(message, userName, characterName)),
  ];
  return StChatJsonlCodec.encode(StChatDocument(header: header, messages: rows));
}

Map<String, Object?> _row(
  NyxPluginMessage message,
  String userName,
  String characterName,
) {
  final isUser = message.role == 'user';
  final isSystem = message.role == 'system';
  final swipes = message.swipes;
  final row = <String, Object?>{
    'name': isUser ? userName : (isSystem ? 'System' : characterName),
    'is_user': isUser,
    'is_system': isSystem,
    'mes': message.text,
  };
  if (message.hidden && !isSystem) row['is_hidden'] = true;
  // ST 要求 swipe_id 指向 swipes 中的一项；只有一条时省略候选数组。
  if (!isUser && swipes.length > 1 &&
      message.swipeIndex >= 0 && message.swipeIndex < swipes.length) {
    row['swipes'] = List<String>.of(swipes);
    row['swipe_id'] = message.swipeIndex;
  }
  return row;
}
