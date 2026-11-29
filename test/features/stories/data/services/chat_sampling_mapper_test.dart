// 验证三态覆盖、冻结参数和 v15 迁移不会把省略值补回。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/stories/data/services/chat_sampling_mapper.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_sampling_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('absent inherits, null omits and number overrides', () {
    final overrides = ChatSamplingMapper.read({'temperature': 0.7, 'maxTokens': null});
    final frozen = overrides.apply(const SamplingParameters(topP: 0.8, maxTokens: 1024));
    expect(frozen.topP, 0.8);
    expect(frozen.temperature, 0.7);
    expect(frozen.maxTokens, isNull);
    expect(frozen.omitMaxTokens, isTrue);
    expect(ChatSamplingMapper.readFrozen(ChatSamplingMapper.frozen(frozen)), frozen);
    expect(ChatSamplingMapper.write(overrides).containsKey('topP'), isFalse);
    expect(() => ChatSamplingMapper.read({'maxTokens': 4.5}), throwsFormatException);
    expect(() => ChatSamplingMapper.read({'topP': double.nan}), throwsFormatException);
  });
  test('turn cloning preserves frozen sampling and v14 stays legacy', () {
    const sampling = SamplingParameters(temperature: 0.4, omitMaxTokens: true);
    final session = ChatSession.fromSnapshot(storageSnapshot());
    session.updateTurn(session.turns.single.id, (turn) => ChatTurn(id: turn.id, userText: 'question',
      assistantText: 'answer', status: ChatTurnStatus.complete, sampling: sampling));
    session.samplingOverrides = ChatSamplingMapper.read({'maxTokens': null});
    final current = ChatSessionMapper.encode(session.snapshot());
    final restored = ChatSessionMapper.decode(utf8.encode(jsonEncode(current)), fileId: session.id);
    expect(restored.turns.single.withText(assistantText: 'edited').sampling, sampling);
    expect(restored.turns.single.withRouting(null).sampling, sampling);
    current['version'] = 14;
    stripSamplingFields(current);
    final legacy = ChatSessionMapper.decode(utf8.encode(jsonEncode(current)), fileId: session.id);
    expect(legacy.turns.single.sampling, isNull);
    expect(legacy.samplingOverrides, const ChatSamplingOverrides.empty());
  });
}
