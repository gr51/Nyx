// 验证请求预览只读本地模型配置，不发送、不推进真实会话计时或轮询游标并在变化后失效。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_message_edit_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';
import '../../../../support/inline_regex_matcher.dart';

void main() {
  test('只读预览与草稿失效', () async {
    final storage = MemoryChatSessionRepository();
    final snapshot = messageEditSnapshot();
    storage.records[snapshot.id] = snapshot;
    final connections = MemoryModelConnectionRepository();
    final generation = MemoryChatGenerationRepository();
    final resources = MemoryResourceCatalogRepository();
    final model = ChatViewModel(
      connections: connections,
      generation: generation,
      sessions: storage,
      resources: resources,
      regexMatcher: InlineRegexMatcher(),
    );
    addTearDown(() async {
      model.dispose();
      await model.flush();
      await generation.dispose();
    });
    await model.ready;
    model.openSession(snapshot.id);
    final before = model.currentSession!.snapshot();
    final request = model.capturePromptPreview()!;
    final preview = await model.previewCurrentRequest(request);
    expect(preview, isNotNull);
    expect(preview!.requestText, contains('unfinished draft'));
    expect(generation.calls, isEmpty);
    expect(connections.loadAttempts, 1);
    expect(connections.saveAttempts, 0);
    expect(connections.fetchAttempts, 0);
    expect(model.currentSession!.routingCursors, before.routingCursors);
    expect(model.currentSession!.modelTarget, before.modelTarget);
    expect(model.currentSession!.revision, before.revision);
    expect(model.currentSession!.worldbookTiming, before.worldbookTiming);
    expect(model.draft, before.draft);
    model.setDraft('新的草稿');
    expect(model.isPromptPreviewCurrent(request), false);
    expect(await model.previewCurrentRequest(request), isNull);
  });
}
