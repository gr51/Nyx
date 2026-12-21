// 保存单次世界书扫描的不可变计时快照，按书籍、修订和词条隔离会话状态。
final class WorldbookTimedEffect {
  const WorldbookTimedEffect({
    required this.bookId,
    required this.entryId,
    required this.revision,
    required this.activatedAt,
    required this.stickyUntil,
    required this.cooldownUntil,
  });

  final String bookId;
  final String entryId;
  final int revision;
  final int activatedAt;
  final int stickyUntil;
  final int cooldownUntil;

  (String, String) get key => (bookId, entryId);
}

final class WorldbookTimingState {
  const WorldbookTimingState.empty() : effects = const [];

  WorldbookTimingState(Iterable<WorldbookTimedEffect> effects)
    : effects = List.unmodifiable(effects);

  final List<WorldbookTimedEffect> effects;
}

final class WorldbookTimingCheckpoint {
  const WorldbookTimingCheckpoint({
    required this.turnId,
    required this.before,
    required this.after,
  });

  final String turnId;
  final WorldbookTimingState before;
  final WorldbookTimingState after;

  WorldbookTimingState forTurn(String? retryId) =>
      retryId == turnId ? before : after;
}
