// 验证整页表单：滚出视野的字段仍参与校验，未通过时滚动到最靠上的一项；列表页中的字段与分节标题同样可用。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/form_scroll.dart';

String? _required(String? value) => (value ?? '').isEmpty ? '必填' : null;

Future<GlobalKey<FormState>> _pump(
  WidgetTester tester, {
  required String first,
  required String last,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 480);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final form = GlobalKey<FormState>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Form(
          key: form,
          child: FormScrollView(
            children: [
              TextFormField(
                key: const Key('first'),
                initialValue: first,
                validator: _required,
              ),
              const SizedBox(height: 1200),
              TextFormField(
                key: const Key('last'),
                initialValue: last,
                validator: _required,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return form;
}

bool _validate(WidgetTester tester, GlobalKey<FormState> form) =>
    validateAndReveal(tester.element(find.byType(Form)), form.currentState!);

void main() {
  testWidgets('a field out of view is checked and brought into view', (
    tester,
  ) async {
    final form = await _pump(tester, first: '有', last: '');
    expect(find.byKey(const Key('last')).hitTestable(), findsNothing);

    expect(_validate(tester, form), isFalse);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('last')).hitTestable(), findsOneWidget);
    expect(find.text('必填'), findsOneWidget);
  });

  testWidgets('of several failing fields the topmost is shown', (tester) async {
    final form = await _pump(tester, first: '', last: '');
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('first')).hitTestable(), findsNothing);

    expect(_validate(tester, form), isFalse);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('first')).hitTestable(), findsOneWidget);
    expect(find.text('必填'), findsNWidgets(2));
  });

  testWidgets('a valid form stays where it is', (tester) async {
    final form = await _pump(tester, first: '有', last: '有');
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;

    expect(_validate(tester, form), isTrue);
    await tester.pumpAndSettle();

    expect(position.pixels, 0);
    expect(find.text('必填'), findsNothing);
  });

  testWidgets('reduced motion jumps to the field without animating', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final form = await _pump(tester, first: '有', last: '');

    expect(_validate(tester, form), isFalse);
    await tester.pump();

    expect(find.byKey(const Key('last')).hitTestable(), findsOneWidget);
  });

  testWidgets('fields among slivers are checked next to a long list', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 480);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final form = GlobalKey<FormState>();
    var added = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Form(
            key: form,
            child: CustomScrollView(
              slivers: [
                SliverFormFields(
                  children: [
                    TextFormField(key: const Key('name'), validator: _required),
                  ],
                ),
                SliverToBoxAdapter(
                  child: FormSectionHeader(
                    '词条',
                    action: TextButton(
                      onPressed: () => added++,
                      child: const Text('添加'),
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: 60,
                  itemBuilder: (_, index) =>
                      ListTile(title: Text('第 $index 项')),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('词条'), findsOneWidget);
    await tester.tap(find.text('添加'));
    expect(added, 1);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('name')).hitTestable(), findsNothing);

    expect(_validate(tester, form), isFalse);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('name')).hitTestable(), findsOneWidget);
    expect(find.text('必填'), findsOneWidget);
  });
}
