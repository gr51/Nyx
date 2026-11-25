// 验证请求接受前冻结采样且停止后重试不采用新会话覆盖。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_sampling_overrides.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  test('retry keeps frozen explicit omission', () async {
    final connections = MemoryModelConnectionRepository()..connection = const ModelConnection(
      baseUrl: 'https://example.invalid/v1', apiKey: '', modelId: 'model');
    final transport = MemoryChatGenerationRepository();
    final storage = MemoryChatSessionRepository();
    final model = ChatViewModel(connections: connections, generation: transport,
      sessions: storage, initialCharacter: storageCharacter());
    await model.ready;
    final initial = model.currentSession!.samplingOverrides;
    await model.setSamplingOverrides(model.captureSettings()!, ChatSamplingOverrides({ChatSamplingField.maxTokens: null}), expected: initial);
    model.setDraft('question');
    expect(model.send(model.draft), isTrue);
    for (var i = 0; i < 30; i++) { await Future<void>.delayed(Duration.zero); }
    expect(transport.calls.single.sampling.omitMaxTokens, isTrue);
    expect(storage.records[model.sessionId]!.turns.single.sampling!.omitMaxTokens, isTrue);
    model.stop();
    await model.setSamplingOverrides(model.captureSettings()!, ChatSamplingOverrides({ChatSamplingField.maxTokens: 300}),
      expected: model.currentSession!.samplingOverrides);
    expect(model.retryLast(), isTrue);
    for (var i = 0; i < 30; i++) { await Future<void>.delayed(Duration.zero); }
    expect(transport.calls, hasLength(2));
    expect(transport.calls.last.sampling.omitMaxTokens, isTrue);
    model.dispose();
    await model.flush();
    await transport.dispose();
  });
}
