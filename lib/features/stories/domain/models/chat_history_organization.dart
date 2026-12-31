// 保存独立于会话正文的稳定置顶顺序与可逆归档标记。
final class ChatHistoryOrganization {
  ChatHistoryOrganization({
    this.revision = 0,
    Iterable<String> pinnedIds = const [],
    Iterable<String> archivedIds = const [],
  }) : pinnedIds = List.unmodifiable(pinnedIds),
       archivedIds = Set.unmodifiable(archivedIds);

  final int revision;
  final List<String> pinnedIds;
  final Set<String> archivedIds;

  bool isPinned(String id) => pinnedIds.contains(id);
  bool isArchived(String id) => archivedIds.contains(id);

  ChatHistoryOrganization togglePin(String id) => ChatHistoryOrganization(
    revision: revision + 1,
    pinnedIds: isPinned(id) ? pinnedIds.where((value) => value != id) : [...pinnedIds, id],
    archivedIds: archivedIds,
  );

  ChatHistoryOrganization toggleArchive(String id) => ChatHistoryOrganization(
    revision: revision + 1,
    pinnedIds: pinnedIds,
    archivedIds: isArchived(id) ? archivedIds.where((value) => value != id) : [...archivedIds, id],
  );
}
