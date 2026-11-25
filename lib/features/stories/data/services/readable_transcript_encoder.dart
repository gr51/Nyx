// 有界编码快照可见原文，跳过隐藏删除并以动态围栏防止正文解释成 Markdown。
import 'dart:convert';
import 'dart:typed_data';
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
    if (snapshot.openingVisibility.includedInHistory && snapshot.opening.trim().isNotEmpty) {
      section(text, markdown, '角色 · 开场', snapshot.opening);
    }
    for (final (index, turn) in snapshot.turns.indexed) {
      if (turn.userVisibility.includedInHistory && turn.userText.trim().isNotEmpty) {
        section(text, markdown, '用户 · 第 ${index + 1} 轮', turn.userText);
      }
      if (!turn.assistantVisibility.includedInHistory || turn.assistantText.trim().isEmpty) continue;
      final status = switch (turn.status) {
        ChatTurnStatus.complete => '', ChatTurnStatus.failed => ' · 失败，回复不完整',
        ChatTurnStatus.stopped => ' · 已停止，回复不完整',
        ChatTurnStatus.truncated => ' · 已截断，回复不完整',
        ChatTurnStatus.generating => '',
      };
      section(text, markdown, '角色 · 第 ${index + 1} 轮$status', turn.assistantText);
    }
    text.close();
    return output.bytes.takeBytes();
  }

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
