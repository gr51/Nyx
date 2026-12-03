// 验证工坊人设页的新建、编辑、默认切换、删除确认、失败恢复与窄屏布局。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/models/persona_limits.dart';
import 'package:nyx/features/personas/domain/repositories/persona_exchange_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/personas/presentation/pages/persona_editor_page.dart';
import 'package:nyx/features/personas/presentation/pages/persona_import_page.dart';
import 'package:nyx/features/personas/presentation/pages/personas_page.dart';
import 'package:nyx/features/personas/presentation/view_models/personas_view_model.dart';

import '../../../../support/memory_persona_repository.dart';

const _traveler = Persona(id: 'traveler', name: '旅人', description: '背着旧相机。');
const _scholar = Persona(id: 'scholar', name: '学者');

Future<void> _pump(
  WidgetTester tester,
  MemoryPersonaRepository repository, {
  double width = 360,
  bool reduceMotion = false,
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  if (reduceMotion) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: PersonasPage(repository: repository),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _menu(WidgetTester tester, String name, String action) async {
  await tester.tap(find.byTooltip('$name操作'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an empty library offers to create the first persona', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository();
    await _pump(tester, repository);

    expect(find.text('还没有人设'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '新建'));
    await tester.pumpAndSettle();
    expect(find.text('新建人设'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('persona-name')), ' 旅人 ');
    await tester.enterText(
      find.byKey(const Key('persona-description')),
      '背着旧相机。',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.byType(PersonaEditorPage), findsNothing);
    final saved = repository.library.personas.single;
    expect(saved.name, '旅人');
    expect(saved.description, '背着旧相机。');
    expect(saved.placement, PersonaPlacement.inPrompt);
    expect(PersonaLimits.validId(saved.id), isTrue);
    // The first persona takes effect at once.
    expect(repository.library.defaultPersonaId, saved.id);
    expect(find.text('旅人'), findsOneWidget);
    expect(find.text('默认'), findsOneWidget);
    expect(find.text('背着旧相机。'), findsOneWidget);
    expect(find.text('还没有人设'), findsNothing);
  });

  testWidgets('depth and role appear only when the description is inserted', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository(
      PersonaLibrary(personas: const [_traveler]),
    );
    await _pump(tester, repository);
    await tester.tap(find.text('旅人'));
    await tester.pumpAndSettle();
    expect(find.text('编辑人设'), findsOneWidget);
    expect(find.byKey(const Key('persona-depth')), findsNothing);

    await tester.tap(find.text('插入对话'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('persona-depth')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('persona-depth')), '');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('0 到 999'), findsOneWidget);
    expect(repository.saves, 0);

    await tester.enterText(find.byKey(const Key('persona-depth')), '4');
    await tester.tap(find.text('用户'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(
      repository.library.personas.single,
      const Persona(
        id: 'traveler',
        name: '旅人',
        description: '背着旧相机。',
        placement: PersonaPlacement.atDepth,
        depth: 4,
        role: PromptRole.user,
      ),
    );
  });

  testWidgets('a blank name is refused before saving', (tester) async {
    final repository = MemoryPersonaRepository();
    await _pump(tester, repository);
    await tester.tap(find.widgetWithText(TextButton, '新建'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('请填写名字'), findsOneWidget);
    expect(find.byType(PersonaEditorPage), findsOneWidget);
    expect(repository.saves, 0);
  });

  testWidgets('a failed save stays on the editor with the draft', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository(
      PersonaLibrary(personas: const [_traveler]),
    )..saveFailure = PersonaIssue.conflict;
    await _pump(tester, repository);
    await tester.tap(find.text('旅人'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('persona-name')), '归人');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('人设已在别处变更，请重新读取。'), findsOneWidget);
    expect(find.byType(PersonaEditorPage), findsOneWidget);
    expect(find.text('归人'), findsOneWidget);

    repository.saveFailure = null;
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(PersonaEditorPage), findsNothing);
    expect(repository.library.personas.single.name, '归人');
    expect(find.text('人设已在别处变更，请重新读取。'), findsNothing);
  });

  testWidgets('leaving with changes asks first, without changes does not', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository(
      PersonaLibrary(personas: const [_traveler]),
    );
    await _pump(tester, repository);
    await tester.tap(find.text('旅人'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PersonaEditorPage), findsNothing);

    await tester.tap(find.text('旅人'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('persona-name')), '归人');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(PersonaEditorPage), findsOneWidget);
    expect(find.text('归人'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(find.byType(PersonaEditorPage), findsNothing);
    expect(repository.saves, 0);
    expect(find.text('旅人'), findsOneWidget);
  });

  testWidgets('the default moves between personas and can be cleared', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository(
      PersonaLibrary(
        personas: const [_traveler, _scholar],
        defaultPersonaId: 'traveler',
      ),
    );
    await _pump(tester, repository);
    expect(find.text('默认'), findsOneWidget);

    await _menu(tester, '学者', '设为默认');
    expect(repository.library.defaultPersonaId, 'scholar');
    expect(find.text('默认'), findsOneWidget);

    await _menu(tester, '学者', '取消默认');
    expect(repository.library.defaultPersonaId, isNull);
    expect(find.text('默认'), findsNothing);
  });

  testWidgets('deleting asks first and says what happens to conversations', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository(
      PersonaLibrary(
        personas: const [_traveler, _scholar],
        defaultPersonaId: 'traveler',
      ),
    );
    await _pump(tester, repository);

    await _menu(tester, '学者', '删除');
    expect(find.text('删除“学者”？'), findsOneWidget);
    expect(find.text('选用它的会话将改用默认人设。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(repository.library.personas, hasLength(2));

    await _menu(tester, '旅人', '删除');
    expect(find.textContaining('它是默认人设'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(repository.library.personas, [_scholar]);
    expect(repository.library.defaultPersonaId, isNull);
    expect(find.text('旅人'), findsNothing);
  });

  testWidgets('an unreadable library shows why and can be read again', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository(
      PersonaLibrary(personas: const [_traveler]),
    )..loadFailure = PersonaIssue.corrupt;
    await _pump(tester, repository);

    expect(find.text('人设文件损坏，原文件未改动。'), findsOneWidget);
    expect(find.text('还没有人设'), findsNothing);
    expect(
      tester.widget<TextButton>(find.widgetWithText(TextButton, '新建')).enabled,
      isFalse,
    );

    repository.loadFailure = null;
    await tester.tap(find.text('重新读取'));
    await tester.pumpAndSettle();
    expect(find.text('人设文件损坏，原文件未改动。'), findsNothing);
    expect(find.text('旅人'), findsOneWidget);
  });

  testWidgets('a full library says so and stops offering to add', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository(
      PersonaLibrary(
        personas: [
          for (var index = 0; index < PersonaLimits.personas; index++)
            Persona(id: 'p$index', name: '人设 $index'),
        ],
      ),
    );
    await _pump(tester, repository);

    expect(find.textContaining('已达 64 个上限'), findsOneWidget);
    expect(
      tester.widget<TextButton>(find.widgetWithText(TextButton, '新建')).enabled,
      isFalse,
    );
  });

  testWidgets('list and editor fit a 320dp viewport with long content', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository(
      PersonaLibrary(
        personas: [
          Persona(id: 'long', name: '很长的名字' * 12, description: '很长的描述。' * 80),
        ],
        defaultPersonaId: 'long',
      ),
    );
    await _pump(tester, repository, width: 320, reduceMotion: true, textScale: 2);
    expect(tester.takeException(), isNull);
    expect(find.text('默认'), findsOneWidget);
    expect(tester.getRect(find.text('默认')).right, lessThanOrEqualTo(320));

    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('插入对话'));
    await tester.tap(find.text('插入对话'));
    // With reduced motion the extra fields are there on the next frame.
    await tester.pump();
    expect(find.byKey(const Key('persona-depth')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('import preview fits 320dp dark theme with long text', (
    tester,
  ) async {
    final repository = MemoryPersonaRepository();
    final exchange = _FakePersonaExchangeRepository(
      PersonaImportPreview(
        [
          Persona(
            id: 'imported-1',
            name: '非常长的导入人设名称' * 6,
            description: '非常长的导入人设描述。' * 40,
          ),
        ],
        notice: '已自动忽略不支持的扩展字段',
      ),
    );
    final model = PersonasViewModel(repository, exchange: exchange);
    addTearDown(model.dispose);
    await model.load();
    await model.pickImport();

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.darkStar),
        home: PersonaImportPage(model: model),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('待导入 (1) · 作为新条目添加'), findsOneWidget);
    expect(find.text('已自动忽略不支持的扩展字段'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

final class _FakePersonaExchangeRepository implements PersonaExchangeRepository {
  _FakePersonaExchangeRepository(this.preview);
  final PersonaImportPreview preview;

  @override
  Future<PersonaImportPreview?> pick() async => preview;

  @override
  Future<void> export(List<Persona> personas) async {}
}
