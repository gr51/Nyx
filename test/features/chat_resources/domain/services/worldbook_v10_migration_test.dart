// 回归历史世界书迁移后的执行和时序，以及新归档策略不参与预算、递归与计时。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';

import '../../data/services/resource_catalog_migration_fixture.dart';
import '../../data/services/worldbook_migration_fixture.dart';

void main() {
  for (final version in [6, 7, 8, 9]) {
    test('v$version 迁移前后关键词、位置、粘滞、冷却与延迟一致', () {
      final old = ResourceCatalogMapper.decode(
        utf8.encode(jsonEncode(syntheticMixedLegacyCatalog(version))),
      );
      final upgraded = ResourceCatalogMapper.decode(ResourceCatalogMapper.encode(old));
      for (final catalog in [old, upgraded]) {
        final book = catalog.worldbooks.single;
        expect(book.source, isNull);
        expect(book.entries.single.runtimeSupported, isTrue);
        expect(book.entries.single.compatibility, const WorldbookEntryCompatibility.none());
        final early = evaluateWorldbooks(books: [book], messages: ['塔'], messageCount: 0);
        expect(early.lore.before, version < 7 ? ['合成钟楼'] : isEmpty);
        final active = evaluateWorldbooks(books: [book], messages: ['塔'], messageCount: 1);
        expect(active.lore.before, ['合成钟楼']);
        expect(active.lore.after, isEmpty);
        final next = evaluateWorldbooks(
          books: [book], messages: ['无关键词'], messageCount: 2, timing: active.timing,
        );
        expect(next.lore.before, version < 7 ? isEmpty : ['合成钟楼']);
        final cooling = evaluateWorldbooks(
          books: [book], messages: ['塔'], messageCount: 3, timing: next.timing,
        );
        expect(cooling.lore.before, version < 7 ? ['合成钟楼'] : isEmpty);
        if (version >= 7) {
          expect(cooling.timing.effects.single.cooldownUntil, 6);
        }
        final expired = evaluateWorldbooks(
          books: [book], messages: ['塔'], messageCount: 6, timing: cooling.timing,
        );
        expect(expired.lore.before, ['合成钟楼']);
      }
    });
  }

  test('备份恢复后不支持策略不占预算、计时、递归或触发回调', () {
    final original = syntheticMigrationWorldbook().withRevision(1);
    final restored = ResourceBundleMapper.decode(ResourceBundleMapper.encode(
      ResourceCatalogSnapshot(revision: 1, worldbooks: [original]),
    )).worldbooks.single;
    for (final book in [original, restored]) {
      expect(book.entries.where((entry) => entry.runtimeSupported).length, 4);
      expect(book.entries.map((entry) => entry.compatibility.position), [
        null, WorldbookExternalPosition.beforeAuthorNote,
        WorldbookExternalPosition.afterAuthorNote, WorldbookExternalPosition.outlet,
        WorldbookExternalPosition.unknown, null,
      ]);
      final unsupported = book.entries.where((entry) => !entry.runtimeSupported);
      final oldEffects = WorldbookTimingState([
        for (final entry in unsupported)
          WorldbookTimedEffect(
            bookId: book.id, entryId: entry.id, revision: book.revision,
            activatedAt: 0, stickyUntil: 99, cooldownUntil: 100,
          ),
      ]);
      final callbacks = <String>[];
      final result = evaluateWorldbooks(
        books: [book], messages: const [], messageCount: 1,
        timing: oldEffects,
        settings: WorldbookScanSettings(
          budget: '仅归档作者注释前'.length + '仅归档作者注释后'.length + '合成可执行'.length + 16,
        ),
        onActivated: (entry, text) => callbacks.add(entry.id),
      );
      expect(result.lore.before, ['合成可执行']);
      expect(result.lore.beforeAuthorNote, ['仅归档作者注释前']);
      expect(result.lore.afterAuthorNote, ['仅归档作者注释后']);
      expect(result.lore.after, isEmpty);
      expect(result.lore.atDepth, isEmpty);
      expect(result.lore.examplesTop, isEmpty);
      expect(result.lore.examplesBottom, isEmpty);
      expect(callbacks, containsAll([
        book.entries[0].id,
        book.entries[1].id,
        book.entries[2].id,
      ]));
      // The fourth supported entry has a character filter; no character is
      // selected here, so it must not leak into the active lore.
      expect(book.entries[5].compatibility.characterFilterRule, isNotNull);
      expect(callbacks, hasLength(3));
      expect(result.timing.effects.map((e) => e.entryId), contains(book.entries.first.id));
      expect(
        result.timing.effects.singleWhere((e) => e.entryId == book.entries.first.id).stickyUntil,
        3,
      );
      final archiveOnly = book.copyWith(entries: unsupported.toList());
      final skipped = evaluateWorldbooks(
        books: [archiveOnly], messages: ['塔'], timing: oldEffects, messageCount: 1,
        settings: const WorldbookScanSettings(budget: 1),
      );
      expect(skipped.lore.isEmpty, isTrue);
      expect(skipped.timing.effects, isEmpty);
    }
  });

  test('未知命名位置经备份往返仍不执行、不占用分组预算或计时', () {
    final sourceDocument = {
      'futureWrapper': null,
      'entries': {
        'unknown-slot': {
          'key': <String>[],
          'content': '这段超长文本不得占预算',
          'constant': true,
          'position': 'future_custom_position',
          'order': 999,
          'group': 'shared',
          'groupOverride': true,
          'sticky': 20,
          'future': null,
        },
        'supported-slot': {
          'key': <String>[],
          'content': 'ok',
          'constant': true,
          'position': 0,
          'order': 1,
          'group': 'shared',
          'sticky': 2,
        },
      },
    };
    var nextId = 0;
    final original = importStWorldbook(
      utf8.encode(jsonEncode(sourceDocument)),
      name: '合成位置',
      newId: () => 'position-${++nextId}',
    ).withRevision(1);
    final restored = ResourceBundleMapper.decode(ResourceBundleMapper.encode(
      ResourceCatalogSnapshot(revision: 1, worldbooks: [original]),
    )).worldbooks.single;

    for (final book in [original, restored]) {
      expect(book.entries.first.compatibility.position, WorldbookExternalPosition.unknown);
      expect(book.entries.first.runtimeSupported, isFalse);
      expect(exportStWorldbookDocument(book), sourceDocument);
      final unknown = book.entries.first;
      final supported = book.entries.last;
      final oldTiming = WorldbookTimingState([
        WorldbookTimedEffect(
          bookId: book.id,
          entryId: unknown.id,
          revision: book.revision,
          activatedAt: 0,
          stickyUntil: 99,
          cooldownUntil: 100,
        ),
      ]);
      final activated = <String>[];
      final result = evaluateWorldbooks(
        books: [book],
        messages: const [],
        messageCount: 1,
        timing: oldTiming,
        settings: const WorldbookScanSettings(budget: 3),
        onActivated: (entry, text) => activated.add(entry.id),
      );
      expect(result.lore.before, ['ok']);
      expect(activated, [supported.id]);
      expect(
        result.timing.effects.map((effect) => effect.entryId).toList(),
        [supported.id],
      );
    }
  });
}
