// 验证离线背景目录、预览降级、确认操作与异步刷新的一致性。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/domain/repositories/background_image_repository.dart';
import 'package:nyx/features/appearance/presentation/view_models/background_image_view_model.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';
import 'package:nyx/features/local_assets/presentation/pages/local_assets_page.dart';

final _asset = BackgroundImageRef('background-${'a' * 64}.png');
final _other = BackgroundImageRef('background-${'b' * 64}.png');
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

void main() {
  testWidgets('慢目录读取显示进度，失败重试后才显示真实空态', (tester) async {
    final pending = Completer<BackgroundImageCatalogSnapshot>();
    final repository = _CatalogRepository()..pendingCatalog = pending;
    await _launch(tester, repository);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('暂无背景图'), findsNothing);
    pending.completeError(
      const BackgroundImageException(BackgroundImageIssue.storage),
    );
    await tester.pumpAndSettle();
    expect(find.text('无法读取背景图'), findsOneWidget);
    repository.pendingCatalog = null;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('暂无背景图'), findsOneWidget);
    expect(repository.catalogReads, 2);
  });

  testWidgets('刷新替换目录并忽略先前尚未完成的目录快照', (tester) async {
    final pending = Completer<BackgroundImageCatalogSnapshot>();
    final repository = _CatalogRepository()..pendingCatalog = pending;
    await _launch(tester, repository);
    repository
      ..pendingCatalog = null
      ..assets = [_other];
    await tester.tap(find.byTooltip('刷新背景图'));
    await tester.pumpAndSettle();
    pending.complete(BackgroundImageCatalogSnapshot(assets: [_asset]));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(_asset)), findsNothing);
    expect(find.byKey(ValueKey(_other)), findsOneWidget);
    repository.assets = [];
    await tester.tap(find.byTooltip('刷新背景图'));
    await tester.pumpAndSettle();
    expect(find.text('暂无背景图'), findsOneWidget);
    expect(find.byKey(ValueKey(_other)), findsNothing);
  });

  for (final missing in [true, false]) {
    testWidgets('${missing ? '缺失文件' : '损坏图片'}降级可关闭，刷新恢复后可应用', (tester) async {
      final repository = _CatalogRepository()
        ..assets = [_asset]
        ..missing = missing
        ..bytes = Uint8List.fromList([0, 1, 2]);
      await _launch(tester, repository);
      await tester.pumpAndSettle();
      await tester.tap(find.text('背景图 1'));
      await tester.pumpAndSettle();
      expect(find.text('无法预览图片，请关闭后重试'), findsOneWidget);
      expect(_apply(tester).onPressed, isNull);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      repository
        ..missing = false
        ..bytes = _png;
      await tester.tap(find.byTooltip('刷新背景图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('背景图 1'));
      await _decode(tester);
      expect(_apply(tester).onPressed, isNotNull);
      await tester.tap(find.text('设为工坊默认'));
      await tester.pumpAndSettle();
      expect(repository.selection.asset, _asset);
      expect(find.text('工坊默认'), findsOneWidget);
      expect(repository.saves, 1);
    });
  }

  testWidgets('移除默认需要确认，取消不写入，失败保留选择并可重试', (tester) async {
    final repository = _CatalogRepository()
      ..assets = [_asset]
      ..selection = BackgroundImageSelection.image(_asset);
    await _launch(tester, repository);
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除工坊默认'));
    await tester.pumpAndSettle();
    expect(find.text('移除工坊默认？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(repository.saves, 0);
    repository.failSave = true;
    await _remove(tester);
    expect(find.text('无法更改工坊默认，请重试'), findsOneWidget);
    expect(repository.selection.asset, _asset);
    repository.failSave = false;
    await _remove(tester);
    expect(repository.selection.asset, isNull);
    expect(find.text('工坊默认'), findsNothing);
    expect(find.text('背景图 1'), findsOneWidget);
    await tester.tap(find.byTooltip('刷新背景图'));
    await tester.pumpAndSettle();
    expect(find.text('背景图 1'), findsOneWidget);
    expect(repository.assets, [_asset]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('确认期间默认值变化不会移除新选择', (tester) async {
    final repository = _CatalogRepository()
      ..assets = [_asset, _other]
      ..selection = BackgroundImageSelection.image(_asset);
    final controller = await _launch(tester, repository);
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除工坊默认'));
    await tester.pumpAndSettle();
    await controller.select(BackgroundImageSelection.image(_other));
    await tester.pump();
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    expect(repository.selection.asset, _other);
    expect(repository.saves, 1);
  });

  testWidgets('备份冻结使打开的预览失效且禁止应用', (tester) async {
    final repository = _CatalogRepository()..assets = [_asset];
    final controller = await _launch(tester, repository);
    await tester.pumpAndSettle();
    await tester.tap(find.text('背景图 1'));
    await _decode(tester);
    expect(_apply(tester).onPressed, isNotNull);
    controller.pauseForBackup();
    await tester.pumpAndSettle();
    expect(find.text('预览已失效，请重新打开'), findsOneWidget);
    expect(_apply(tester).onPressed, isNull);
    expect(repository.saves, 0);
    await controller.resumeAfterBackup();
    await tester.pumpAndSettle();
    expect(find.text('预览已失效，请重新打开'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('背景图 1'));
    await _decode(tester);
    expect(_apply(tester).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('慢预览读取时禁止应用，关闭后晚到的图片不修改默认值', (tester) async {
    final pending = Completer<Uint8List>();
    final repository = _CatalogRepository()
      ..assets = [_asset]
      ..pendingImage = pending;
    await _launch(tester, repository);
    await tester.pumpAndSettle();
    await tester.tap(find.text('背景图 1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(_apply(tester).onPressed, isNull);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    pending.complete(_png);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(repository.saves, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('截断目录与真实空态区分，刷新后清除截断提示', (tester) async {
    final repository = _CatalogRepository()..truncated = true;
    await _launch(tester, repository);
    await tester.pumpAndSettle();
    expect(find.text('仅显示部分背景图'), findsOneWidget);
    expect(find.text('未列出背景图'), findsOneWidget);
    expect(find.text('暂无背景图'), findsNothing);
    repository.truncated = false;
    await tester.tap(find.byTooltip('刷新背景图'));
    await tester.pumpAndSettle();
    expect(find.text('仅显示部分背景图'), findsNothing);
    expect(find.text('暂无背景图'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('默认读取失败可恢复，导入失败后仍可取消或成功导入', (tester) async {
    final repository = _CatalogRepository()..failDefault = true;
    await _launch(tester, repository);
    await tester.pumpAndSettle();
    expect(find.text('无法读取工坊默认'), findsOneWidget);
    repository.failDefault = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('无法读取工坊默认'), findsNothing);
    repository.failPick = true;
    await tester.tap(find.text('导入背景图'));
    await tester.pumpAndSettle();
    expect(find.text('请选择静态 PNG 或 JPEG 图片'), findsOneWidget);
    repository.failPick = false;
    await tester.tap(find.text('导入背景图'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    repository.picked = _asset;
    await tester.tap(find.text('导入背景图'));
    await _decode(tester);
    expect(find.text('背景预览'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('背景图 1'), findsOneWidget);
    expect(repository.saves, 0);
  });
}

FilledButton _apply(WidgetTester tester) => tester.widget<FilledButton>(
  find.widgetWithText(FilledButton, '设为工坊默认'),
);

Future<void> _remove(WidgetTester tester) async {
  await tester.tap(find.text('移除工坊默认'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('移除'));
  await tester.pumpAndSettle();
}

Future<void> _decode(WidgetTester tester) async {
  await tester.pumpAndSettle();
  // 图片解码由引擎完成，等待首帧后再验证可应用状态。
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<BackgroundImageViewModel> _launch(
  WidgetTester tester,
  _CatalogRepository repository,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  final controller = BackgroundImageViewModel(repository);
  addTearDown(controller.dispose);
  await controller.ready;
  await tester.pumpWidget(
    BackgroundImageScope(
      controller: controller,
      child: MaterialApp(home: LocalAssetsPage(onImport: () {})),
    ),
  );
  await tester.pump();
  expect(tester.takeException(), isNull);
  return controller;
}

final class _CatalogRepository implements BackgroundImageCatalog {
  List<BackgroundImageRef> assets = [];
  BackgroundImageSelection selection = const BackgroundImageSelection.none();
  Completer<BackgroundImageCatalogSnapshot>? pendingCatalog;
  Completer<Uint8List>? pendingImage;
  Uint8List bytes = _png;
  BackgroundImageRef? picked;
  bool missing = false;
  bool failSave = false;
  bool failDefault = false;
  bool failPick = false;
  bool truncated = false;
  int catalogReads = 0;
  int saves = 0;

  @override
  Future<BackgroundImageCatalogSnapshot> listImages() async {
    catalogReads++;
    return pendingCatalog?.future ??
        BackgroundImageCatalogSnapshot(
          assets: List.of(assets),
          truncated: truncated,
        );
  }

  @override
  Future<Uint8List> loadImage(BackgroundImageRef asset) async {
    if (missing) {
      throw const BackgroundImageException(BackgroundImageIssue.unavailable);
    }
    return pendingImage?.future ?? bytes;
  }

  @override
  Future<BackgroundImageSelection> loadDefault() async {
    if (failDefault) {
      throw const BackgroundImageException(BackgroundImageIssue.storage);
    }
    return selection;
  }

  @override
  Future<void> saveDefault(BackgroundImageSelection value) async {
    saves++;
    if (failSave) {
      throw const BackgroundImageException(BackgroundImageIssue.storage);
    }
    selection = value;
  }

  @override
  Future<BackgroundImageRef?> pickImage() async {
    if (failPick) {
      throw const BackgroundImageException(BackgroundImageIssue.invalidImage);
    }
    if (picked != null && !assets.contains(picked)) assets.add(picked!);
    return picked;
  }
}
