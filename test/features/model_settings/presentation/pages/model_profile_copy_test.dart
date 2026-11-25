// 验证全局工坊复制通过既有编辑器显式保存，取消草稿不写配置或改变目标。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_provider_page.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_routing_page.dart';

import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/model_settings_fixture.dart';

void main() {
  for (final routing in [false, true]) {
    for (final save in [false, true]) {
      testWidgets('工坊复制 ${routing ? '路由' : '供应商'} ${save ? '保存' : '取消'}', (
        tester,
      ) async {
        final original = modelConfigurationFixture(
          withGroup: true,
          currentTarget: const RoutingModelTarget('route-a'),
        );
        final repository = MemoryModelConnectionRepository()
          ..configuration = original;
        var notifications = 0;
        await pumpModelSettings(
          tester,
          repository,
          onChanged: (_) => notifications++,
        );
        await tester.tap(find.text(routing ? '路由' : '供应商'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip(routing ? '路由操作' : '供应商操作').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('复制为新项'));
        await tester.pumpAndSettle();

        final editor = routing
            ? find.byType(ModelRoutingPage)
            : find.byType(ModelProviderPage);
        expect(editor, findsOneWidget);
        expect(find.text(routing ? '复制为新路由' : '复制为新供应商'), findsOneWidget);
        final sourceName = routing
            ? original.groups.single.name
            : original.providers.first.name;
        expect(
          modelFieldText(tester, routing ? 'routing-name' : 'provider-name'),
          '$sourceName（副本）',
        );
        if (!routing) {
          expect(modelFieldText(tester, 'connection-api-key'), isEmpty);
          expect(
            modelFieldText(tester, 'connection-base-url'),
            original.providers.first.baseUrl,
          );
        }
        expect(repository.configuration, same(original));
        expect(repository.saveAttempts, 0);
        expect(repository.fetchAttempts, 0);
        expect(notifications, 0);

        if (save) {
          if (!routing) {
            await tester.enterText(
              find.byKey(const Key('connection-api-key')),
              'synthetic-copy-key',
            );
          }
          await tapModelControl(tester, 'model-editor-save');
          final saved = repository.configuration;
          expect(repository.saveAttempts, 1);
          expect(notifications, 1);
          expect(saved.currentTarget, original.currentTarget);
          if (routing) {
            expect(saved.groups.length, 2);
            expect(saved.groups[1].members, original.groups.single.members);
            expect(saved.groups[1].picked, original.groups.single.picked);
          } else {
            expect(saved.providers.length, 3);
            expect(saved.providers.last.apiKey, 'synthetic-copy-key');
            expect(
              saved.providers.last.modelIds,
              original.providers.first.modelIds,
            );
          }
          expect(editor, findsNothing);
          return;
        }

        await Navigator.of(tester.element(editor)).maybePop();
        await tester.pumpAndSettle();
        expect(find.text('放弃更改？'), findsOneWidget);
        await tester.tap(find.text('放弃更改'));
        await tester.pumpAndSettle();
        expect(editor, findsNothing);
        expect(repository.configuration, same(original));
        expect(repository.saveAttempts, 0);
        expect(repository.fetchAttempts, 0);
        expect(notifications, 0);
      });
    }
  }
}
