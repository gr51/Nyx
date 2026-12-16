// 构造群聊选人小请求的提示词并解析模型返回的角色 id 或名字，歧义时放弃选择。
import 'chat_group.dart';

abstract final class ChatGroupSpeakerPick {
  /// 选人只接受很短的回答；超出视为无效，不再尝试从长文里猜。
  static const maxOutputLength = 2048;

  /// 选人请求的固定指令。输出只允许一个角色 id 或名字。
  static String instruction(Iterable<ChatGroupMember> candidates) {
    final roster = [
      for (final member in candidates)
        '- id: ${member.id} | name: ${member.name}',
    ].join('\n');
    return [
      'You are choosing which character speaks next in a group chat.',
      'Available characters (only these may speak):',
      roster,
      'Read the recent conversation and reply with only the id or the name of '
          'the character who should speak next. No explanation, no punctuation.',
    ].join('\n');
  }

  /// 把最近几条消息拼成选人请求的上下文；每行带发言者名字。
  static String transcript(Iterable<String> lines) => lines.isEmpty
      ? 'The conversation has not started yet.'
      : 'Recent conversation:\n${lines.join('\n')}\n\nWho speaks next?';

  /// 解析模型输出；无法唯一确定时返回 null，由调用方回退到轮转。
  static ChatGroupMember? parse(
    String output,
    Iterable<ChatGroupMember> candidates,
  ) {
    final text = output.trim();
    if (text.isEmpty || text.length > maxOutputLength) return null;
    final list = List<ChatGroupMember>.of(candidates);
    if (list.isEmpty) return null;
    String normalize(String value) => value.trim().toLowerCase();

    final direct = _exact(text, list, normalize);
    if (direct != null) return direct;
    final stripped = _stripNoise(text);
    if (stripped.isNotEmpty) {
      final cleaned = _exact(stripped, list, normalize);
      if (cleaned != null) return cleaned;
    }

    final lower = normalize(text);
    final byId = [
      for (final member in list)
        if (_containsToken(lower, normalize(member.id))) member,
    ];
    if (byId.length == 1) return byId.single;

    final byName = [
      for (final member in list)
        if (_containsName(lower, normalize(member.name))) member,
    ];
    if (byName.length == 1) return byName.single;
    return null;
  }

  static ChatGroupMember? _exact(
    String text,
    List<ChatGroupMember> candidates,
    String Function(String) normalize,
  ) {
    final value = normalize(text);
    final byId = candidates
        .where((member) => value == normalize(member.id))
        .toList();
    if (byId.length == 1) return byId.single;
    final byName = candidates
        .where((member) => value == normalize(member.name))
        .toList();
    return byName.length == 1 ? byName.single : null;
  }

  /// 去掉引号、括号、代码围栏与句末标点，保留正文供精确匹配。
  static String _stripNoise(String text) {
    var value = text;
    var changed = true;
    while (changed && value.isNotEmpty) {
      changed = false;
      for (final marker in const [
        '```json',
        '```',
        '"',
        "'",
        '`',
        '“',
        '”',
        '‘',
        '’',
        '(',
        ')',
        '[',
        ']',
        '{',
        '}',
        '<',
        '>',
        '：',
        ':',
        '。',
        '.',
        '，',
        ',',
        '、',
      ]) {
        if (value.startsWith(marker)) {
          value = value.substring(marker.length);
          changed = true;
        }
        if (value.endsWith(marker)) {
          value = value.substring(0, value.length - marker.length);
          changed = true;
        }
      }
      value = value.trim();
    }
    return value;
  }

  static bool _containsToken(String haystack, String token) {
    if (token.isEmpty || token.length < 2) return false;
    final pattern = RegExp(
      '(^|[^a-z0-9_-])${RegExp.escape(token)}([^a-z0-9_-]|\$)',
    );
    return pattern.hasMatch(haystack);
  }

  static bool _containsName(String haystack, String name) {
    if (name.isEmpty) return false;
    // 单字符名字只在整段输出完全等于名字时才算命中，避免误匹配。
    if (name.length < 2) return false;
    return haystack.contains(name);
  }
}
