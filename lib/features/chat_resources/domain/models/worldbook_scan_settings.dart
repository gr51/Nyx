// 定义世界书扫描、递归、可注入词元预算估算与旧字符预算兼容选项，不包含会话状态。
import 'package:nyx/domain/services/token_estimator.dart';

/// Deterministic, non-negative cost of expanded entry text, including its
/// joining newline. This is a local estimate, not provider token usage.
typedef WorldbookTokenEstimator = int Function(String text);

/// Preserves the UTF-16 contract of persisted session character budgets.
int worldbookCharacterBudgetCost(String text) => text.length;

final class WorldbookScanSettings {
  const WorldbookScanSettings({
    this._scanDepth = 2,
    this.scanDepthOverride,
    this.includeNames = true,
    this.caseSensitive = false,
    this.matchWholeWords = false,
    this.recursive = true,
    this.budget = 32768,
    this.tokenEstimator = estimateTokens,
    this.minimumActivations = 0,
    this.minimumDepthMax = 0,
  });

  final int _scanDepth;
  int get scanDepth => scanDepthOverride ?? _scanDepth;

  /// 显式会话深度优先于书级设置，仍允许词条指定自己的深度。
  final int? scanDepthOverride;
  final bool includeNames;
  final bool caseSensitive;
  final bool matchWholeWords;
  final bool recursive;

  /// Admission budget in the units returned by [tokenEstimator]. Defaults to
  /// Nyx's deterministic token estimate; legacy character budgets must select
  /// [worldbookCharacterBudgetCost] explicitly.
  final int budget;
  final WorldbookTokenEstimator tokenEstimator;
  final int minimumActivations;
  final int minimumDepthMax;
}
