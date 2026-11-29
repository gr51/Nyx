// 展示统一回收站分类筛选、30 天剩余有效期、恢复取出与永久删除操作。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';

class TrashPage extends StatefulWidget {
  const TrashPage({
    super.key,
    required this.repository,
    this.onRestoreItem,
  });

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
  String? _error;
  int _loadRevision = 0;
  TrashItem? _pendingReturn;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({String? message}) async {
    final revision = ++_loadRevision;
    setState(() {
      _loading = true;
      _error = message;
    });
    try {
      await widget.repository.cleanExpired();
      final items = await widget.repository.list(category: _filter);
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _loading = false;
        _error = '读取失败，请重试';
      });
    }
  }

  Future<void> _restore(TrashItem item) async {
    if (_busy || _pendingReturn != null || widget.onRestoreItem == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.repository case final RecoverableTrashRepository repository) {
        final restored = await repository.restore(
          item.id,
          widget.onRestoreItem!,
        );
        if (mounted) {
          await _load(message: restored ? null : '未能恢复，请重试');
        }
        return;
      }
      final taken = await widget.repository.takeForRestore(item.id);
      if (taken == null) {
        if (mounted) await _load();
        return;
      }
      bool restored;
      try {
        restored = await widget.onRestoreItem!(taken);
      } catch (_) {
        restored = false;
      }
      if (!restored) {
        _pendingReturn = taken;
        await _returnPending();
        return;
      }
      if (!mounted) return;
      await _load();
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = _pendingReturn == null
            ? '恢复失败，请重试'
            : '恢复失败，点击重试保留条目',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _returnPending() async {
    final item = _pendingReturn;
    if (item == null) return;
    await widget.repository.moveToTrash(item);
    _pendingReturn = null;
    if (mounted) await _load(message: '恢复失败，条目仍在回收站');
  }

  Future<void> _retry() async {
    if (_busy) return;
    if (_pendingReturn == null) return _load();
    setState(() => _busy = true);
    try {
      await _returnPending();
    } catch (_) {
      if (mounted) setState(() => _error = '保留条目失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _permanentDelete(TrashItem item) async {
    if (_busy || _pendingReturn != null) return;
    setState(() => _busy = true);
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
    if (!mounted) return;
    if (confirmed != true) {
      setState(() => _busy = false);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.permanentlyDelete(item.id);
      if (!mounted) return;
      await _load();
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '删除失败，请重试');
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
                    onSelected: _busy || _pendingReturn != null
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
                      if (_error != null) ...[
                        Card(
                          color: colors.errorContainer,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _error!,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colors.onErrorContainer,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: _busy ? null : _retry,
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
                                const SizedBox(height: 4),
                                Text(
                                  canRestore ? '删除的条目保留 30 天' : '暂无条目',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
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
                                        onPressed: _busy ||
                                                !canRestore ||
                                                _pendingReturn != null
                                            ? null
                                            : () => _restore(item),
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
                                        onPressed:
                                            _busy || _pendingReturn != null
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
