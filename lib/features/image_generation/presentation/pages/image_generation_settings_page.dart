// 工坊图像生成配置页：管理多套图像后端，支持从现有文本模型一键复用连接与自动获取远端模型列表。
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';
import 'package:nyx/features/model_settings/data/services/model_catalog_client.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';

import '../../domain/models/image_generation_config.dart';
import '../../domain/models/image_generation_protocol.dart';
import '../../domain/repositories/image_generation_repository.dart';

part 'image_generation_profile_editor.dart';

class ImageGenerationSettingsPage extends StatefulWidget {
  const ImageGenerationSettingsPage({
    super.key,
    required this.configRepository,
    this.modelRepository,
  });

  final ImageGenerationConfigRepository configRepository;
  final ModelConnectionRepository? modelRepository;

  @override
  State<ImageGenerationSettingsPage> createState() =>
      _ImageGenerationSettingsPageState();
}

class _ImageGenerationSettingsPageState
    extends State<ImageGenerationSettingsPage> {
  ImageGenerationConfiguration _config = const ImageGenerationConfiguration();
  List<ModelProvider> _textProviders = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final config = await widget.configRepository.load();
    List<ModelProvider> providers = const [];
    if (widget.modelRepository != null) {
      try {
        providers = (await widget.modelRepository!.loadConfiguration())
            .providers;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _config = config;
      _textProviders = providers;
      _loading = false;
    });
  }

  Future<void> _save(ImageGenerationConfiguration next) async {
    setState(() => _config = next);
    await widget.configRepository.save(next);
  }

  Future<void> _editProfile([ImageGenerationProfile? existing]) async {
    final edited = await showModalBottomSheet<ImageGenerationProfile>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _ImageProfileEditorSheet(
        existing: existing,
        textProviders: _textProviders,
      ),
    );
    if (edited == null || !mounted) return;
    final list = [..._config.profiles];
    final idx = list.indexWhere((p) => p.id == edited.id);
    if (idx >= 0) {
      list[idx] = edited;
    } else {
      list.add(edited);
    }
    final activeId = _config.activeProfileId ?? edited.id;
    await _save(_config.copyWith(profiles: list, activeProfileId: activeId));
  }

  Future<void> _deleteProfile(ImageGenerationProfile profile) async {
    final nextList = [
      for (final p in _config.profiles)
        if (p.id != profile.id) p,
    ];
    final nextActive = _config.activeProfileId == profile.id
        ? (nextList.isEmpty ? null : nextList.first.id)
        : _config.activeProfileId;
    await _save(
      _config.copyWith(
        profiles: nextList,
        activeProfileId: nextActive,
        clearActive: nextActive == null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return NyxPageScaffold(
      title: s.text('图像生成', 'Image Generation'),
      actions: [
        NyxAppBarPrimaryAction(
          icon: Icons.add_rounded,
          label: s.text('新增', 'Add'),
          onPressed: () => _editProfile(),
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                if (_config.profiles.isEmpty)
                  _EmptyProfilesCard(onAdd: () => _editProfile())
                else
                  for (final profile in _config.profiles) ...[
                    _ProfileCard(
                      profile: profile,
                      selected: _config.activeProfile?.id == profile.id,
                      onSelect: () =>
                          _save(_config.copyWith(activeProfileId: profile.id)),
                      onEdit: () => _editProfile(profile),
                      onDelete: () => _deleteProfile(profile),
                    ),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
    );
  }
}

class _EmptyProfilesCard extends StatelessWidget {
  const _EmptyProfilesCard({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: nyx.border.withValues(alpha: 0.7)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          children: [
            Icon(Icons.image_outlined, size: 34, color: nyx.muted),
            const SizedBox(height: 10),
            Text(
              NyxStrings.tr(context, '暂无生图配置', 'No image generation profiles'),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(NyxStrings.tr(context, '添加接口', 'Add endpoint')),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.profile,
    required this.selected,
    required this.onSelect,
    required this.onEdit,
    required this.onDelete,
  });

  final ImageGenerationProfile profile;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onSelect,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: nyx.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? nyx.accent : nyx.border.withValues(alpha: 0.7),
            width: selected ? 1.4 : 0.8,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 20,
                color: selected ? nyx.accent : nyx.muted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            profile.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (!profile.isReady) ...[
                          const SizedBox(width: 6),
                          Text(
                            NyxStrings.tr(context, '未完善', 'Incomplete'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${profile.protocol.label}${profile.modelId.trim().isEmpty ? '' : ' · ${profile.modelId.trim()}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: nyx.muted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: NyxStrings.tr(context, '编辑', 'Edit'),
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 19),
              ),
              IconButton(
                tooltip: NyxStrings.of(context).delete,
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline_rounded, size: 19),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

