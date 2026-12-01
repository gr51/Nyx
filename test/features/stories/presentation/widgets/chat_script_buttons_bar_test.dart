// 验证脚本按钮栏无按钮时不占位，点击按钮只派发宿主给出的按钮标识。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_compatibility_surface.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_script_buttons_bar.dart';

void main() {
  testWidgets('没有可见按钮时不占位', (tester) async {
    final port = _FakePort(const []);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatScriptButtonsBar(chat: null, port: () => port),
        ),
      ),
    );
    expect(find.byKey(const Key('chat-script-buttons')), findsNothing);
  });

  testWidgets('点击按钮派发宿主事件标识', (tester) async {
    final port = _FakePort(const [
      (id: 'child-a_123', label: '前往学校'),
      (id: 'child-a_456', label: '商店'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatScriptButtonsBar(chat: null, port: () => port),
        ),
      ),
    );
    expect(find.text('前往学校'), findsOneWidget);
    await tester.tap(find.text('商店'));
    expect(port.triggered, ['child-a_456']);
  });
}

final class _FakePort implements ChatCardSessionPort {
  _FakePort(this.buttons);

  final List<({String id, String label})> buttons;
  final List<String> triggered = [];

  @override
  void releaseAll() {}

  @override
  List<({String id, String label})> scriptButtons() => buttons;

  @override
  void triggerScriptButton(String id) => triggered.add(id);

  @override
  List<NyxPromptInjection> promptInjections() => const [];

  @override
  void consumePromptInjections(List<NyxPromptInjection> used) {}
}
