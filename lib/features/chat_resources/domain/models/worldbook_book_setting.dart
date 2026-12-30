// 定义世界书书级设置的稀疏覆盖与未采纳项目，保留继承、零值及关闭状态。
import 'worldbook_entry.dart';

enum WorldbookBookSetting { scanDepth, tokenBudget, recursiveScanning }

/// 会话或书籍引用自己的覆盖；空值继承运行时默认，不回写共享资源。
final class WorldbookBookSettings {
  const WorldbookBookSettings.defaults()
    : scanDepth = null,
      tokenBudget = null,
      recursiveScanning = null;

  factory WorldbookBookSettings({
    int? scanDepth,
    int? tokenBudget,
    bool? recursiveScanning,
  }) {
    if (scanDepth != null && (scanDepth < 0 || scanDepth > maxScanDepth)) {
      throw RangeError.range(scanDepth, 0, maxScanDepth, 'scanDepth');
    }
    if (tokenBudget != null && (tokenBudget < 0 || tokenBudget > maxTokenBudget)) {
      throw RangeError.range(tokenBudget, 0, maxTokenBudget, 'tokenBudget');
    }
    return WorldbookBookSettings._(scanDepth, tokenBudget, recursiveScanning);
  }

  const WorldbookBookSettings._(
    this.scanDepth,
    this.tokenBudget,
    this.recursiveScanning,
  );

  static const maxScanDepth = WorldbookEntry.maxScanDepth;
  static const maxTokenBudget = 1000000;

  final int? scanDepth;

  /// Token 单位的准入预算；没有相应计数策略时保持未采纳，不换算为字符数。
  final int? tokenBudget;
  final bool? recursiveScanning;

  bool get isEmpty =>
      scanDepth == null && tokenBudget == null && recursiveScanning == null;

  /// 只合并显式覆盖，不填充默认值，显式的零值和 false 同样优先。
  WorldbookBookSettings overlay(WorldbookBookSettings overrides) =>
      WorldbookBookSettings(
        scanDepth: overrides.scanDepth ?? scanDepth,
        tokenBudget: overrides.tokenBudget ?? tokenBudget,
        recursiveScanning: overrides.recursiveScanning ?? recursiveScanning,
      );

  WorldbookBookSettings copyWith({
    int? Function()? scanDepth,
    int? Function()? tokenBudget,
    bool? Function()? recursiveScanning,
  }) => WorldbookBookSettings(
    scanDepth: scanDepth == null ? this.scanDepth : scanDepth(),
    tokenBudget: tokenBudget == null ? this.tokenBudget : tokenBudget(),
    recursiveScanning: recursiveScanning == null
        ? this.recursiveScanning
        : recursiveScanning(),
  );

  @override
  bool operator ==(Object other) =>
      other is WorldbookBookSettings &&
      other.scanDepth == scanDepth &&
      other.tokenBudget == tokenBudget &&
      other.recursiveScanning == recursiveScanning;

  @override
  int get hashCode => Object.hash(scanDepth, tokenBudget, recursiveScanning);
}
