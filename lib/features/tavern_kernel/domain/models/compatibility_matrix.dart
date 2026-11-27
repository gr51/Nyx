// 定义酒馆兼容矩阵、第三方许可清单及原生与兼容往返快照一致性比对报告。
import 'package:nyx/features/stories/domain/models/chat_runtime_mode.dart';

enum CompatibilityStatus { passed, partial, failed, untested }

final class CompatibilityMatrixEntry {
  const CompatibilityMatrixEntry({
    required this.name,
    required this.category,
    required this.version,
    required this.runtimeMode,
    required this.status,
    required this.verifiedDate,
    required this.notes,
  });

  final String name;
  final String category;
  final String version;
  final ChatRuntimeMode runtimeMode;
  final CompatibilityStatus status;
  final String verifiedDate;
  final String notes;
}

final class ThirdPartyLicenseEntry {
  const ThirdPartyLicenseEntry({
    required this.component,
    required this.license,
    required this.version,
    required this.sourceUrl,
    required this.includedInDefaultApk,
    required this.notes,
  });

  final String component;
  final String license;
  final String version;
  final String sourceUrl;
  final bool includedInDefaultApk;
  final String notes;
}

final class CompatibilityRoundtripSnapshot {
  CompatibilityRoundtripSnapshot({
    required this.messageCount,
    required List<int> swipeIndices,
    required Map<String, Object?> variables,
    required this.tableRevision,
    this.runtimeMode,
  }) : swipeIndices = List.unmodifiable(swipeIndices),
       variables = Map.unmodifiable(variables);

  final int messageCount;
  final List<int> swipeIndices;
  final Map<String, Object?> variables;
  final int tableRevision;
  final ChatRuntimeMode? runtimeMode;
}

final class CompatibilityBenchmarkReport {
  CompatibilityBenchmarkReport({
    required this.messageCountMatched,
    required this.swipeIndexMatched,
    required this.variableParityMatched,
    required this.tableRevisionMatched,
    required List<String> mismatches,
  }) : mismatches = List.unmodifiable(mismatches);

  final bool messageCountMatched;
  final bool swipeIndexMatched;
  final bool variableParityMatched;
  final bool tableRevisionMatched;
  final List<String> mismatches;

  bool get passed =>
      messageCountMatched &&
      swipeIndexMatched &&
      variableParityMatched &&
      tableRevisionMatched;

  CompatibilityStatus get status =>
      passed ? CompatibilityStatus.passed : CompatibilityStatus.failed;

  /// 对原生与兼容往返快照执行确定性一致性校验。
  static CompatibilityBenchmarkReport compareSnapshots(
    CompatibilityRoundtripSnapshot nativeSnapshot,
    CompatibilityRoundtripSnapshot compatibilitySnapshot,
  ) {
    final mismatches = <String>[];

    final messageCountMatched =
        nativeSnapshot.messageCount == compatibilitySnapshot.messageCount;
    if (!messageCountMatched) {
      mismatches.add(
        '消息数量不一致: native=${nativeSnapshot.messageCount}, compatibility=${compatibilitySnapshot.messageCount}',
      );
    }

    var swipeIndexMatched =
        nativeSnapshot.swipeIndices.length ==
        compatibilitySnapshot.swipeIndices.length;
    if (!swipeIndexMatched) {
      mismatches.add(
        'Swipe 索引列表长度不一致: native=${nativeSnapshot.swipeIndices.length}, compatibility=${compatibilitySnapshot.swipeIndices.length}',
      );
    } else {
      for (var i = 0; i < nativeSnapshot.swipeIndices.length; i++) {
        if (nativeSnapshot.swipeIndices[i] !=
            compatibilitySnapshot.swipeIndices[i]) {
          swipeIndexMatched = false;
          mismatches.add(
            '第 $i 条消息 Swipe 索引不一致: native=${nativeSnapshot.swipeIndices[i]}, compatibility=${compatibilitySnapshot.swipeIndices[i]}',
          );
        }
      }
    }

    final variableDiffs = <String>[];
    _collectVariableDiffs(
      '',
      nativeSnapshot.variables,
      compatibilitySnapshot.variables,
      variableDiffs,
    );
    final variableParityMatched = variableDiffs.isEmpty;
    mismatches.addAll(variableDiffs);

    final tableRevisionMatched =
        nativeSnapshot.tableRevision == compatibilitySnapshot.tableRevision;
    if (!tableRevisionMatched) {
      mismatches.add(
        '数据表版本号不一致: native=${nativeSnapshot.tableRevision}, compatibility=${compatibilitySnapshot.tableRevision}',
      );
    }

    return CompatibilityBenchmarkReport(
      messageCountMatched: messageCountMatched,
      swipeIndexMatched: swipeIndexMatched,
      variableParityMatched: variableParityMatched,
      tableRevisionMatched: tableRevisionMatched,
      mismatches: mismatches,
    );
  }

  static void _collectVariableDiffs(
    String path,
    Object? expected,
    Object? actual,
    List<String> diffs,
  ) {
    if (expected is Map && actual is Map) {
      final allKeys = <String>{
        ...expected.keys.map((k) => k.toString()),
        ...actual.keys.map((k) => k.toString()),
      }.toList()..sort();
      for (final key in allKeys) {
        final nextPath = path.isEmpty ? key : '$path.$key';
        final hasExpected = expected.containsKey(key);
        final hasActual = actual.containsKey(key);
        if (!hasExpected) {
          diffs.add('变量冗余: $nextPath (仅兼容模式存在)');
        } else if (!hasActual) {
          diffs.add('变量缺失: $nextPath (兼容模式缺失)');
        } else {
          _collectVariableDiffs(nextPath, expected[key], actual[key], diffs);
        }
      }
      return;
    }

    if (expected is List && actual is List) {
      if (expected.length != actual.length) {
        diffs.add(
          '变量列表长度不一致: $path (native=${expected.length}, compatibility=${actual.length})',
        );
        return;
      }
      for (var i = 0; i < expected.length; i++) {
        _collectVariableDiffs('$path[$i]', expected[i], actual[i], diffs);
      }
      return;
    }

    if (!_scalarEquals(expected, actual)) {
      diffs.add('变量值不一致: $path (native=$expected, compatibility=$actual)');
    }
  }

  static bool _scalarEquals(Object? a, Object? b) {
    if (a is num && b is num) {
      if (a.isNaN || b.isNaN) return false;
      return a == b;
    }
    return a == b;
  }
}

const List<CompatibilityMatrixEntry> knownCompatibilityMatrix = [
  CompatibilityMatrixEntry(
    name: 'SillyTavern',
    category: 'frontend-host',
    version: '1.19.1',
    runtimeMode: ChatRuntimeMode.compatibility,
    status: CompatibilityStatus.partial,
    verifiedDate: '2026-11-27',
    notes: '消息流、Swipe、宏与变量协议已打通，外部脚本扩展按隔离策略验证。',
  ),
  CompatibilityMatrixEntry(
    name: 'JS-Slash-Runner',
    category: 'st-extension',
    version: '4.12.2',
    runtimeMode: ChatRuntimeMode.compatibility,
    status: CompatibilityStatus.partial,
    verifiedDate: '2026-11-27',
    notes: 'TavernHelper 核心读写与事件桥接已适配，复杂 iframe 视图持续验证。',
  ),
  CompatibilityMatrixEntry(
    name: 'MagVarUpdate',
    category: 'st-extension',
    version: '1.x',
    runtimeMode: ChatRuntimeMode.compatibility,
    status: CompatibilityStatus.partial,
    verifiedDate: '2026-11-27',
    notes: 'MVU 变量更新规则支持兼容模式与原生状态协同往返。',
  ),
  CompatibilityMatrixEntry(
    name: 'shujuku@naiv1.3.7',
    category: 'st-extension',
    version: 'naiv1.3.7',
    runtimeMode: ChatRuntimeMode.compatibility,
    status: CompatibilityStatus.untested,
    verifiedDate: '2026-11-27',
    notes: '数据表扩展待兼容内核端到端真机回归验证。',
  ),
  CompatibilityMatrixEntry(
    name: 'NVWA',
    category: 'st-extension',
    version: '1.x',
    runtimeMode: ChatRuntimeMode.compatibility,
    status: CompatibilityStatus.untested,
    verifiedDate: '2026-11-27',
    notes: '女娲扩展待兼容内核沙盒集成验证。',
  ),
  CompatibilityMatrixEntry(
    name: 'Nyx Native SQLite',
    category: 'native-storage',
    version: '1.0.0',
    runtimeMode: ChatRuntimeMode.native,
    status: CompatibilityStatus.passed,
    verifiedDate: '2026-11-27',
    notes: '原生 SQLite 会话快照、消息流与变量修订持久化通过。',
  ),
  CompatibilityMatrixEntry(
    name: 'Nyx Native Rules',
    category: 'native-rules',
    version: '1.0.0',
    runtimeMode: ChatRuntimeMode.native,
    status: CompatibilityStatus.passed,
    verifiedDate: '2026-11-27',
    notes: '原生正则规则、世界书扫描与预设组装引擎通过。',
  ),
  CompatibilityMatrixEntry(
    name: 'Nyx Native Slots',
    category: 'native-slots',
    version: '1.0.0',
    runtimeMode: ChatRuntimeMode.native,
    status: CompatibilityStatus.passed,
    verifiedDate: '2026-11-27',
    notes: '原生渲染插槽与会话能力授权契约通过。',
  ),
];

const List<ThirdPartyLicenseEntry> knownLicenseInventory = [
  ThirdPartyLicenseEntry(
    component: 'SillyTavern',
    license: 'AGPL-3.0',
    version: '1.19.1',
    sourceUrl: 'https://github.com/SillyTavern/SillyTavern',
    includedInDefaultApk: false,
    notes: '仅作协议兼容性参考，默认 APK 不内嵌上游源码或资产。',
  ),
  ThirdPartyLicenseEntry(
    component: 'JS-Slash-Runner',
    license: 'GPL-3.0',
    version: '4.12.2',
    sourceUrl: 'https://github.com/N0VI028/JS-Slash-Runner',
    includedInDefaultApk: false,
    notes: '用户可选外部扩展，不随默认 APK 分发。',
  ),
  ThirdPartyLicenseEntry(
    component: 'MagVarUpdate',
    license: 'MIT',
    version: '1.x',
    sourceUrl: 'https://github.com/MagicalAstrogy/MagVarUpdate',
    includedInDefaultApk: false,
    notes: '用户可选外部扩展或转译原生规则，不随默认 APK 分发。',
  ),
  ThirdPartyLicenseEntry(
    component: 'shujuku',
    license: 'MIT',
    version: 'naiv1.3.7',
    sourceUrl: 'https://github.com/shujuku-org/shujuku',
    includedInDefaultApk: false,
    notes: '用户可选外部扩展，不随默认 APK 分发。',
  ),
  ThirdPartyLicenseEntry(
    component: 'NVWA',
    license: 'AGPL-3.0',
    version: '1.x',
    sourceUrl: 'https://github.com/SillyTavern/SillyTavern-Extensions',
    includedInDefaultApk: false,
    notes: '用户可选外部扩展，不随默认 APK 分发。',
  ),
  ThirdPartyLicenseEntry(
    component: 'sqflite',
    license: 'BSD-2-Clause',
    version: '2.4.6',
    sourceUrl: 'https://pub.dev/packages/sqflite',
    includedInDefaultApk: true,
    notes: 'Nyx 原生本地 SQLite 存储依赖。',
  ),
  ThirdPartyLicenseEntry(
    component: 'archive',
    license: 'MIT',
    version: '3.6.1',
    sourceUrl: 'https://pub.dev/packages/archive',
    includedInDefaultApk: true,
    notes: 'Nyx 备份包与角色卡归档读写依赖。',
  ),
  ThirdPartyLicenseEntry(
    component: 'crypto',
    license: 'BSD-3-Clause',
    version: '3.0.6',
    sourceUrl: 'https://pub.dev/packages/crypto',
    includedInDefaultApk: true,
    notes: 'Nyx 摘要校验依赖。',
  ),
  ThirdPartyLicenseEntry(
    component: 'http',
    license: 'BSD-3-Clause',
    version: '1.6.0',
    sourceUrl: 'https://pub.dev/packages/http',
    includedInDefaultApk: true,
    notes: 'Nyx 模型请求客户端依赖。',
  ),
];
