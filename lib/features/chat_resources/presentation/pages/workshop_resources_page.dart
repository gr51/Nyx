// 组装共享资源工坊列表，提供搜索、复制草稿、新建、编辑、删除、导入与预设全局默认。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_skeleton.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/quick_phrase_exchange.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/repositories/resource_export_repository.dart';
import '../../domain/services/regex_matcher.dart';
import '../../domain/services/worldbook_trial.dart';
import '../widgets/preset_labels.dart';
import '../widgets/quick_phrase_editor.dart';
import '../widgets/quick_phrase_export_dialog.dart';
import '../widgets/regex_labels.dart';
import '../widgets/resource_import_preview_dialog.dart';
import '../widgets/resource_form.dart';
import '../view_models/workshop_resources_view_model.dart';
import '../../domain/services/resource_drafts.dart';
import '../widgets/worldbook_labels.dart';
import 'preset_editor_page.dart';
import 'regex_rule_editor_page.dart';
import 'worldbook_editor_page.dart';

class WorkshopResourcesPage extends StatefulWidget {
  const WorkshopResourcesPage({
    super.key,
    required this.kind,
    required this.repository,
    this.onImport,
    this.onImportWithLease,
    this.regexMatcher,
    this.createWorldbookTrialRunner,
    this.exportRepository,
    this.pickQuickPhraseImport,
  });
  final ResourceKind kind;
  final ResourceCatalogRepository repository;
  final ResourceExportRepository? exportRepository;
  final Future<QuickPhraseImportPreview?> Function()? pickQuickPhraseImport;

  /// Lets the user choose a file to become resources of [kind]; null where
  /// that kind has no files to import. Empty result: nothing was chosen;
  /// [ResourceImportException]: the file holds none.
  final Future<List<CatalogResource>> Function()? onImport;
  final Future<ResourceImportPreview> Function()? onImportWithLease;

  /// Lets a rule being written be tried on a sample.
  final RegexMatcher? regexMatcher;
  final WorldbookTrialRunner Function()? createWorldbookTrialRunner;
  @override
  State<WorkshopResourcesPage> createState() => _WorkshopResourcesPageState();
}

class _WorkshopResourcesPageState extends State<WorkshopResourcesPage> {
  late WorkshopResourcesViewModel _controller;
  bool _importing = false;
  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _controller = WorkshopResourcesViewModel(
      repository: widget.repository,
      kind: widget.kind,
    );
    _controller.load();
  }

  @override
  void didUpdateWidget(WorkshopResourcesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository) ||
        oldWidget.kind != widget.kind) {
      _controller.dispose();
      _attach();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _edit({CatalogResource? resource, bool asNew = false}) async {
    final controller = _controller;
    final kind = widget.kind;
    Future<String?> save(CatalogResource value) async {
      final success = await controller.save(
        value,
        create: resource == null || asNew,
      );
      return success
          ? null
          : resourceCatalogIssueMessage(
              controller.failure ?? ResourceCatalogIssue.save,
            );
    }

    // A quick phrase fits a dialog; the rest get a page.
    if (kind == ResourceKind.quickPhrase) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
            QuickPhraseEditor(phrase: resource as QuickPhrase?, onSave: save),
      );
      return;
    }
    final Widget page = switch (kind) {
      ResourceKind.preset => PresetEditorPage(
        preset: resource as Preset?,
        onSave: save,
      ),
      ResourceKind.worldbook => WorldbookEditorPage(
        worldbook: resource as Worldbook?,
        createTrialRunner: widget.createWorldbookTrialRunner,
        onSave: save,
      ),
      ResourceKind.regex => RegexRuleEditorPage(
        rule: resource as RegexRule?,
        onSave: save,
        matcher: widget.regexMatcher,
      ),
      ResourceKind.quickPhrase => throw StateError(kind.name),
    };
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => page));
  }

  Future<void> _import() async {
    if (_importing || !_controller.canAdd) return;
    setState(() => _importing = true);
    final controller = _controller;
    final kind = widget.kind;
    try {
      final picker = widget.pickQuickPhraseImport;
      final quick = kind == ResourceKind.quickPhrase && picker != null
          ? await picker()
          : null;
      if (kind == ResourceKind.quickPhrase && picker != null && quick == null) {
        return;
      }
      final importWithLease = widget.onImportWithLease;
      final preview = quick != null
          ? ResourceImportPreview(quick.phrases, isCurrent: quick.isCurrent)
          : importWithLease != null
          ? await importWithLease()
          : ResourceImportPreview(await widget.onImport!());
      final found = preview.drafts;
      if (mounted &&
          identical(controller, _controller) &&
          found.isEmpty &&
          (quick?.skipped.isNotEmpty ?? false)) {
        _say(NyxStrings.tr(context, '没有可导入的纯文本短语。', 'No importable plain-text phrases found.'));
      }
      if (!mounted || !identical(controller, _controller) || found.isEmpty) {
        return;
      }
      if (found.any(
            (resource) => resource.kind != kind || resource.revision != 0,
          ) ||
          found.map((resource) => resource.id).toSet().length != found.length) {
        _say(NyxStrings.tr(context, '导入内容不符合要求。', 'Imported content does not meet requirements.'));
        return;
      }
      if (!await controller.load() ||
          !mounted ||
          !identical(controller, _controller)) {
        return;
      }
      final importerIsCurrent = preview.isCurrent;
      if (importerIsCurrent?.call() == false) {
        _say(NyxStrings.tr(context, '导入插件已变化，请重新导入。', 'Import plugin changed; please retry.'));
        return;
      }
      final catalog = controller.catalog!;
      final drafts = [
        for (final value in found)
          value is RegexRule ? value.copyWith(enabled: false) : value,
      ];
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ResourceImportPreviewDialog(
          repository: widget.repository,
          kind: kind,
          expectedRevision: catalog.revision,
          existingCount: catalog.resources(kind).length,
          drafts: drafts,
          skipped: quick?.skipped ?? const [],
          isCurrent: importerIsCurrent == null
              ? null
              : () =>
                    mounted &&
                    identical(controller, _controller) &&
                    importerIsCurrent(),
        ),
      );
      if (mounted && identical(controller, _controller)) {
        await controller.load();
      }
    } on QuickPhraseExchangeException catch (error) {
      if (mounted) {
        final s = NyxStrings.of(context);
        _say(switch (error.issue) {
          QuickPhraseExchangeIssue.unsafe => s.text(
            '短语含命令、宏或自动执行设置。',
            'Phrase contains commands, macros, or auto-execute settings.',
          ),
          QuickPhraseExchangeIssue.tooLarge => s.text('短语文件超出限制。', 'Phrase file exceeds size limit.'),
          _ => s.text('不是受支持的纯文本短语文件。', 'Unsupported plain-text phrase file.'),
        });
      }
    } on ResourceImportException catch (error) {
      if (mounted) {
        _say(resourceImportIssueMessage(kind, error.issue, NyxStrings.of(context)));
      }
    } catch (_) {
      if (mounted) {
        _say(NyxStrings.tr(context, '无法读取导入文件，请重试。', 'Unable to read import file, please retry.'));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _say(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _delete(CatalogResource resource) async {
    final controller = _controller;
    final s = NyxStrings.of(context);
    if (!await confirmDelete(
      context,
      resource.name,
      message: s.text(
        '会话中的引用将失效，重新创建同名资源不会恢复引用。',
        'References in chats will break and cannot be restored by recreating a resource with the same name.',
      ),
    )) {
      return;
    }
    if (mounted && identical(controller, _controller)) {
      await controller.delete(resource);
    }
  }

  String _summary(
    CatalogResource resource,
    ResourceCatalogSnapshot catalog,
    NyxStrings s,
  ) => switch (resource) {
    Preset() => presetSummary(resource, s),
    Worldbook() => worldbookSummary(resource, s),
    RegexRule() => regexRuleSummary(resource, s),
    QuickPhrase() => '${resource.actionName} · ${resource.text}',
  };

  IconData _kindIcon(ResourceKind kind) => switch (kind) {
    ResourceKind.preset => Icons.auto_fix_high_outlined,
    ResourceKind.worldbook => Icons.menu_book_outlined,
    ResourceKind.regex => Icons.find_replace_rounded,
    ResourceKind.quickPhrase => Icons.bolt_outlined,
  };

  Future<void> _action(CatalogResource resource, String action) async {
    switch (action) {
      case 'edit':
        await _edit(resource: resource);
      case 'duplicate':
        if (!_controller.canAdd) return;
        await _edit(resource: duplicateResourceDraft(resource), asNew: true);
      case 'export':
        final exporter = widget.exportRepository;
        if (exporter == null) return;
        final message = await _controller.export(resource, exporter);
        if (mounted && message != null) _say(message);
      case 'delete':
        await _delete(resource);
      case 'default':
        await _controller.setDefaultPreset(resource.id);
      case 'clearDefault':
        await _controller.setDefaultPreset(null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      final catalog = _controller.catalog;
      final usable = _controller.usable && !_importing;
      final values = _controller.resources;
      final shown = _controller.visibleResources;
      final canAdd = _controller.canAdd && !_importing;
      final canImport =
          widget.onImport != null ||
          widget.onImportWithLease != null ||
          (widget.kind == ResourceKind.quickPhrase &&
              widget.pickQuickPhraseImport != null);
      final kindTitle = resourceKindTitle(widget.kind, s);
      final importLabel = s.text('导入$kindTitle文件', 'Import $kindTitle File');
      final exporter = widget.exportRepository;
      return NyxPageScaffold(
        title: kindTitle,
        actions: [
          if (widget.kind == ResourceKind.quickPhrase &&
              exporter is QuickPhraseBatchExport)
            IconButton(
              tooltip: s.text('批量导出快捷短语', 'Batch Export Quick Phrases'),
              icon: const Icon(Icons.file_upload_outlined),
              onPressed: usable && values.isNotEmpty
                  ? () => showDialog<void>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => QuickPhraseExportDialog(
                        phrases: values.whereType<QuickPhrase>().toList(
                          growable: false,
                        ),
                        exporter: exporter as QuickPhraseBatchExport,
                      ),
                    )
                  : null,
            ),
          if (canImport)
            IconButton(
              tooltip: importLabel,
              onPressed: canAdd ? _import : null,
              icon: const Icon(Icons.file_download_outlined),
            ),
          NyxAppBarPrimaryAction(
            icon: Icons.add_rounded,
            label: s.text('新建', 'New'),
            onPressed: canAdd ? () => _edit() : null,
          ),
        ],
        body: Column(
          children: [
            if (_controller.failure case final issue?)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: NyxNoticeBanner(
                  message: resourceCatalogIssueMessage(issue),
                  actions: [
                    TextButton(
                      onPressed: _controller.busy ? null : _controller.load,
                      child: Text(s.text('重新读取', 'Reload')),
                    ),
                  ],
                ),
              ),
            if (catalog != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: NyxSearchCapsule(
                  fieldKey: const Key('workshop-resource-search'),
                  controller: _controller.search,
                  hintText: s.text('搜索名称或内容', 'Search name or content'),
                  clearTooltip: s.text('清除搜索', 'Clear Search'),
                ),
              ),
            if (catalog == null && _controller.busy)
              const Expanded(
                child: NyxListSkeleton(itemCount: 5, showLeadingAvatar: false),
              )
            else if (catalog == null)
              const Spacer()
            else if (values.isEmpty)
              Expanded(
                child: NyxEmptyStateCard(
                  icon: switch (widget.kind) {
                    ResourceKind.preset => Icons.auto_fix_high_outlined,
                    ResourceKind.worldbook => Icons.menu_book_outlined,
                    ResourceKind.regex => Icons.find_replace_rounded,
                    ResourceKind.quickPhrase => Icons.bolt_outlined,
                  },
                  title: s.text('还没有$kindTitle', 'No $kindTitle Yet'),
                  description: switch (widget.kind) {
                    ResourceKind.preset => s.text('控制提示词与回复参数', 'Control prompts and generation parameters'),
                    ResourceKind.worldbook => s.text('按关键词补充世界观设定', 'Inject lore by keywords'),
                    ResourceKind.regex => s.text('替换或美化消息文字', 'Replace or format message text'),
                    ResourceKind.quickPhrase => s.text('常用指令一键插入', 'Insert common prompts with one tap'),
                  },
                  primaryAction: FilledButton.icon(
                    onPressed: canAdd ? () => _edit() : null,
                    icon: const Icon(Icons.add),
                    label: Text(s.text('新建', 'New')),
                  ),
                  secondaryAction: canImport
                      ? TextButton(
                          onPressed: canAdd ? _import : null,
                          child: Text(importLabel),
                        )
                      : null,
                ),
              )
            else if (shown.isEmpty)
              Expanded(
                child: NyxEmptyStateCard(
                  icon: Icons.search_off_rounded,
                  title: s.text('没有匹配的资源', 'No Matching Resources'),
                  primaryAction: OutlinedButton(
                    onPressed: _controller.search.clear,
                    child: Text(s.text('清除搜索', 'Clear Search')),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: shown.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final resource = shown[index];
                    final theme = Theme.of(context);
                    final colors = theme.colorScheme;
                    final nyx = context.nyx;
                    final isDefaultPreset =
                        resource is Preset &&
                        catalog.defaultPresetId == resource.id;
                    return Material(
                      key: ValueKey(resource.id),
                      color: nyx.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(
                          color: isDefaultPreset
                              ? nyx.accent.withValues(alpha: 0.55)
                              : nyx.border.withValues(alpha: 0.7),
                          width: isDefaultPreset ? 1.1 : 0.75,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: usable ? () => _edit(resource: resource) : null,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: isDefaultPreset
                                      ? nyx.accent.withValues(alpha: 0.14)
                                      : nyx.surfaceAlt,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  _kindIcon(widget.kind),
                                  size: 20,
                                  color: isDefaultPreset
                                      ? nyx.accent
                                      : nyx.muted,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          resource.name,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                        if (isDefaultPreset)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colors.primaryContainer,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              s.text('全局默认', 'Global Default'),
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    color: colors
                                                        .onPrimaryContainer,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _summary(resource, catalog, s),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                    if (resource is RegexRule) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        resource.pattern,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              fontFamily: 'monospace',
                                              color: colors.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: s.text(
                                  '${resource.name}操作',
                                  'Actions for ${resource.name}',
                                ),
                                icon: const Icon(Icons.more_vert_rounded),
                                onPressed: !usable
                                    ? null
                                    : () async {
                                        final value =
                                            await showNyxActionSheet<String>(
                                              context: context,
                                              title: resource.name,
                                              actions: [
                                                NyxSheetAction(
                                                  value: 'edit',
                                                  label: s.text('编辑', 'Edit'),
                                                  icon: Icons.edit_outlined,
                                                ),
                                                if (widget.exportRepository !=
                                                    null)
                                                  NyxSheetAction(
                                                    value: 'export',
                                                    label: s.text(
                                                      '导出',
                                                      'Export',
                                                    ),
                                                    icon: Icons
                                                        .file_upload_outlined,
                                                  ),
                                                NyxSheetAction(
                                                  value: 'duplicate',
                                                  label: s.text(
                                                    '复制为新资源',
                                                    'Duplicate',
                                                  ),
                                                  icon: Icons.copy_outlined,
                                                  enabled: canAdd,
                                                ),
                                                if (resource is Preset)
                                                  NyxSheetAction(
                                                    value:
                                                        catalog.defaultPresetId ==
                                                            resource.id
                                                        ? 'clearDefault'
                                                        : 'default',
                                                    label:
                                                        catalog.defaultPresetId ==
                                                            resource.id
                                                        ? s.text(
                                                            '取消全局默认',
                                                            'Unset Global Default',
                                                          )
                                                        : s.text(
                                                            '设为全局默认',
                                                            'Set as Global Default',
                                                          ),
                                                    icon:
                                                        catalog.defaultPresetId ==
                                                            resource.id
                                                        ? Icons
                                                              .star_outline_rounded
                                                        : Icons.star_rounded,
                                                  ),
                                                NyxSheetAction(
                                                  value: 'delete',
                                                  label: s.delete,
                                                  icon: Icons
                                                      .delete_outline_rounded,
                                                  destructive: true,
                                                ),
                                              ],
                                            );
                                        if (value != null && mounted) {
                                          await _action(resource, value);
                                        }
                                      },
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (values.length >= ResourceCatalogLimits.resourcesPerKind)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    s.text(
                      '已达 ${ResourceCatalogLimits.resourcesPerKind} 项上限，可编辑或删除现有资源。',
                      'Limit of ${ResourceCatalogLimits.resourcesPerKind} reached; edit or delete existing items.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
