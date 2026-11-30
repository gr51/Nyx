// 有界编码规范消息流可见原文，跳过隐藏删除并以动态围栏防止正文解释成 Markdown。
import 'dart:convert';
import 'dart:typed_data';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/models/readable_transcript_format.dart';

abstract final class ReadableTranscriptEncoder {
  static const maxBytes = 8 * 1024 * 1024;
  static Uint8List encode(ChatSessionSnapshot snapshot, ReadableTranscriptFormat format) {
    if (snapshot.turns.any((turn) => turn.status == ChatTurnStatus.generating)) {
      throw const ChatTransferFailure(ChatTransferIssue.busy);
    }
    final output = _BoundedBytes();
    final text = utf8.encoder.startChunkedConversion(output);
    final markdown = format == ReadableTranscriptFormat.markdown;
    text.add(markdown ? '# 对话记录\n\n' : '对话记录\n\n');
    section(text, markdown, '角色', snapshot.character.name);
    final stream = snapshot.messageStream;
    final links = <String, ChatTurnLink>{};
    final turnNumbers = <String, int>{};
    for (final (index, link) in stream.turnLinks.indexed) {
      if (link.userMessageId case final String id) links[id] = link;
      links[link.assistantMessageId] = link;
      turnNumbers[link.state.id] = index + 1;
    }
    // 开场也按消息流位置输出，保留脚本插入在开场之前的消息顺序。
    for (final message in stream.messages) {
      if (message.hidden || message.mes.trim().isEmpty) continue;
      if (message.id == stream.openingMessageId) {
        section(text, markdown, '角色 · 开场', message.mes);
        continue;
      }
      final turn = links[message.id];
      final label = switch (message.role) {
        ChatMessageRole.user => '用户',
        ChatMessageRole.assistant => '角色',
        ChatMessageRole.system => _systemLabel(message.extra, message.swipeInfo[message.swipeId]),
      };
      // 用回合关联编号，避免仅有角色回复的回合造成后续编号偏移。
      final suffix = turn == null ? '' :
          ' · 第 ${turnNumbers[turn.state.id]} 轮'
          '${message.id == turn.assistantMessageId ? _statusSuffix(turn.state) : ''}';
      section(text, markdown, '$label$suffix', message.mes);
    }
    text.close();
    return output.bytes.takeBytes();
  }

  static String _systemLabel(Map<String, Object?> extra, Map<String, Object?> info) {
    final type = info['type'] ?? extra['type'];
    return switch (type) {
      'narrator' => '旁白',
      'comment' => '注释',
      _ => '系统',
    };
  }

  static String _statusSuffix(ChatTurn turn) => switch (turn.status) {
    ChatTurnStatus.complete => '',
    ChatTurnStatus.failed => ' · 失败，回复不完整',
    ChatTurnStatus.stopped => ' · 已停止，回复不完整',
    ChatTurnStatus.truncated => ' · 已截断，回复不完整',
    ChatTurnStatus.generating => '',
  };

  static void section(StringConversionSink output, bool markdown, String label, String body) {
    output.add(markdown ? '## $label\n\n' : '[$label]\n');
    final fence = markdown ? _fence(body) : '';
    if (markdown) output.add('${fence}text\n');
    for (var offset = 0; offset < body.length; offset += 4096) {
      final end = offset + 4096 < body.length ? offset + 4096 : body.length;
      output.addSlice(body, offset, end, false);
    }
    output.add(markdown ? '\n$fence\n\n' : '\n\n');
  }
  static String _fence(String body) {
    var run = 0;
    var longest = 2;
    for (final unit in body.codeUnits) {
      run = unit == 96 ? run + 1 : 0;
      if (run > longest) longest = run;
    }
    return '`' * (longest + 1);
  }
}
class _BoundedBytes implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> data) {
    if (bytes.length + data.length > ReadableTranscriptEncoder.maxBytes) {
      throw const ChatTransferFailure(ChatTransferIssue.tooLarge);
    }
    bytes.add(data);
  }
  @override
  void close() {}
}
