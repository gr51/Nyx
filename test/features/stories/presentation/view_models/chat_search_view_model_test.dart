// 验证字面搜索的字符边界、取消机制和结果及扫描预算，不依赖存储模型。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_search_view_model.dart';

void main() {
  late ChatSearchViewModel model;
  setUp(() => model = ChatSearchViewModel());
  tearDown(() => model.dispose());

  Future<void> finish(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 200));
    for (var attempt = 0; model.searching && attempt < 300; attempt++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(model.searching, isFalse);
  }

  testWidgets('literal symbols, CJK and case insensitive offsets', (
    tester,
  ) async {
    model.replaceMessages(['[.*] 中文 Cat cAT', '[.*]']);
    model.setQuery('[.*]');
    await finish(tester);
    expect(model.matches, [
      (message: 0, start: 0, end: 4),
      (message: 1, start: 0, end: 4),
    ]);
    model.setQuery('cat');
    await finish(tester);
    expect(model.matches, [
      (message: 0, start: 8, end: 11),
      (message: 0, start: 12, end: 15),
    ]);
    model.setQuery('中文');
    await finish(tester);
    expect(model.current, (message: 0, start: 5, end: 7));
  });

  testWidgets(
    'finds matches across chunk and surrogate boundaries exactly once',
    (tester) async {
      final prefix = 'x' * 32767;
      model.replaceMessages(['$prefix😀目标😀目标']);
      model.setQuery('😀目标');
      await finish(tester);
      expect(model.matches, [
        (message: 0, start: 32767, end: 32771),
        (message: 0, start: 32771, end: 32775),
      ]);
    },
  );

  testWidgets(
    'query and data changes cancel old results and reset navigation',
    (tester) async {
      model.replaceMessages(['old ' * 50000, 'new new']);
      model.setQuery('old');
      model.setQuery('new');
      await finish(tester);
      expect(model.matches.length, 2);
      model.step(1);
      expect(model.index, 1);
      model.replaceMessages(['new']);
      await finish(tester);
      expect(model.index, 0);
      expect(model.matches.length, 1);
      model.step(-1);
      model.step(1);
      expect(model.index, 0);
      model.setQuery(' ');
      expect(model.matches, isEmpty);
      expect(model.searching, isFalse);
    },
  );

  testWidgets('caps results and signals truncated scans', (tester) async {
    model.replaceMessages(['a ' * 1001]);
    model.setQuery('a');
    await finish(tester);
    expect(model.matches.length, ChatSearchViewModel.maxMatches);
    expect(model.limited, isTrue);
    model.replaceMessages([
      'x' * (ChatSearchViewModel.maxScannedCodeUnits + 1),
    ]);
    await finish(tester);
    expect(model.matches, isEmpty);
    expect(model.limited, isTrue);
    model.replaceMessages(List.filled(ChatSearchViewModel.maxMessages + 1, ''));
    await finish(tester);
    expect(model.limited, isTrue);
    model.setQuery('😀' * 200);
    expect(model.query.length, ChatSearchViewModel.maxQueryLength);
    model.setQuery('');
  });
}
