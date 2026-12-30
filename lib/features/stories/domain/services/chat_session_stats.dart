// 从会话消息流现算只读统计：天数、用户与角色消息数、总字数、首条与最近消息时间，不写回存储。
import '../models/chat_message.dart';
import '../models/chat_message_record.dart';
import '../models/chat_message_stream.dart';

final class ChatSessionStats {
  const ChatSessionStats({
    required this.days,
    required this.userMessages,
    required this.characterMessages,
    required this.characters,
    required this.firstMessageAt,
    required this.lastMessageAt,
  });

  /// 统计范围：未删除的用户与角色消息（含开场白、已隐藏消息），按当前选中的候选计字。
  factory ChatSessionStats.of(
    ChatMessageStream stream, {
    required DateTime createdAt,
    required DateTime now,
  }) {
    var user = 0, character = 0, characters = 0;
    DateTime? first, last;
    for (final record in stream.messages) {
      if (_deleted(record) || record.role == ChatMessageRole.system) continue;
      if (record.role == ChatMessageRole.user) {
        user++;
      } else {
        character++;
      }
      characters += countCharacters(record.mes);
      final at = record.createdAt;
      if (first == null || at.isBefore(first)) first = at;
      if (last == null || at.isAfter(last)) last = at;
    }
    final elapsed = now.difference(createdAt);
    return ChatSessionStats(
      days: elapsed.isNegative ? 0 : elapsed.inDays,
      userMessages: user,
      characterMessages: character,
      characters: characters,
      firstMessageAt: first,
      lastMessageAt: last,
    );
  }

  /// 会话创建至今的整天数。
  final int days;
  final int userMessages;
  final int characterMessages;

  /// 不计空白的字符数，按 Unicode 码点计算。
  final int characters;
  final DateTime? firstMessageAt;
  final DateTime? lastMessageAt;

  int get messages => userMessages + characterMessages;

  static final _space = RegExp(r'\s');

  static int countCharacters(String text) =>
      text.runes.where((rune) => !_space.hasMatch(String.fromCharCode(rune))).length;

  /// 删除的消息以隐藏且正文清空的形式留在流中。
  static bool _deleted(ChatMessageRecord record) =>
      record.hidden && record.swipes.every((text) => text.isEmpty);
}
