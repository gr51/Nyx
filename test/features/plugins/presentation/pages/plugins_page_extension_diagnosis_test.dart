// 验证工坊扩展检查入口只调用可选回调，不触发插件选择、安装或权限确认。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';

import '../../../../support/memory_plugin_package_repository.dart';
import '../../../../support/st_extension_diagnosis_fixture.dart';

void main() {
  testWidgets('有回调时检查入口可访问，点击只调用检查回调', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final repository = MemoryPluginPackageRepository()
        ..installed.add(samplePluginInstallation());
      final installedBefore = List.of(repository.installed);
      var diagnoses = 0;
      var picks = 0;
      await pumpExtensionDiagnosisApp(
        tester,
        PluginsPage(
          repository: repository,
          picker: () async {
            picks++;
            return null;
          },
          onDiagnoseExtension: () => diagnoses++,
        ),
      );
      expect(diagnoses, 0);
      final entry = find.byTooltip('检查 ST 扩展');
      expect(entry, findsOneWidget);
      expect(
        tester.getSemantics(entry),
        isSemantics(
          label: '',
          tooltip: '检查 ST 扩展',
          isButton: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );

      await tester.tap(entry);
      await tester.pumpAndSettle();

      expect(diagnoses, 1);
      expect(picks, 0);
      expect(repository.previews, 0);
      expect(repository.confirms, 0);
      expect(repository.removals, 0);
      expect(repository.lastGrants, isNull);
      expect(repository.installed, orderedEquals(installedBefore));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('所需权限'), findsNothing);
      expect(find.text('同意权限并安装'), findsNothing);
      expect(find.text('本地插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('没有检查回调时不显示检查入口，原有安装入口仍可见', (tester) async {
    final repository = MemoryPluginPackageRepository();
    var picks = 0;
    await pumpExtensionDiagnosisApp(
      tester,
      PluginsPage(
        repository: repository,
        picker: () async {
          picks++;
          return null;
        },
      ),
    );

    expect(find.byTooltip('检查 ST 扩展'), findsNothing);
    expect(find.byIcon(Icons.fact_check_outlined), findsNothing);
    expect(find.text('安装 .tpg'), findsOneWidget);
    expect(find.text('暂无插件'), findsOneWidget);
    expect(picks, 0);
    expect(repository.previews, 0);
    expect(repository.confirms, 0);
    expect(repository.lastGrants, isNull);
  });
}
