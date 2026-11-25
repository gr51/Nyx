// 定义世界书默认扫描、递归、字符预算与最低激活数补扫选项，不包含会话状态。
final class WorldbookScanSettings {
  const WorldbookScanSettings({
    this.scanDepth = 2,
    this.caseSensitive = false,
    this.matchWholeWords = false,
    this.recursive = true,
    this.budget = 32768,
    this.minimumActivations = 0,
    this.minimumDepthMax = 0,
  });
  final int scanDepth;
  final bool caseSensitive;
  final bool matchWholeWords;
  final bool recursive;

  /// Admission budget in UTF-16 code units, not provider token usage.
  final int budget;
  final int minimumActivations;
  final int minimumDepthMax;
}
