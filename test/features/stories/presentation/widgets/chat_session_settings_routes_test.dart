// 验证会话模型子页继承局部外观，取消或会话切换都不修改共享配置。
import 'dart:async';

import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/data/repositories/built_in_characters.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/presentation/services/chat_session_settings_routes.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_model_picker.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const NyxAppearance _defaults = (
  mode: ThemeMode.light,
  lightPreset: NyxTheme.paperInk,
  darkPreset: NyxTheme.darkStar,
  layout: NyxLayoutMode.bubble,
  readingSize: 14.5,
  background: AppearanceBackground.plain,
  backgroundDim: 0.0,
  backgroundBlur: 0.0,
  bubbleRadius: 18.0,
  bubbleBlur: 0.0,
  bubbleMaxWidth: 310.0,
  messageSpacing: 12.0,
  bubbleAlignment: BubbleAlignment.bySpeaker,
  showAvatar: false,
  showName: true,
  lineHeight: null,
  readingFont: ReadingFont.system,
);

void main() {
  testWidgets('模型选择页使用会话深色，取消不修改默认外观或模型配置', (tester) async {
    final connections = MemoryModelConnectionRepository();
    final transport = MemoryChatGenerationRepository();
    final model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: builtInCharacters.single,
    );
    await model.ready;
    await model.setAppearance(
      model.captureSettings()!,
      ChatAppearanceOverrides(mode: ChatAppearanceMode.dark),
    );
    expect(await model.flush(), isTrue);
    // 排空写入要在 widget 测试时钟内完成，清理阶段只释放资源。
    addTearDown(() {
      model.dispose();
      unawaited(transport.dispose());
    });
    final probe = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Builder(
          key: probe,
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => unawaited(
                ChatSessionSettingsRoutes.openModel(
                  context: context,
                  model: model,
                  repository: connections,
                  defaults: _defaults,
                ),
              ),
              child: const Text('Select model'),
            ),
          ),
        ),
      ),
    );
    final revision = model.currentSession!.revision;
    await tester.tap(find.text('Select model'));
    await tester.pumpAndSettle();
    expect(
      tester.element(find.byType(ChatModelPicker)).nyx.brightness,
      Brightness.dark,
    );
    expect(probe.currentContext!.nyx.brightness, Brightness.light);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ChatModelPicker), findsNothing);
    expect(model.currentSession!.modelTarget, isNull);
    expect(model.currentSession!.revision, revision);
    expect(connections.saveAttempts, 0);
    expect(connections.fetchAttempts, 0);
    expect(transport.calls, isEmpty);

    await tester.tap(find.text('Select model'));
    await tester.pumpAndSettle();
    final previousId = model.sessionId!;
    await model.newSession();
    model.openSession(previousId);
    await tester.pumpAndSettle();
    expect(find.text('会话已切换'), findsOneWidget);
    expect(find.byType(ChatModelPicker), findsNothing);
    expect(model.currentSession!.modelTarget, isNull);
    expect(connections.saveAttempts, 0);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(await model.flush(), isTrue);
  });
}
