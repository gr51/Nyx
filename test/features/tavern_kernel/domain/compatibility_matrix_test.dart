// 验证酒馆兼容矩阵、第三方许可清单及原生与兼容往返快照一致性比对逻辑。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_runtime_mode.dart';
import 'package:nyx/features/tavern_kernel/domain/models/compatibility_matrix.dart';

void main() {
  group('knownCompatibilityMatrix', () {
    test('覆盖目标酒馆生态条目与 Nyx 原生核心通过项', () {
      CompatibilityMatrixEntry findByName(String name) =>
          knownCompatibilityMatrix.firstWhere((e) => e.name == name);

      final st = findByName('SillyTavern');
      expect(st.version, '1.19.1');
      expect(st.runtimeMode, ChatRuntimeMode.compatibility);

      final jsr = findByName('JS-Slash-Runner');
      expect(jsr.version, '4.12.2');
      expect(jsr.runtimeMode, ChatRuntimeMode.compatibility);

      final mvu = findByName('MagVarUpdate');
      expect(mvu.runtimeMode, ChatRuntimeMode.compatibility);

      final shujuku = findByName('shujuku@naiv1.3.7');
      expect(shujuku.runtimeMode, ChatRuntimeMode.compatibility);
      expect(
        shujuku.status,
        anyOf(CompatibilityStatus.untested, CompatibilityStatus.partial),
      );

      final nvwa = findByName('NVWA');
      expect(nvwa.runtimeMode, ChatRuntimeMode.compatibility);
      expect(nvwa.status, CompatibilityStatus.untested);

      for (final nativeName in [
        'Nyx Native SQLite',
        'Nyx Native Rules',
        'Nyx Native Slots',
      ]) {
        final entry = findByName(nativeName);
        expect(entry.runtimeMode, ChatRuntimeMode.native);
        expect(entry.status, CompatibilityStatus.passed);
      }
    });
  });

  group('knownLicenseInventory', () {
    test('区分默认 APK 内置依赖与不随包分发的外部酒馆生态引用', () {
      expect(knownLicenseInventory, isNotEmpty);
      for (final item in knownLicenseInventory) {
        expect(item.component, isNotEmpty);
        expect(item.license, isNotEmpty);
        expect(item.version, isNotEmpty);
        expect(item.sourceUrl, startsWith('https://'));
      }

      final externalNames = {
        'SillyTavern',
        'JS-Slash-Runner',
        'MagVarUpdate',
        'shujuku',
        'NVWA',
      };
      for (final name in externalNames) {
        final entry = knownLicenseInventory.firstWhere(
          (e) => e.component == name,
        );
        expect(entry.includedInDefaultApk, isFalse);
      }

      final sqflite = knownLicenseInventory.firstWhere(
        (e) => e.component == 'sqflite',
      );
      expect(sqflite.includedInDefaultApk, isTrue);
    });
  });

  group('CompatibilityBenchmarkReport.compareSnapshots', () {
    test('消息数、Swipe 索引、变量和表版本完全一致时通过，忽略 Map 键顺序', () {
      final native = CompatibilityRoundtripSnapshot(
        messageCount: 3,
        swipeIndices: [0, 2, 1],
        variables: {
          'chat': {
            'hp': 100,
            'inventory': ['sword', 'potion'],
          },
          'character': {'mood': 'calm'},
        },
        tableRevision: 5,
        runtimeMode: ChatRuntimeMode.native,
      );
      final compat = CompatibilityRoundtripSnapshot(
        messageCount: 3,
        swipeIndices: [0, 2, 1],
        variables: {
          'character': {'mood': 'calm'},
          'chat': {
            'inventory': ['sword', 'potion'],
            'hp': 100.0,
          },
        },
        tableRevision: 5,
        runtimeMode: ChatRuntimeMode.compatibility,
      );

      final report = CompatibilityBenchmarkReport.compareSnapshots(
        native,
        compat,
      );
      expect(report.passed, isTrue);
      expect(report.status, CompatibilityStatus.passed);
      expect(report.messageCountMatched, isTrue);
      expect(report.swipeIndexMatched, isTrue);
      expect(report.variableParityMatched, isTrue);
      expect(report.tableRevisionMatched, isTrue);
      expect(report.mismatches, isEmpty);
    });

    test('分别检测消息数、Swipe 索引、嵌套变量和表版本漂移', () {
      final native = CompatibilityRoundtripSnapshot(
        messageCount: 2,
        swipeIndices: [0, 1],
        variables: {
          'chat': {'gold': 50, 'flag': true},
        },
        tableRevision: 4,
      );
      final compat = CompatibilityRoundtripSnapshot(
        messageCount: 3,
        swipeIndices: [0, 2, 0],
        variables: {
          'chat': {'gold': 49, 'extra': 'x'},
        },
        tableRevision: 3,
      );

      final report = CompatibilityBenchmarkReport.compareSnapshots(
        native,
        compat,
      );
      final report2 = CompatibilityBenchmarkReport.compareSnapshots(
        native,
        compat,
      );
      expect(report.passed, isFalse);
      expect(report.status, CompatibilityStatus.failed);
      expect(report.messageCountMatched, isFalse);
      expect(report.swipeIndexMatched, isFalse);
      expect(report.variableParityMatched, isFalse);
      expect(report.tableRevisionMatched, isFalse);
      expect(report.mismatches, equals(report2.mismatches));
      expect(report.mismatches.length, greaterThanOrEqualTo(5));
    });
  });
}
