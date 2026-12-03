// 验证深浅主题窄屏大字下长名称插件卸载确认可滚动，且取消不会删除插件。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/plugins/domain/models/plugin_manifest.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';

import '../../../../support/memory_plugin_package_repository.dart';

void main() {
  for (final theme in [NyxTheme.paperInk, NyxTheme.darkStar]) {
    testWidgets('${theme.name}：窄屏大字长插件名卸载可取消并显式确认', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 480);
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
        tester.view.resetViewPadding();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      final manifest = PluginManifest(
        schemaVersion: 1,
        abiVersion: 1,
        id: samplePluginManifest.id,
        name: List.filled(8, '长名称原生插件').join(),
        version: samplePluginManifest.version,
        entry: samplePluginManifest.entry,
        capabilities: samplePluginManifest.capabilities,
      );
      final installation = PluginInstallation(
        manifest: manifest,
        digest: samplePluginDigest,
        installedAt: DateTime.utc(2026),
        grantedCapabilities: manifest.capabilities,
      );
      final repository = MemoryPluginPackageRepository()
        ..installed.add(installation);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNyxTheme(theme),
          home: PluginsPage(repository: repository, picker: () async => null),
        ),
      );
      await tester.pumpAndSettle();
      final uninstall = find.text('卸载');
      await tester.scrollUntilVisible(
        uninstall,
        180,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(uninstall);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('取消'));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(repository.removals, 0);
      expect(repository.installed.single, same(installation));
      await tester.tap(uninstall);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('确认卸载'));
      await tester.tap(find.text('确认卸载'));
      await tester.pumpAndSettle();
      expect(repository.removals, 1);
      expect(repository.installed, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
