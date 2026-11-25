// 验证离线试算复用真实激活路径且不写资源身份或会话计时。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_trial.dart';

void main() {
  test('重复试算可重现并保留原资源与时序设置', () {
    final book = Worldbook(
      id: 'book',
      name: '世界书',
      revision: 7,
      entries: [
        WorldbookEntry(
          id: 'entry',
          keys: const ['塔'],
          content: '{{char}}在钟楼',
          sticky: 2,
          cooldown: 3,
        ),
      ],
    );
    final first = WorldbookTrial.evaluate(book, '塔');
    final second = WorldbookTrial.evaluate(book, '塔');
    expect(first.lore.before, ['角色在钟楼']);
    expect(second.lore.before, first.lore.before);
    expect(first.entries.single.id, 'entry');
    expect(first.usedCharacters, '角色在钟楼'.length + 1);
    expect(book.revision, 7);
    expect(book.entries.single.cooldown, 3);
  });

  test('延迟使用独立示例计数而不模拟真实会话状态', () {
    final book = Worldbook(
      id: 'book',
      name: '世界书',
      entries: [
        WorldbookEntry(id: 'entry', constant: true, delay: 3, content: '延迟'),
      ],
    );
    expect(WorldbookTrial.evaluate(book, '一\n二').entries, isEmpty);
    expect(WorldbookTrial.evaluate(book, '一\n二\n三').entries.single.id, 'entry');
  });

  test('空样本明确失败', () {
    expect(
      () => WorldbookTrial.evaluate(
        Worldbook(id: 'book', name: '世界书', entries: []),
        '  ',
      ),
      throwsA(isA<WorldbookTrialFailure>()),
    );
  });
}
