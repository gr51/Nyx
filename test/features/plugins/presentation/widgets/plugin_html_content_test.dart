// 验证 HTML 扩展走独立沙箱，而非被作为 Markdown 解释，且无平台时明确保持降级边界。
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_extension_views.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_sandbox_html.dart';

void main() {
  testWidgets('HTML uses its own sandbox and does not call Markdown', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var markdownCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return buildPluginContent(
              context,
              const NyxHtmlContent('<b>plugin</b>'),
              (context, text) {
                markdownCalls++;
                return Text(text);
              },
            );
          },
        ),
      ),
    );
    expect(find.byType(PluginSandboxHtml), findsOneWidget);
    expect(find.text('HTML 展示面不可用'), findsOneWidget);
    expect(markdownCalls, 0);
  });

  testWidgets('Markdown still uses the supplied renderer', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return buildPluginContent(
              context,
              const NyxMarkdownContent('**plugin**'),
              (context, text) => Text(text),
            );
          },
        ),
      ),
    );
    expect(find.text('**plugin**'), findsOneWidget);
    expect(find.byType(PluginSandboxHtml), findsNothing);
  });
}
