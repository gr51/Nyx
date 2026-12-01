// 展示统一回收站分类筛选、30 天剩余有效期、恢复取出与永久删除操作。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';

class TrashPage extends StatefulWidget {
  const TrashPage({super.key, required this.repository, this.onRestoreItem});

  final TrashRepository repository;

  /// Optional host hook to re-insert a restored snapshot into its feature store.
  final Future<bool> Function(TrashItem item)? onRestoreItem;

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  TrashItemCategory? _filter;
  List<TrashItem> _items = const [];
  bool _loading = true;
  bool _busy = false;
  bool _loadFailed = false;
  bool _deleteFailed = false;
  int _loadRevision = 0;
  String? _failedRestoreId;
  TrashItem? _pendingReturn;

  bool get _itemActionsDisabled =>
      _busy || _loading || _loadFailed || _pendingReturn != null;

  TrashItem? _findItem(String id) =>
      _items.where((item) => item.id == id).firstOrNull;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    final revision = ++_loadRevision;
    final filter = _filter;
    setState(() {
      _loading = true;
      _loadFailed = false;
      _deleteFailed = false;
    });
    try {
      await widget.repository.cleanExpired();
      if (!mounted || revision != _loadRevision) return;
      final items = await widget.repository.list(category: filter);
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _items = items;
        final id = _failedRestoreId;
        if (id != null && _findItem(id) == null) _failedRestoreId = null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _restore(String id, {bool retry = false}) async {
    if (!mounted || _itemActionsDisabled) return;
    final item = _findItem(id);
    if (item == null) return;
    final restoreItem = widget.onRestoreItem;
    if (restoreItem == null) return;
    final repository = widget.repository;
    setState(() {
      _busy = true;
      _deleteFailed = false;
      if (!retry) _failedRestoreId = null;
    });
    try {
      if (retry) {
        await _load();
        if (!mounted ||
            _loadFailed ||
            _failedRestoreId != id ||
            _findItem(id) == null) {
          if (mounted && _failedRestoreId == id) {
            setState(() => _failedRestoreId = null);
          }
          return;
        }
        _failedRestoreId = null;
      }
      if (repository case final RecoverableTrashRepository recoverable) {
        final restored = await recoverable.restore(id, restoreItem);
        if (!mounted) return;
        if (!restored) _failedRestoreId = id;
      } else {
        final taken = await repository.takeForRestore(id);
        if (taken != null) {
          // 快照已经取出，即使页面卸载也要完成目标写入或回存。
          bool restored;
          try {
            restored = await restoreItem(taken);
          } catch (_) {
            restored = false;
          }
          if (!restored) {
            _pendingReturn = taken;
            await _returnPending(repository);
            return;
          }
        }
      }
      if (mounted) await _load();
    } catch (_) {
      if (!mounted) return;
      _failedRestoreId = id;
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _returnPending(TrashRepository repository) async {
    final item = _pendingReturn;
    if (item == null) return;
    try {
      await repository.moveToTrash(item);
    } catch (_) {
      // 回存未确认，保留快照，下一次重试仍先回存。
      return;
    }
    _pendingReturn = null;
    if (!mounted) return;
    _failedRestoreId = item.id;
    await _load();
  }

  Future<void> _retry() async {
    if (!mounted || _busy || _loading) return;
    if (_pendingReturn != null) {
      setState(() => _busy = true);
      try {
        await _returnPending(widget.repository);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    if (_loadFailed) return _load();
    final id = _failedRestoreId;
    if (id != null) await _restore(id, retry: true);
  }

  Future<void> _permanentDelete(TrashItem item) async {
    if (!mounted || _itemActionsDisabled || _findItem(item.id) == null) return;
    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('永久删除？'),
          content: Text('将永久移除「${item.title}」，此操作无法恢复。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('永久删除'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      setState(() {
        _failedRestoreId = null;
        _deleteFailed = false;
      });
      await widget.repository.permanentlyDelete(item.id);
      if (mounted) await _load();
    } catch (_) {
      if (mounted) setState(() => _deleteFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _categoryLabel(TrashItemCategory? category) => switch (category) {
    null => '全部',
    TrashItemCategory.session => '对话',
    TrashItemCategory.character => '角色卡',
    TrashItemCategory.worldbook => '世界书',
    TrashItemCategory.regex => '正则',
    TrashItemCategory.preset => '预设',
  };

  IconData _categoryIcon(TrashItemCategory category) => switch (category) {
    TrashItemCategory.session => Icons.chat_bubble_outline_rounded,
    TrashItemCategory.character => Icons.person_outline_rounded,
    TrashItemCategory.worldbook => Icons.menu_book_outlined,
    TrashItemCategory.regex => Icons.code_rounded,
    TrashItemCategory.preset => Icons.tune_rounded,
  };

  String _remainingLabel(TrashItem item) {
    final expires = item.deletedAt.add(TrashItem.retention);
    final diff = expires.difference(DateTime.now().toUtc());
    if (diff.inDays >= 1) return '剩余 ${diff.inDays} 天自动清理';
    if (diff.inHours >= 1) return '剩余 ${diff.inHours} 小时自动清理';
    return '即将自动清理';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canRestore = widget.onRestoreItem != null;
    final error = _pendingReturn != null
        ? '恢复失败，重试保留条目'
        : _loadFailed
        ? '读取失败，请重试'
        : _failedRestoreId != null && canRestore
        ? '恢复失败，请重试'
        : _deleteFailed
        ? '删除失败，请从条目重新操作'
        : null;
    final canRetry =
        _pendingReturn != null ||
        _loadFailed ||
        (_failedRestoreId != null && canRestore);
    final page = NyxPageScaffold(
      title: '回收站',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Row(
              children: [
                for (final category in <TrashItemCategory?>[
                  null,
                  ...TrashItemCategory.values,
                ]) ...[
                  ChoiceChip(
                    key: Key('trash-filter-${category?.name ?? 'all'}'),
                    label: Text(_categoryLabel(category)),
                    selected: _filter == category,
                    showCheckmark: false,
                    onSelected: _itemActionsDisabled
                        ? null
                        : (_) {
                            setState(() => _filter = category);
                            unawaited(_load());
                          },
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                    children: [
                      if (!canRestore) ...[
                        const NyxNoticeBanner(
                          informational: true,
                          icon: Icons.info_outline_rounded,
                          message: '暂不支持恢复，可永久删除',
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (error != null) ...[
                        Card(
                          color: colors.errorContainer,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    error,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colors.onErrorContainer,
                                    ),
                                  ),
                                ),
                                if (canRetry)
                                  TextButton(
                                    onPressed: _busy || _loading
                                        ? null
                                        : _retry,
                                    child: const Text('重试'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_items.isEmpty)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.delete_outline_rounded,
                                  size: 36,
                                  color: colors.onSurfaceVariant,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  '回收站为空',
                                  style: theme.textTheme.titleSmall,
                                ),
                                if (canRestore) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    '删除的条目保留 30 天',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      else
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              for (final (index, item) in _items.indexed) ...[
                                if (index > 0) const Divider(height: 1),
                                ListTile(
                                  leading: Icon(
                                    _categoryIcon(item.category),
                                    color: colors.onSurfaceVariant,
                                  ),
                                  title: Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    '${_categoryLabel(item.category)} · ${_remainingLabel(item)}',
                                  ),
                                  minLeadingWidth: 0,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        key: Key('trash-restore-${item.id}'),
                                        tooltip: canRestore ? '恢复' : '暂不支持恢复',
                                        onPressed:
                                            _itemActionsDisabled || !canRestore
                                            ? null
                                            : () => _restore(item.id),
                                        icon: Icon(
                                          Icons.restore_rounded,
                                          color: canRestore
                                              ? colors.primary
                                              : colors.onSurface.withValues(
                                                  alpha: 0.38,
                                                ),
                                        ),
                                      ),
                                      IconButton(
                                        key: Key('trash-delete-${item.id}'),
                                        tooltip: '永久删除',
                                        onPressed: _itemActionsDisabled
                                            ? null
                                            : () => _permanentDelete(item),
                                        icon: Icon(
                                          Icons.delete_forever_outlined,
                                          color: colors.error,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
    // 旧仓储会先取出快照，操作结束且快照不再由页面独占后才能返回。
    return PopScope<void>(
      canPop:
          _pendingReturn == null &&
          (!_busy || widget.repository is RecoverableTrashRepository),
      child: page,
    );
  }
}
