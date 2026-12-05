// 验证应用引导与聊天接线，所有会话读写均通过合成内存仓库。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/app.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_settings_page.dart';
import 'package:nyx/features/onboarding/domain/repositories/onboarding_repository.dart';
import 'package:nyx/features/onboarding/presentation/pages/onboarding_page.dart';
import 'package:nyx/features/smart_import/presentation/widgets/character_import_sheet.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/domain/repositories/global_variable_repository.dart';
import 'package:nyx/features/stories/domain/models/variable_snapshot.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';

import '../support/character_card_fixture.dart';
import '../support/inline_regex_matcher.dart';
import '../support/memory_chat_generation_repository.dart';
import '../support/memory_chat_session_repository.dart';
import '../support/memory_character_repository.dart';
import '../support/memory_model_connection_repository.dart';
import '../support/memory_persona_repository.dart';
import '../support/memory_resource_catalog_repository.dart';
import '../support/memory_onboarding_repository.dart';
import '../support/model_settings_fixture.dart';

const _character = CharacterCard(
  id: 'onboarding-test-card',
  name: '引导测试角色',
  description: '只保存在测试内存中的角色。',
  tags: [],
  openingMessage: '{{char}}向你问好。',
  format: CharacterCardFormat.v2,
);

const _connection = ModelConnection(
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'test-key',
  modelId: 'test-model',
);

void main() {
  late MemoryOnboardingRepository onboarding;
  late MemoryCharacterRepository characters;
  late MemoryModelConnectionRepository models;
  late MemoryChatGenerationRepository generation;
  late MemoryChatSessionRepository sessions;
  late MemoryResourceCatalogRepository resources;

  setUp(() {
    resources = MemoryResourceCatalogRepository();
    onboarding = MemoryOnboardingRepository(completed: false);
    characters = MemoryCharacterRepository();
    models = MemoryModelConnectionRepository();
    generation = MemoryChatGenerationRepository();
    sessions = MemoryChatSessionRepository();
  });
  tearDown(() => generation.dispose());

  Future<void> launch(
    WidgetTester tester, {
    OnboardingRepository? onboardingRepository,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    });
    await tester.pumpWidget(
      NyxApp(
        onboardingRepository: onboardingRepository ?? onboarding,
        characterRepository: characters,
        modelConnectionRepository: models,
        chatGenerationRepository: generation,
        chatSessionRepository: sessions,
        resourceRepository: resources,
        regexMatcher: InlineRegexMatcher(),
        personaRepository: MemoryPersonaRepository(),
        globalVariableRepository: _EmptyGlobalVariables(),
        memoryRepository: _DisabledMemory(),
        tableRepository: _EmptyTables(),
        ruleRepository: _EmptyRules(),
      ),
    );
    await _pumpUi(tester);
  }

  /// Ends the open import sheet as a confirmed import of a card that brings
  /// a worldbook does.
  Future<void> importCardWithWorldbook(WidgetTester tester) async {
    final draft = decodeCharacterFile(cardDocument());
    final sheet = find.byType(CharacterImportSheet);
    await tester.runAsync(
      () => tester.widget<CharacterImportSheet>(sheet).afterSave!(draft),
    );
    characters.cards[draft.card.id] = draft.card;
    Navigator.of(tester.element(sheet))
        .pop<SavedCharacter>((card: draft.card, added: true));
    await _pumpUi(tester);
  }

  testWidgets('导入带世界书的角色卡时，世界书一并存入资源目录', (tester) async {
    await launch(tester);
    await _tapOnboarding(tester, OnboardingPage.importKey);
    await importCardWithWorldbook(tester);

    final book = resources.catalog.worldbooks.single;
    expect(book.id, startsWith('lore-import-'));
    expect(book.name, '测试角色 的世界书');
    expect(book.entries.single.content, '一片测试树林。');
    expect(find.text('已导入 测试角色'), findsOneWidget);
  });

  testWidgets('世界书未能保存时角色照常导入并说明', (tester) async {
    resources.saveFailure = ResourceCatalogIssue.save;
    await launch(tester);
    await _tapOnboarding(tester, OnboardingPage.importKey);
    await importCardWithWorldbook(tester);

    expect(resources.catalog.worldbooks, isEmpty);
    expect(find.text('已导入 测试角色，世界书未能完整导入'), findsOneWidget);
    expect(find.byType(LibraryPage), findsOneWidget);
  });

  testWidgets('首次安装显示引导，不挂载聊天首页或自动选择角色', (tester) async {
    await launch(tester);

    _expectWelcome(tester);
    expect(find.text('欢迎来到 Nyx'), findsOneWidget);
    expect(_guide(tester).viewModel.selectedCharacter, isNull);
    expect(_guide(tester).viewModel.modelId, isNull);
    expect(onboarding.completed, isFalse);
    expect(onboarding.readAttempts, 1);
    expect(onboarding.saveAttempts, 0);
    expect(characters.cards, isEmpty);
    expect(models.saveAttempts, 0);
    expect(models.fetchAttempts, 0);
  });

  testWidgets('引导中的模型设置仅保存全局连接且取消后仍在引导', (tester) async {
    await launch(tester);
    await _tapOnboarding(tester, OnboardingPage.modelKey);
    expect(find.byType(ModelSettingsPage), findsOneWidget);
    expect(
      tester
          .widget<ModelSettingsPage>(find.byType(ModelSettingsPage))
          .repository,
      same(models),
    );

    await _tap(tester, find.byType(BackButton));

    expect(find.byType(ModelSettingsPage), findsNothing);
    _expectWelcome(tester);
    expect(_guide(tester).viewModel.busy, isFalse);
    expect(_guide(tester).viewModel.modelId, isNull);
    expect(onboarding.completed, isFalse);
    expect(onboarding.saveAttempts, 0);
    expect(models.connection, isNull);
    expect(models.saveAttempts, 0);
    expect(models.fetchAttempts, 0);
  });

  for (final action in [
    (name: '完成引导', key: OnboardingPage.continueKey),
    (name: '跳过引导', key: OnboardingPage.skipKey),
  ]) {
    testWidgets('${action.name}后用同一内存仓库重建应用直达首页，不清空已有数据', (tester) async {
      characters.cards[_character.id] = _character;
      models.connection = _connection;
      await launch(tester);
      final originalState = tester.state(find.byType(NyxApp));
      expect(_guide(tester).viewModel.selectedCharacter, isNull);

      await _tapOnboarding(tester, action.key);
      _expectUnselectedHome(tester);
      expect(onboarding.completed, isTrue);
      expect(onboarding.saveAttempts, 1);
      final modelLoads = models.loadAttempts;

      // Unmount first so the second NyxApp cannot reuse its previous State.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await launch(tester);

      expect(tester.state(find.byType(NyxApp)), isNot(same(originalState)));
      _expectUnselectedHome(tester);
      expect(onboarding.readAttempts, 2);
      expect(onboarding.saveAttempts, 1);
      expect(characters.cards[_character.id], same(_character));
      expect(characters.cards.length, 1);
      expect(characters.saveAttempts, 0);
      expect(models.connection?.modelId, _connection.modelId);
      expect(models.connection?.baseUrl, _connection.baseUrl);
      expect(models.connection?.apiKey, _connection.apiKey);
      expect(models.loadAttempts, modelLoads);
      expect(models.saveAttempts, 0);
      expect(models.fetchAttempts, 0);
    });
  }

  testWidgets('浏览角色只有显式选择才传入完成引导后的聊天首页', (tester) async {
    characters.cards[_character.id] = _character;
    await launch(tester);
    expect(_guide(tester).viewModel.selectedCharacter, isNull);
    await _tapOnboarding(tester, OnboardingPage.browseKey);
    expect(find.byType(LibraryPage), findsOneWidget);
    expect(find.byType(ChatPage), findsNothing);

    await _tap(tester, find.text(_character.name));
    await _tap(tester, find.widgetWithText(FilledButton, '开始新对话'));

    _expectWelcome(tester);
    expect(_guide(tester).viewModel.selectedCharacter, same(_character));
    expect(onboarding.completed, isFalse);
    expect(onboarding.saveAttempts, 0);
    await _tapOnboarding(tester, OnboardingPage.continueKey);

    expect(find.byType(OnboardingPage), findsNothing);
    expect(find.byType(ChatPage), findsOneWidget);
    expect(
      tester.widget<ChatPage>(find.byType(ChatPage)).initialCharacter,
      same(_character),
    );
    expect(find.text('未选择角色'), findsNothing);
    expect(onboarding.completed, isTrue);
  });

  testWidgets('取消角色导入保留引导，不写入角色或完成记录', (tester) async {
    await launch(tester);
    await _tapOnboarding(tester, OnboardingPage.importKey);
    expect(find.byType(CharacterImportSheet), findsOneWidget);

    await _tap(tester, find.text('取消'));

    expect(find.byType(CharacterImportSheet), findsNothing);
    expect(find.byType(LibraryPage), findsNothing);
    _expectWelcome(tester);
    expect(_guide(tester).viewModel.busy, isFalse);
    expect(_guide(tester).viewModel.selectedCharacter, isNull);
    expect(characters.cards, isEmpty);
    expect(characters.saveAttempts, 0);
    expect(onboarding.completed, isFalse);
    expect(onboarding.saveAttempts, 0);
  });

  testWidgets('成功返回导入结果后打开角色库，但不自动选择或完成引导', (tester) async {
    await launch(tester);
    await _tapOnboarding(tester, OnboardingPage.importKey);

    // The import sheet tests cover parsing and saving. Here test its app result.
    characters.cards[_character.id] = _character;
    Navigator.of(tester.element(find.byType(CharacterImportSheet)))
        .pop<SavedCharacter>((card: _character, added: true));
    await _pumpUi(tester);

    expect(find.byType(CharacterImportSheet), findsNothing);
    expect(find.byType(LibraryPage), findsOneWidget);
    expect(find.text(_character.name), findsOneWidget);
    expect(find.byType(ChatPage), findsNothing);
    expect(onboarding.completed, isFalse);
    expect(onboarding.saveAttempts, 0);

    await _tap(tester, find.byType(BackButton));
    _expectWelcome(tester);
    expect(_guide(tester).viewModel.selectedCharacter, isNull);
    // 导入成功提示仍覆盖底部按钮，等它自行消退后再继续引导。
    await tester.pump(const Duration(seconds: 5));
    await _tapOnboarding(tester, OnboardingPage.continueKey);
    _expectUnselectedHome(tester);
    expect(characters.cards[_character.id], same(_character));
  });

  testWidgets('供应商保存返回列表，显式目标选择后返回引导才显示摘要', (tester) async {
    await launch(tester);
    await _tapOnboarding(tester, OnboardingPage.modelKey);
    final page = tester.widget<ModelSettingsPage>(
      find.byType(ModelSettingsPage),
    );
    expect(page.repository, same(models));
    expect(page.onChanged, isNotNull);
    await openNewProvider(tester);
    await fillModelSettings(tester);
    await tapModelControl(tester, 'model-editor-save');
    expect(find.byType(ModelSettingsPage), findsOneWidget);
    // 87bd9e8：首次建立可用连接时自动选中该供应商的第一个模型。
    expect(
      models.configuration.currentTarget,
      isA<DirectModelTarget>().having(
        (target) => target.reference.modelId,
        'modelId',
        'manual-model',
      ),
    );
    await tester.tap(find.text('模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('manual-model'));
    await tester.pumpAndSettle();
    await _tap(tester, find.byType(BackButton));
    _expectWelcome(tester);
    expect(_guide(tester).viewModel.modelId, 'manual-model');
    expect(onboarding.completed, isFalse);
    expect(onboarding.saveAttempts, 0);
    expect(models.fetchAttempts, 0);
    await _tapOnboarding(tester, OnboardingPage.modelKey);
    expect(find.byType(ModelSettingsPage), findsOneWidget);
  });

  testWidgets('引导纯读路由名称，不发请求；清除目标返回后摘要清空', (tester) async {
    models.configuration = modelConfigurationFixture(
      withGroup: true,
      currentTarget: const RoutingModelTarget('route-a'),
    );
    await launch(tester);
    expect(_guide(tester).viewModel.modelId, '合成路由');
    expect(models.saveAttempts, 0);
    expect(models.fetchAttempts, 0);
    await _tapOnboarding(tester, OnboardingPage.modelKey);
    await tester.tap(find.byTooltip('模型操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除当前选择'));
    await tester.pumpAndSettle();
    await tapModelControl(tester, 'model-delete-confirm');
    await _tap(tester, find.byType(BackButton));
    _expectWelcome(tester);
    expect(_guide(tester).viewModel.modelId, isNull);
    expect(onboarding.completed, isFalse);
    expect(generation.calls, isEmpty);
    expect(models.fetchAttempts, 0);
  });

  testWidgets('完成引导后显式发送使用共享连接，从左工坊返回模型页不重复发送', (tester) async {
    characters.cards[_character.id] = _character;
    models.connection = _connection;
    await launch(tester);
    await _tapOnboarding(tester, OnboardingPage.browseKey);
    await _tap(tester, find.text(_character.name));
    await _tap(tester, find.widgetWithText(FilledButton, '开始新对话'));
    await _tapOnboarding(tester, OnboardingPage.continueKey);
    final before = models.loadAttempts;
    await tester.enterText(find.byType(TextField), '合成问题');
    await tester.pump();
    await _tap(tester, find.byTooltip('发送'));
    // 一次发送会按用途分别读取配置（提示预算与生成目标），只要求确实用了共享连接；
    // 是否重复发送由下方 generation.calls 判断。
    expect(models.loadAttempts, greaterThan(before));
    for (
      var attempt = 0;
      attempt < 100 && generation.calls.isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(generation.calls, hasLength(1));
    generation.calls.single.text('合成回答');
    generation.calls.single.finish();
    await _pumpUi(tester);
    expect(find.text('合成回答'), findsOneWidget);
    await _tap(tester, find.byTooltip('打开对话抽屉'));
    await _tap(tester, find.widgetWithText(OutlinedButton, '工坊'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('模型配置'));
    expect(find.byType(ModelSettingsPage), findsOneWidget);
    expect(
      tester
          .widget<ModelSettingsPage>(find.byType(ModelSettingsPage))
          .repository,
      same(models),
    );
    await _tap(tester, find.byType(BackButton));
    await _tap(tester, find.byType(BackButton));
    expect(find.text('合成回答'), findsOneWidget);
    expect(find.byType(OnboardingPage), findsNothing);
    expect(onboarding.saveAttempts, 1);
    expect(generation.calls, hasLength(1));
    expect(models.fetchAttempts, 0);
  });

  testWidgets('共享会话仓库在应用重建后恢复最近会话，但不发送', (tester) async {
    onboarding.completed = true;
    await launch(tester);
    expect(
      tester.widget<ChatPage>(find.byType(ChatPage)).sessionRepository,
      same(sessions),
    );
    await _tap(tester, find.text('浏览角色'));
    await _tap(tester, find.text('林渡'));
    await _tap(tester, find.widgetWithText(FilledButton, '开始新对话'));
    await tester.enterText(find.byType(TextField), '应用重建草稿');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await launch(tester);
    // 9cdd657：冷启动未指定角色时打开最近更新的会话，只切换选中项。
    expect(find.byType(OnboardingPage), findsNothing);
    expect(
      tester.widget<ChatPage>(find.byType(ChatPage)).initialCharacter,
      isNull,
    );
    expect(find.text('未选择角色'), findsNothing);
    expect(sessions.records, hasLength(1));
    // 两次启动各读一次列表；6355be8 的角色详情页另读一次判断是否已有对话。
    expect(sessions.loadAttempts, 3);
    // 恢复的会话把草稿放回输入框，侧栏列表再显示一次。
    expect(find.widgetWithText(TextField, '应用重建草稿'), findsOneWidget);
    await _tap(tester, find.byTooltip('打开对话抽屉'));
    expect(find.text('应用重建草稿'), findsNWidgets(2));
    expect(find.widgetWithText(OutlinedButton, '角色'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '工坊'), findsOneWidget);
    expect(generation.calls, isEmpty);
    expect(models.loadAttempts, 0);
  });

  for (final completed in [false, true]) {
    testWidgets('引导完成状态读取缓慢时不闪现聊天，读取结果为 $completed', (tester) async {
      onboarding.completed = completed;
      final decision = Completer<void>();
      final repository = _DelayedCompletionRepository(
        onboarding,
        decision.future,
      );
      await launch(tester, onboardingRepository: repository);

      expect(find.byType(ChatPage), findsNothing);
      expect(find.byType(OnboardingPage), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(ChatPage), findsNothing);
      expect(find.byType(OnboardingPage), findsNothing);

      decision.complete();
      await _pumpUi(tester);

      if (completed) {
        _expectUnselectedHome(tester);
      } else {
        _expectWelcome(tester);
      }
      expect(onboarding.readAttempts, 1);
      expect(onboarding.saveAttempts, 0);
    });
  }
}

OnboardingPage _guide(WidgetTester tester) =>
    tester.widget<OnboardingPage>(find.byType(OnboardingPage));

void _expectWelcome(WidgetTester tester) {
  expect(find.byType(OnboardingPage), findsOneWidget);
  expect(find.byType(ChatPage), findsNothing);
}

void _expectUnselectedHome(WidgetTester tester) {
  expect(find.byType(OnboardingPage), findsNothing);
  expect(find.byType(ChatPage), findsOneWidget);
  expect(
    tester.widget<ChatPage>(find.byType(ChatPage)).initialCharacter,
    isNull,
  );
  expect(find.text('未选择角色'), findsOneWidget);
}

Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull, reason: '引导流程不应产生渲染或布局异常');
}

Future<void> _tapOnboarding(WidgetTester tester, Key key) async {
  final target = find.byKey(key);
  await tester.scrollUntilVisible(
    target,
    120,
    scrollable: find.descendant(
      of: find.byType(OnboardingPage),
      matching: find.byType(Scrollable),
    ),
  );
  await _tap(tester, target);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await _pumpUi(tester);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await _pumpUi(tester);
}

final class _DelayedCompletionRepository implements OnboardingRepository {
  _DelayedCompletionRepository(this.repository, this.ready);

  final MemoryOnboardingRepository repository;
  final Future<void> ready;

  @override
  Future<bool> hasCompleted() async {
    await ready;
    return repository.hasCompleted();
  }

  @override
  Future<void> markCompleted() => repository.markCompleted();
}

final class _EmptyGlobalVariables extends Fake
    implements GlobalVariableRepository {
  @override
  Future<VariableSnapshot> load() async =>
      VariableSnapshot(revision: 0, values: const {});
}

final class _DisabledMemory extends Fake implements MemoryRepository {
  @override
  Future<MemorySettings> loadSettings() async => const MemorySettings();
}

final class _EmptyTables extends Fake implements TableRepository {
  @override
  Future<List<TableDocument>> listTables(String sessionId) async => const [];

  @override
  Stream<TableChangeEvent> watchChanges(String sessionId, {String? tableId}) =>
      const Stream.empty();
}

final class _EmptyRules extends Fake implements RuleRepository {
  @override
  Future<StoredRulePack?> loadPack(String sessionId) async => null;

  @override
  Stream<StoredRulePack> watchChanges(String sessionId) => const Stream.empty();
}
