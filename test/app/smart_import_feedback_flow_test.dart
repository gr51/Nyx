// 验证真实工坊导入结果的反馈、查看与重试导航，保持已有会话和已保存数据不变。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/app.dart';
import 'package:nyx/app/routes.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/domain/repositories/background_image_repository.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/presentation/pages/workshop_resources_page.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/repositories/read_only_character_catalog.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';
import 'package:nyx/features/library/presentation/widgets/library_content.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_preview.dart';
import 'package:nyx/features/smart_import/presentation/view_models/smart_import_view_model.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_sheet.dart';
import 'package:nyx/features/stories/domain/models/chat_bookmark.dart';
import 'package:nyx/features/stories/domain/models/chat_history_organization.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_bookmark_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_history_repository.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_header.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_session_status.dart';
import 'package:nyx/features/studio/presentation/pages/studio_page.dart';

import '../support/inline_regex_matcher.dart';
import '../support/memory_chat_generation_repository.dart';
import '../support/memory_chat_session_repository.dart';
import '../support/memory_character_repository.dart';
import '../support/memory_model_connection_repository.dart';
import '../support/memory_onboarding_repository.dart';
import '../support/memory_persona_repository.dart';
import '../support/memory_plugin_package_repository.dart';
import '../support/memory_resource_catalog_repository.dart';

const _currentCharacter = CharacterCard(
  id: 'feedback-current-character',
  name: '当前合成角色',
  description: '已有会话的角色。',
  tags: [],
  openingMessage: '已有会话的问候。',
  format: CharacterCardFormat.v3,
  source: TestCharacterSource.imported,
);
const _importedCharacter = CharacterCard(
  id: 'feedback-imported-character',
  name: '新导入合成角色',
  description: '查看导入结果不应选用这个角色。',
  tags: [],
  openingMessage: '新角色的问候。',
  format: CharacterCardFormat.v3,
  source: TestCharacterSource.imported,
);

void main() {
  for (final added in [true, false]) {
    testWidgets('${added ? '成功' : '重复'}角色结果先提示，查看后选择角色也不切换当前会话', (tester) async {
      final fixture = _ImportAppFixture();
      await fixture.launch(tester);
      await fixture.openStudio(tester);
      final originalStudio = tester.element(find.byType(StudioPage));
      final model = await fixture.openImport(tester);

      await _returnResult(tester, SmartImportResult(
        kind: SmartImportKind.character,
        addedCount: added ? 1 : 0,
        skippedCount: added ? 0 : 1,
        character: (card: _importedCharacter, added: added),
      ));

      _expectStudio(tester);
      expect(find.byType(LibraryPage), findsNothing);
      expect(find.byType(WorkshopResourcesPage), findsNothing);
      expect(find.text(added ? '角色卡已导入' : '角色卡已在角色库中'), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, '查看'), findsOneWidget);
      expect(find.text('重新导入'), findsNothing);
      _expectDisposed(model);
      fixture.expectUnchanged();

      await _tap(tester, find.widgetWithText(SnackBarAction, '查看'));

      expect(find.byType(LibraryPage), findsOneWidget);
      expect(_route(tester, find.byType(LibraryPage)), NyxRoutes.characters);
      expect(tester.widget<LibraryPage>(find.byType(LibraryPage)).repository, same(fixture.characters));
      fixture.expectUnchanged();

      // 实际点击角色，覆盖角色库 pop<CharacterCard> 的路由泛型和返回结果消费边界。
      final cardName = find.text(_importedCharacter.name);
      final libraryList = find.descendant(
        of: find.byType(LibraryContent),
        matching: find.byWidgetPredicate((widget) =>
          widget is CustomScrollView && widget.scrollDirection == Axis.vertical),
      );
      expect(libraryList, findsOneWidget);
      // 搜索框也有 Scrollable；只使用角色列表的纵向滚动组件。
      final libraryScroll = find.descendant(
        of: libraryList,
        matching: find.byWidgetPredicate((widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down),
      );
      expect(libraryScroll, findsOneWidget);
      await tester.scrollUntilVisible(
        cardName,
        160,
        scrollable: libraryScroll,
      );
      await _tap(tester, cardName);
      await _tap(tester, find.widgetWithText(FilledButton, '开始新对话'));

      expect(find.byType(LibraryPage), findsNothing);
      _expectStudio(tester);
      expect(tester.element(find.byType(StudioPage)), same(originalStudio));
      fixture.expectUnchanged();
      await _back(tester, find.byType(StudioPage));
      expect(find.byType(ChatPage), findsOneWidget);
      final header = find.descendant(
        of: find.byType(ChatPage),
        matching: find.byType(ChatHeader),
      );
      expect(header, findsOneWidget);
      expect(tester.widget<ChatHeader>(header).title, _currentCharacter.name);
      expect(find.text(_importedCharacter.name), findsNothing);
      fixture.expectUnchanged();
    });
  }

  for (final entry in [
    (kind: SmartImportKind.preset, resource: ResourceKind.preset, route: NyxRoutes.presets),
    (kind: SmartImportKind.worldbook, resource: ResourceKind.worldbook, route: NyxRoutes.lorebooks),
    (kind: SmartImportKind.regex, resource: ResourceKind.regex, route: NyxRoutes.regex),
    (kind: SmartImportKind.quickPhrase, resource: ResourceKind.quickPhrase, route: NyxRoutes.quickPhrases),
  ]) {
    testWidgets('${entry.kind.name}结果只在点击查看后打开对应资源库且不绑定当前会话', (tester) async {
      final fixture = _ImportAppFixture();
      await fixture.launch(tester);
      await fixture.openStudio(tester);
      await fixture.openImport(tester);
      final saved = fixture.resources.catalog.resources(entry.resource).last;
      await _returnResult(tester, SmartImportResult(
        kind: entry.kind,
        addedCount: 1,
        skippedCount: 0,
        resources: [(id: saved.id, kind: saved.kind)],
      ));

      _expectStudio(tester);
      expect(find.text('已导入 1 项'), findsOneWidget);
      expect(find.byType(WorkshopResourcesPage), findsNothing);
      fixture.expectUnchanged();

      await _tap(tester, find.widgetWithText(SnackBarAction, '查看'));

      final page = find.byType(WorkshopResourcesPage);
      expect(page, findsOneWidget);
      expect(_route(tester, page), entry.route);
      expect(tester.widget<WorkshopResourcesPage>(page).kind, entry.resource);
      expect(tester.widget<WorkshopResourcesPage>(page).repository, same(fixture.resources));
      expect(find.text(saved.name), findsOneWidget);
      fixture.expectUnchanged();
      await _back(tester, page);
      _expectStudio(tester);
      fixture.expectUnchanged();
    });
  }

  testWidgets('混合资源包查看进入工坊，提示前后均保留原有全局默认及会话资源', (tester) async {
    final fixture = _ImportAppFixture();
    await fixture.launch(tester);
    await fixture.openStudio(tester);
    final original = tester.element(find.byType(StudioPage));
    await fixture.openImport(tester);
    await _returnResult(tester, SmartImportResult(
      kind: SmartImportKind.resourceBundle,
      addedCount: 2,
      skippedCount: 1,
      resources: const [
        (id: 'new-worldbook', kind: ResourceKind.worldbook),
        (id: 'new-regex', kind: ResourceKind.regex),
      ],
    ));

    _expectStudio(tester);
    expect(tester.element(find.byType(StudioPage)), same(original));
    expect(find.text('已导入 2 项，跳过 1 项重复资源'), findsOneWidget);
    fixture.expectUnchanged();
    await _tap(tester, find.widgetWithText(SnackBarAction, '查看'));

    _expectStudio(tester);
    expect(tester.element(find.byType(StudioPage)), isNot(same(original)));
    expect(find.byType(StudioPage, skipOffstage: false), findsNWidgets(2));
    expect(find.byType(LibraryPage), findsNothing);
    expect(find.byType(WorkshopResourcesPage), findsNothing);
    fixture.expectUnchanged();
    await _back(tester, find.byType(StudioPage));
    expect(tester.element(find.byType(StudioPage)), same(original));
    fixture.expectUnchanged();
  });

  for (final added in [true, false]) {
    testWidgets('${added ? '成功' : '重复'}短反馈到期消失也不自动导航或选用资源', (tester) async {
      final fixture = _ImportAppFixture();
      await fixture.launch(tester);
      await fixture.openStudio(tester);
      final original = tester.element(find.byType(StudioPage));
      final model = await fixture.openImport(tester);
      await _returnResult(tester, SmartImportResult(
        kind: SmartImportKind.preset,
        addedCount: added ? 1 : 0,
        skippedCount: added ? 0 : 1,
        resources: const [(id: 'new-preset', kind: ResourceKind.preset)],
      ));

      expect(find.text(added ? '已导入 1 项' : '所选资源已存在'), findsOneWidget);
      final feedback = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(feedback.persist, isFalse);
      expect(feedback.showCloseIcon, isFalse);
      _expectDisposed(model);
      fixture.expectUnchanged();
      await tester.pump(feedback.duration);
      await _pumpUi(tester);

      expect(find.byType(SnackBar), findsNothing);
      _expectStudio(tester);
      expect(tester.element(find.byType(StudioPage)), same(original));
      expect(find.byType(WorkshopResourcesPage), findsNothing);
      expect(find.byType(LibraryPage), findsNothing);
      fixture.expectUnchanged();
    });
  }

  testWidgets('部分失败反馈可关闭且不重新导入、不导航或改变已保存状态', (tester) async {
    final fixture = _ImportAppFixture();
    await fixture.launch(tester);
    await fixture.openStudio(tester);
    final original = tester.element(find.byType(StudioPage));
    final model = await fixture.openImport(tester);
    await _returnResult(tester, SmartImportResult(
      kind: SmartImportKind.character,
      addedCount: 1,
      skippedCount: 0,
      character: (card: _importedCharacter, added: true),
      worldbookLost: true,
      regexLost: true,
    ));

    final snack = find.byType(SnackBar);
    final feedback = tester.widget<SnackBar>(snack);
    expect(feedback.persist, isTrue);
    expect(feedback.showCloseIcon, isTrue);
    _expectDisposed(model);
    await tester.pump(feedback.duration * 2);
    await _pumpUi(tester);
    expect(snack, findsOneWidget);
    expect(find.text('角色卡已导入，世界书、正则未能完整导入'), findsOneWidget);
    fixture.expectUnchanged();

    final close = find.descendant(
      of: snack,
      matching: find.byTooltip(
        MaterialLocalizations.of(tester.element(snack)).closeButtonTooltip,
      ),
    );
    await _tap(tester, close);

    expect(snack, findsNothing);
    expect(find.byType(SmartImportSheet), findsNothing);
    expect(find.byType(LibraryPage), findsNothing);
    expect(find.byType(WorkshopResourcesPage), findsNothing);
    _expectStudio(tester);
    expect(tester.element(find.byType(StudioPage)), same(original));
    fixture.expectUnchanged();
  });

  testWidgets('取消返回 null 静默关闭并释放模型，下次可重新打开', (tester) async {
    final fixture = _ImportAppFixture();
    await fixture.launch(tester);
    await fixture.openStudio(tester);
    final original = tester.element(find.byType(StudioPage));
    final model = await fixture.openImport(tester);

    await _tap(tester, find.descendant(
      of: find.byType(SmartImportSheet), matching: find.text('取消')));

    expect(find.byType(SmartImportSheet), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    _expectStudio(tester);
    expect(tester.element(find.byType(StudioPage)), same(original));
    _expectDisposed(model);
    fixture.expectUnchanged();
    final next = await fixture.openImport(tester);
    expect(next, isNot(same(model)));
    await _returnResult(tester, null);
    expect(find.byType(SnackBar), findsNothing);
    _expectDisposed(next);
    fixture.expectUnchanged();
  });

  for (final missing in [
    (worldbook: true, regex: false, text: '世界书'),
    (worldbook: false, regex: true, text: '正则'),
    (worldbook: true, regex: true, text: '世界书、正则'),
  ]) {
    testWidgets('${missing.text}部分失败只重新开空 sheet，不重新提交已保存数据', (tester) async {
      final fixture = _ImportAppFixture();
      await fixture.launch(tester);
      await fixture.openStudio(tester);
      final old = await fixture.openImport(tester);
      await _returnResult(tester, SmartImportResult(
        kind: SmartImportKind.character,
        addedCount: 1,
        skippedCount: 0,
        character: (card: _importedCharacter, added: true),
        worldbookLost: missing.worldbook,
        regexLost: missing.regex,
      ));

      expect(find.text('角色卡已导入，${missing.text}未能完整导入'), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, '查看'), findsNothing);
      expect(find.widgetWithText(SnackBarAction, '重新导入'), findsOneWidget);
      final feedback = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(feedback.persist, isTrue);
      expect(feedback.showCloseIcon, isTrue);
      await tester.pump(feedback.duration * 2);
      await _pumpUi(tester);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('角色卡已导入，${missing.text}未能完整导入'), findsOneWidget);
      _expectStudio(tester);
      _expectDisposed(old);
      fixture.expectUnchanged();
      await _tap(tester, find.widgetWithText(SnackBarAction, '重新导入'));

      final sheet = find.byType(SmartImportSheet);
      expect(sheet, findsOneWidget);
      final next = tester.widget<SmartImportSheet>(sheet).viewModel;
      expect(next, isNot(same(old)));
      expect(next.phase, SmartImportPhase.idle);
      expect(next.preview, isNull);
      expect(next.result, isNull);
      expect(next.busy, isFalse);
      expect(tester.widget<FilledButton>(find.byKey(const Key('smart-import-confirm'))).onPressed, isNull);
      expect(find.byType(LibraryPage), findsNothing);
      expect(find.byType(WorkshopResourcesPage), findsNothing);
      fixture.expectUnchanged();

      // 使用已销毁模型的无平台确认入口模拟迟到调用，不能重写已保存的角色或资源。
      final confirmed = await old.confirm();
      await _pumpUi(tester);
      expect(confirmed, isFalse);
      expect(next.phase, SmartImportPhase.idle);
      fixture.expectUnchanged();
      await _returnResult(tester, null);
      expect(find.byType(SnackBar), findsNothing);
      _expectDisposed(next);
      fixture.expectUnchanged();
    });
  }
}

final class _ImportAppFixture {
  final characters = MemoryCharacterRepository();
  final resources = MemoryResourceCatalogRepository(ResourceCatalogSnapshot(
    revision: 1,
    defaultPresetId: 'old-preset',
    presets: [_preset('old', revision: 1)],
    worldbooks: [Worldbook(id: 'old-worldbook', name: '已有世界书', entries: [], revision: 1)],
    regexRules: [RegexRule(id: 'old-regex', name: '已有正则', pattern: '旧', replacement: '原', revision: 1)],
    quickPhrases: const [QuickPhrase(id: 'old-phrase', name: '已有短语', actionName: '已有', text: '已有正文', revision: 1)],
  ));
  final sessions = MemoryChatSessionRepository();
  final generation = MemoryChatGenerationRepository();
  final backgrounds = _MemoryBackgrounds();
  final plugins = MemoryPluginPackageRepository();
  final pluginStates = _MemoryPluginStates();
  final history = _MemoryHistory();
  final bookmarks = _MemoryBookmarks();
  late ChatViewModel chat;
  late ResourceCatalogSnapshot _savedCatalog;
  late ChatSessionSnapshot _savedSession;
  late int _characterWrites;
  late int _resourceWrites;
  late int _sessionWrites;

  Future<void> launch(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(440, 900);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await generation.dispose();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    });

    characters.cards[_currentCharacter.id] = _currentCharacter;
    // 模拟 sheet 已完成的保存；只接收确认结果，不在接线测试中解析文件或调用 picker。
    await characters.saveImport(CharacterImportDraft(
      card: _importedCharacter, sourceDocument: Uint8List.fromList([123, 125])));
    await resources.append([
      _preset('new'),
      Worldbook(id: 'new-worldbook', name: '新合成世界书', entries: []),
      RegexRule(id: 'new-regex', name: '新合成正则', pattern: '新', replacement: '合成'),
      const QuickPhrase(id: 'new-phrase', name: '新合成短语', actionName: '合成', text: '合成短语正文'),
    ], expectedRevision: resources.catalog.revision);
    final selection = ChatResourceSelection(
      presetMode: ChatPresetMode.selected,
      presetId: 'old-preset',
      characterWorldbookId: 'old-worldbook',
      worldbookIds: const ['old-worldbook'],
      regexRuleIds: const ['old-regex'],
      quickPhraseIds: const ['old-phrase'],
    );
    sessions.records['session-import-feedback'] = ChatSessionSnapshot(
      id: 'session-import-feedback',
      character: _currentCharacter,
      opening: _currentCharacter.openingMessage,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      revision: 3,
      turns: const [],
      draft: '导入前未发送的合成草稿',
      resources: selection,
    );
    await tester.pumpWidget(NyxApp(
      onboardingRepository: MemoryOnboardingRepository(completed: true),
      characterRepository: characters,
      testCharacterCatalog: _EmptyCharacterCatalog(),
      modelConnectionRepository: MemoryModelConnectionRepository(),
      chatGenerationRepository: generation,
      chatSessionRepository: sessions,
      resourceRepository: resources,
      personaRepository: MemoryPersonaRepository(),
      regexMatcher: InlineRegexMatcher(),
      backgroundImageRepository: backgrounds,
      pluginPackageRepository: plugins,
      pluginStateRepository: pluginStates,
      historyRepository: history,
      bookmarkRepository: bookmarks,
      transferRepository: null,
      transcriptExporter: null,
    ));
    // 引导完成后才挂载 ChatPage，聊天仓库加载完后才有 ready 状态组件。
    // 等待可观测边界，不能用固定三次 pump 推断这些异步链已经完成。
    chat = await _waitForReadyChat(tester);
    await chat.ready;
    expect(chat.sessions.map((session) => session.id), contains('session-import-feedback'),
      reason: '应先加载已保存的会话，再建立导入前的状态基线');
    chat.openSession('session-import-feedback');
    await chat.flush();
    await _pumpUi(tester);
    _savedCatalog = resources.catalog;
    _savedSession = chat.currentSession!.snapshot();
    _characterWrites = characters.saveAttempts;
    _resourceWrites = resources.saves;
    _sessionWrites = sessions.saveAttempts;
    expectUnchanged();
  }

  Future<ChatViewModel> _waitForReadyChat(WidgetTester tester) async {
    const maxFrames = 100;
    final page = find.byType(ChatPage);
    final status = find.descendant(
      of: page,
      matching: find.byType(ChatSessionStatus),
    );
    for (var frame = 1; frame <= maxFrames; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull,
        reason: '等待聊天 ready 第 $frame/$maxFrames 帧不应有框架异常；'
            '${_startupDiagnostics(tester)}');
      final mountedStatuses = tester.widgetList<ChatSessionStatus>(status).toList();
      if (page.evaluate().length != 1 || mountedStatuses.length != 1) continue;
      final model = mountedStatuses.single.model;
      if (!model.loading && !model.loadFailed) return model;
    }
    fail('在 $maxFrames 帧内未等到唯一且已加载的聊天状态组件；'
        '${_startupDiagnostics(tester)}');
  }

  String _startupDiagnostics(WidgetTester tester) {
    final statuses = tester.widgetList<ChatSessionStatus>(
      find.descendant(
        of: find.byType(ChatPage),
        matching: find.byType(ChatSessionStatus),
      ),
    ).toList();
    final modelStates = statuses.map((status) =>
      'loading=${status.model.loading}, loadFailed=${status.model.loadFailed}');
    final visibleText = tester.widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
        .where((text) => text.isNotEmpty)
        .take(16)
        .join(' | ');
    return 'ChatPage=${find.byType(ChatPage).evaluate().length}, '
        'ChatSessionStatus=${statuses.length}, models=[${modelStates.join('; ')}], '
        '会话读取次数=${sessions.loadAttempts}, '
        'hasScheduledFrame=${tester.binding.hasScheduledFrame}, '
        '可见文案=[$visibleText]';
  }

  Future<void> openStudio(WidgetTester tester) async {
    unawaited(Navigator.of(tester.element(find.byType(ChatPage)))
        .pushNamed<void>(NyxRoutes.studio));
    await _pumpUi(tester);
    _expectStudio(tester);
  }

  Future<SmartImportViewModel> openImport(WidgetTester tester) async {
    await _tap(tester, find.descendant(
      of: find.byType(StudioPage), matching: find.widgetWithText(TextButton, '+ 导入')));
    final sheet = find.byType(SmartImportSheet);
    expect(sheet, findsOneWidget);
    final model = tester.widget<SmartImportSheet>(sheet).viewModel;
    expect(model.phase, SmartImportPhase.idle);
    expect(model.preview, isNull);
    expect(model.result, isNull);
    expectUnchanged();
    return model;
  }

  void expectUnchanged() {
    expect(chat.sessionId, _savedSession.id);
    expect(chat.character?.id, _currentCharacter.id);
    expect(chat.draft, _savedSession.draft);
    expect(chat.currentSession!.resources, _savedSession.resources);
    expect(chat.currentSession!.revision, _savedSession.revision);
    expect(chat.sessions, hasLength(1));
    expect(sessions.records.keys, [_savedSession.id]);
    expect(sessions.records[_savedSession.id]!.character.id, _currentCharacter.id);
    expect(sessions.records[_savedSession.id]!.resources, _savedSession.resources);
    expect(sessions.saveAttempts, _sessionWrites);
    expect(characters.cards.keys, [_currentCharacter.id, _importedCharacter.id]);
    expect(characters.cards[_importedCharacter.id], same(_importedCharacter));
    expect(characters.saveAttempts, _characterWrites);
    expect(resources.catalog, same(_savedCatalog));
    expect(resources.catalog.defaultPresetId, 'old-preset');
    expect(resources.saves, _resourceWrites);
    expect(generation.calls, isEmpty);
    expect(backgrounds.picks, 0);
    expect(backgrounds.imageLoads, 0);
    expect(backgrounds.saves, 0);
    expect(plugins.previews, 0);
    expect(plugins.confirms, 0);
    expect(pluginStates.writes, 0);
    expect(history.saves, 0);
    expect(bookmarks.saves, 0);
  }
}

Preset _preset(String prefix, {int revision = 0}) => Preset(
  id: '$prefix-preset',
  name: '$prefix 合成预设',
  prompts: const [PresetPrompt(id: 'history', name: '合成历史', slot: PresetSlot.history)],
  revision: revision,
);

Future<void> _returnResult(WidgetTester tester, SmartImportResult? result) async {
  final sheet = find.byType(SmartImportSheet);
  expect(sheet, findsOneWidget);
  Navigator.of(tester.element(sheet)).pop<SmartImportResult>(result);
  await _pumpUi(tester);
  expect(find.byType(SmartImportSheet), findsNothing);
}

void _expectDisposed(SmartImportViewModel model) {
  void listener() {}
  expect(() => model.addListener(listener), throwsFlutterError,
    reason: '应用应在导入路由返回时释放模型，阻止迟到操作影响新 sheet');
}

String? _route(WidgetTester tester, Finder page) =>
    ModalRoute.of(tester.element(page))!.settings.name;

void _expectStudio(WidgetTester tester) {
  expect(find.byType(StudioPage), findsOneWidget);
  expect(_route(tester, find.byType(StudioPage)), NyxRoutes.studio);
}

Future<void> _back(WidgetTester tester, Finder page) async {
  Navigator.of(tester.element(page)).pop();
  await _pumpUi(tester);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull, reason: '导入反馈和路由返回不应产生布局或泛型异常');
}

final class _EmptyCharacterCatalog implements ReadOnlyCharacterCatalog {
  @override
  Future<List<CharacterCard>> load() async => [];
}

final class _MemoryBackgrounds implements BackgroundImageRepository {
  int picks = 0;
  int imageLoads = 0;
  int saves = 0;
  @override
  Future<BackgroundImageSelection> loadDefault() async => const BackgroundImageSelection.none();
  @override
  Future<void> saveDefault(BackgroundImageSelection selection) async { saves++; }
  @override
  Future<BackgroundImageRef?> pickImage() async { picks++; return null; }
  @override
  Future<Uint8List> loadImage(BackgroundImageRef asset) async {
    imageLoads++;
    return Uint8List(0);
  }
}

final class _MemoryHistory implements ChatHistoryRepository {
  ChatHistoryOrganization value = ChatHistoryOrganization();
  int saves = 0;
  @override
  Future<ChatHistoryOrganization> loadOrganization() async => value;
  @override
  Future<void> saveOrganization({required ChatHistoryOrganization expected, required ChatHistoryOrganization next}) async {
    saves++;
    value = next;
  }
}

final class _MemoryBookmarks implements ChatBookmarkRepository {
  int saves = 0;
  @override
  Future<List<ChatBookmark>> load(String sessionId) async => [];
  @override
  Future<List<ChatBookmark>> set(ChatBookmark bookmark, {required bool added}) async {
    saves++;
    return added ? [bookmark] : [];
  }
}

final class _MemoryPluginStates implements PluginSessionStateRepository {
  final values = <String, String>{};
  int writes = 0;
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async => Map.of(values);
  @override
  Future<String?> get(PluginStateScope scope, String key) async => values[key];
  @override
  Future<void> set(PluginStateScope scope, String key, String value, {required bool Function() isCurrent}) async {
    writes++;
    if (isCurrent()) values[key] = value;
  }
}
