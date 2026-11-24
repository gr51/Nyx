// 验证全屏模型选择器的固定搜索、键盘避让和取消操作，不依赖网络或凭据。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/model_settings/presentation/widgets/model_picker_scaffold.dart';

void main() {
  Future<void> open(WidgetTester tester, {double scale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
      tester.view.resetViewInsets();
    });
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => ModelPickerScaffold(
                  title: '添加模型',
                  selectedCount: 1,
                  onCancel: () => Navigator.of(context).pop(),
                  onConfirm: () => Navigator.of(context).pop(),
                  search: const TextField(
                    key: Key('search'),
                    decoration: InputDecoration(labelText: '搜索模型'),
                  ),
                  body: ListView.builder(
                    key: const Key('list'),
                    itemCount: 100,
                    itemBuilder: (_, index) =>
                        ListTile(title: Text('model-$index')),
                  ),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  testWidgets('全屏占满可用宽度，搜索和确认不随长列表滚走', (tester) async {
    await open(tester);
    expect(tester.getSize(find.byType(Dialog)).width, 320);
    final search = tester.getTopLeft(find.byKey(const Key('search')));
    final confirm = tester.getTopLeft(
      find.byKey(const Key('model-picker-confirm')),
    );
    await tester.drag(find.byKey(const Key('list')), const Offset(0, -420));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(const Key('search'))), search);
    expect(
      tester.getTopLeft(find.byKey(const Key('model-picker-confirm'))),
      confirm,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('320dp两倍字与键盘下搜索和确认仍在视口内', (tester) async {
    await open(tester, scale: 2);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    final confirm = find.byKey(const Key('model-picker-confirm'));
    expect(tester.getBottomRight(confirm).dy, lessThanOrEqualTo(360));
    expect(
      tester.getBottomRight(find.byKey(const Key('search'))).dy,
      lessThan(360),
    );
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Escape关闭全屏选择器并保留原入口', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('打开'), findsOneWidget);
  });
}
