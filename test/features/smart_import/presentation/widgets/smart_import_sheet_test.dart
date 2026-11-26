// 验证真实智能导入的文件选择、预览、失败重试、专用入口及窄屏布局。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/data/services/character_resource_adopter.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_parser.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_resource_preparer.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_preview.dart';
import 'package:nyx/features/smart_import/presentation/view_models/smart_import_view_model.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_sheet.dart';

import '../../../../support/memory_character_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  late MemoryResourceCatalogRepository catalog;
  setUp(() => catalog = MemoryResourceCatalogRepository());

  SmartImportViewModel create({
    String source = '{"entries":{"0":{"key":["星"],"content":"合成条目"}}}',
    InspectSmartImport? inspect,
  }) {
    final model = SmartImportViewModel(
      pickFile: ({required extensions, required maxBytes}) async =>
          (name: '合成资源.json', bytes: Uint8List.fromList(source.codeUnits)),
      inspect: inspect ?? (file) async => parseSmartImport(file.bytes, fileName: file.name),
      prepareResources: (preview, current) async => prepareSmartImportResources(preview, current),
      characters: MemoryCharacterRepository(),
      catalog: catalog,
      adoptCharacter: CharacterResourceAdopter(catalog).adopt,
    );
    addTearDown(model.dispose);
    return model;
  }

  for (final size in [const Size(320, 640), const Size(360, 800)]) {
    testWidgets('窄屏大字选择后才显示预览并允许确认 $size', (tester) async {
      final model = create(source: '{"entries":{"0":{"key":["star"],"content":"entry"}}}');
      await _pump(tester, SmartImportSheet(viewModel: model), size: size, scale: 2);
      expect(find.text('智能导入'), findsOneWidget);
      expect(find.textContaining('尚未接入'), findsNothing);
      expect(tester.widget<FilledButton>(find.byKey(const Key('smart-import-confirm'))).onPressed, isNull);
      await _tap(tester, 'smart-import-pick');
      expect(find.text('世界书'), findsOneWidget);
      expect(find.text('合成资源.json'), findsOneWidget);
      expect(catalog.saves, 0);
      await _tap(tester, 'smart-import-confirm');
      expect(catalog.saves, 1);
      expect(catalog.catalog.worldbooks, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('保存失败保留预览，重试成功，不用正常保存提示占位', (tester) async {
    final model = create(source: '{"entries":{"0":{"key":["star"],"content":"entry"}}}');
    await _pump(tester, SmartImportSheet(viewModel: model));
    await _tap(tester, 'smart-import-pick');
    catalog.saveFailure = ResourceCatalogIssue.save;
    await _tap(tester, 'smart-import-confirm');
    expect(find.text('无法导入，预览已保留，请重试。'), findsOneWidget);
    expect(find.text('合成资源.json'), findsOneWidget);
    catalog.saveFailure = null;
    await _tap(tester, 'smart-import-confirm');
    expect(catalog.catalog.worldbooks, hasLength(1));
  });

  testWidgets('专用格式不显示确认导入，跳转回调不执行文件', (tester) async {
    final model = create(inspect: (_) async => SmartImportPreview(
      kind: SmartImportKind.plugin, fileName: '合成插件.zip'));
    SmartImportKind? destination;
    await _pump(tester, SmartImportSheet(viewModel: model,
      onOpenDedicated: (kind) => destination = kind));
    await _tap(tester, 'smart-import-pick');
    expect(find.byKey(const Key('smart-import-confirm')), findsNothing);
    await _tap(tester, 'smart-import-dedicated');
    expect(destination, SmartImportKind.plugin);
    expect(catalog.saves, 0);
  });

  testWidgets('读取期间关闭不可用，迟到结果仍需显式确认', (tester) async {
    final gate = Completer<SmartImportPreview>();
    final model = create(inspect: (_) => gate.future);
    var closed = 0;
    await _pump(tester, SmartImportSheet(viewModel: model, onClose: () => closed++));
    await tester.tap(find.byKey(const Key('smart-import-pick')));
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.close_rounded),
          )
          .onPressed,
      isNull,
    );
    expect(catalog.saves, 0);
    gate.complete(SmartImportPreview(kind: SmartImportKind.modelConfiguration, fileName: 'models.json'));
    await tester.pumpAndSettle();
    expect(closed, 0);
    expect(catalog.saves, 0);
  });
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _pump(WidgetTester tester, Widget child, {
  Size size = const Size(360, 800), double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
    body: TextButton(onPressed: () => showModalBottomSheet<SmartImportResult>(
      context: context, isScrollControlled: true,
      builder: (_) => child), child: const Text('打开'))))));
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}
