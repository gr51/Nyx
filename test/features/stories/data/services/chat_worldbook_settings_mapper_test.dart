// 回归会话世界书稀疏覆盖、零预算和词条独立扫描深度。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';
import 'package:nyx/features/stories/data/services/chat_worldbook_settings_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_worldbook_settings.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';

import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('combined schema preserves timing, deleted text and sparse zero budget', () {
    final session = ChatSession.fromSnapshot(storageSnapshot());
    session.worldbookTiming = const WorldbookTimingCheckpoint(
      turnId: 'turn-1',
      before: WorldbookTimingState.empty(),
      after: WorldbookTimingState.empty(),
    );
    session.worldbookSettings = ChatWorldbookSettings(scanDepth: 0, characterBudget: 0);
    session.turns[0] = session.turns[0].withVisibility(
      assistant: ChatMessageVisibility.deleted,
    );
    final encoded = ChatSessionMapper.encodeBytes(session.snapshot());
    final restored = ChatSessionMapper.decode(encoded, fileId: session.id);
    expect(restored.worldbookTiming!.turnId, 'turn-1');
    expect(restored.worldbookSettings.scanDepth, 0);
    expect(restored.worldbookSettings.characterBudget, 0);
    expect(restored.turns.single.assistantVisibility, ChatMessageVisibility.deleted);
    expect(restored.turns.single.assistantText, isEmpty);
    expect(restored.turns.single.resourcePins, session.turns.single.resourcePins);
    expect(restored.draft, session.draft);
    final document = ChatSessionMapper.encode(restored);
    expect(document['version'], ChatSessionMapper.currentVersion);
    expect(document['worldbookSettings'], {'scanDepth': 0, 'characterBudget': 0});
  });

  test('默认值归一化为稀疏对象且零值不被吞掉', () {
    expect(ChatWorldbookSettingsMapper.encode(ChatWorldbookSettings(scanDepth: 2, characterBudget: 32768)), isEmpty);
    final zero = ChatWorldbookSettingsMapper.read({'scanDepth': 0, 'characterBudget': 0});
    expect(zero.effective.scanDepth, 0);
    expect(zero.effective.budget, 0);
    expect(ChatWorldbookSettingsMapper.encode(zero), {'scanDepth': 0, 'characterBudget': 0});
  });

  test('未知、空值和越界字段拒绝', () {
    for (final value in [null, {'scanDepth': null}, {'scanDepth': -1}, {'scanDepth': 1001}, {'characterBudget': 1000001}, {'unknown': 1}]) {
      expect(() => ChatWorldbookSettingsMapper.read(value), throwsFormatException);
    }
  });

  test('会话深度为零保留常驻；忽略预算仅影响自身', () {
    final book = Worldbook(id: 'book', name: '世界书', entries: [
      WorldbookEntry(id: 'keyword', keys: const ['塔'], content: '关键词'),
      WorldbookEntry(id: 'ownDepth', keys: const ['塔'], scanDepth: 1, content: '独立深度'),
      WorldbookEntry(id: 'constant', constant: true, content: '常驻'),
      WorldbookEntry(id: 'ignored', constant: true, ignoreBudget: true, content: '不受预算'),
    ]);
    final noScan = activateWorldbooks(books: [book], messages: ['塔'], settings: ChatWorldbookSettings(scanDepth: 0).effective);
    expect(noScan.before, ['独立深度', '常驻', '不受预算']);
    final noBudget = activateWorldbooks(books: [book], messages: ['塔'], settings: ChatWorldbookSettings(characterBudget: 0).effective);
    expect(noBudget.before, ['不受预算']);
  });
}
