// 验证开头思考块的任意分片、原文透传、结束残留与输入边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/services/chat_reasoning_splitter.dart';

void main() {
  test('opening, closing, casing and whitespace survive every split', () {
    const source = ' \t\n<ThInK>思考 İ <x> 和 </thiX>内容</tHiNk>\r\n \t正文';
    for (var i = 0; i <= source.length; i++) {
      final events = _split([source.substring(0, i), source.substring(i)]);
      expect(_reasoning(events), '思考 İ <x> 和 </thiX>内容');
      expect(_text(events), '正文');
      final firstText = events.indexWhere((event) => event is ChatTextDelta);
      expect(events.skip(firstText).every((event) => event is ChatTextDelta), isTrue);
    }
    final events = _split(source.split(''));
    expect(_reasoning(events), '思考 İ <x> 和 </thiX>内容');
    expect(_text(events), '正文');
  });

  test('non-prefix replies pass through unchanged including later tags', () {
    for (final source in [
      'plain <think>keep this</think>',
      ' \n<thinX>keep this',
      '<thinker>keep this',
      '< think>keep this',
      ' \n<th',
      ' \t\r\n',
      '</think>keep this',
    ]) {
      for (var i = 0; i <= source.length; i++) {
        final events = _split([source.substring(0, i), source.substring(i)]);
        expect(_text(events), source);
        expect(_reasoning(events), isEmpty);
      }
    }
  });

  test('prefix mismatch releases immediately and never starts matching again', () {
    final splitter = ChatReasoningSplitter();
    expect(splitter.add('  <thi'), isEmpty);
    expect(_text(splitter.add('X')), '  <thiX');
    expect(_text(splitter.add('<think>literal</think>')), '<think>literal</think>');
    expect(splitter.close(), isEmpty);
  });

  test('reasoning streams without waiting for the closing tag', () {
    final splitter = ChatReasoningSplitter();
    expect(splitter.add('<think>'), isEmpty);
    expect(_reasoning(splitter.add('first')), 'first');
    expect(_reasoning(splitter.add('second</thi')), 'second');
    expect(splitter.add('nk>\n'), isEmpty);
    expect(splitter.add(' \t'), isEmpty);
    expect(_text(splitter.add('answer \n')), 'answer \n');
    expect(splitter.hasContent, isTrue);
  });

  test('only the first block is separated', () {
    final events = _split(['<think>first</think>\n<think>second</think> text']);
    expect(_reasoning(events), 'first');
    expect(_text(events), '<think>second</think> text');
  });

  test('unclosed reasoning and partial closing tags never become body', () {
    for (final suffix in ['', '<', '</', '</thi', '</think', '</thinX']) {
      final splitter = ChatReasoningSplitter();
      final events = [
        ...splitter.add('<think>private$suffix'),
        ...splitter.close(),
      ];
      expect(_reasoning(events), 'private$suffix');
      expect(_text(events), isEmpty);
      expect(splitter.hasContent, isFalse);
      expect(splitter.close(), isEmpty);
      expect(splitter.add('late'), isEmpty);
    }
  });

  test('close releases undecided opening as text before becoming inert', () {
    final splitter = ChatReasoningSplitter();
    expect(splitter.add(' \n<thi'), isEmpty);
    expect(splitter.hasContent, isFalse);
    expect(_text(splitter.close()), ' \n<thi');
    expect(splitter.hasContent, isTrue);
    expect(splitter.close(), isEmpty);
    expect(splitter.add('nk>late'), isEmpty);
  });

  test('empty block and separator alone do not count as body', () {
    final splitter = ChatReasoningSplitter();
    expect(splitter.add('<think></think>\n\t '), isEmpty);
    expect(splitter.close(), isEmpty);
    expect(splitter.hasContent, isFalse);
  });

  test('input and leading whitespace are bounded with a typed failure', () {
    final splitter = ChatReasoningSplitter(maxInputCodeUnits: 8);
    expect(splitter.add('    '), isEmpty);
    expect(splitter.add('    '), isEmpty);
    expect(
      () => splitter.add(' '),
      throwsA(isA<ChatFailure>().having(
        (failure) => failure.kind, 'kind', ChatFailureKind.responseTooLarge,
      )),
    );
    expect(_text(splitter.close()), '        ');
  });
}

List<ChatGenerationEvent> _split(Iterable<String> chunks) {
  final splitter = ChatReasoningSplitter();
  return [for (final chunk in chunks) ...splitter.add(chunk), ...splitter.close()];
}

String _text(Iterable<ChatGenerationEvent> events) =>
    events.whereType<ChatTextDelta>().map((event) => event.text).join();

String _reasoning(Iterable<ChatGenerationEvent> events) =>
    events.whereType<ChatReasoningDelta>().map((event) => event.text).join();
