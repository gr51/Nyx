// 工坊图像生成配置页：管理多套图像后端，支持从现有文本模型一键复用连接与自动获取远端模型列表。
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/features/model_settings/data/services/model_catalog_client.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';

import '../../domain/models/image_generation_config.dart';
import '../../domain/models/image_generation_protocol.dart';
import '../../domain/repositories/image_generation_repository.dart';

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

class _ImageProfileEditorSheet extends StatefulWidget {
  const _ImageProfileEditorSheet({
    this.existing,
    this.textProviders = const [],
  });

  final ImageGenerationProfile? existing;
  final List<ModelProvider> textProviders;

  @override
  State<_ImageProfileEditorSheet> createState() =>
      _ImageProfileEditorSheetState();
}

class _ImageProfileEditorSheetState extends State<_ImageProfileEditorSheet> {
  static const _catalogClient = ModelCatalogClient();

  late ImageGenerationProtocol _protocol;
  late ImageAspectRatio _aspectRatio;
  late final TextEditingController _name;
  late final TextEditingController _baseUrl;
  late final TextEditingController _apiKey;
  late final TextEditingController _modelId;
  late final TextEditingController _stylePrompt;
  late final TextEditingController _negativePrompt;
  late final TextEditingController _workflowJson;
  late final TextEditingController _timeoutSeconds;
  late int _maxRetries;
  bool _obscureKey = true;
  bool _fetchingModels = false;
  String? _fetchError;
  List<String> _discoveredModels = const [];
  String _workflowName = '';
  List<String> _workflowFiles = const [];
  bool _fetchingWorkflows = false;
  String? _workflowFetchError;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _protocol = e?.protocol ?? ImageGenerationProtocol.openAiImages;
    _aspectRatio = e?.defaultAspectRatio ?? ImageAspectRatio.landscape43;
    _name = TextEditingController(text: e?.name ?? _protocol.label);
    _baseUrl = TextEditingController(
      text: e?.baseUrl ?? _protocol.defaultBaseUrl,
    );
    _apiKey = TextEditingController(text: e?.apiKey ?? '');
    _modelId = TextEditingController(
      text: e?.modelId ?? _protocol.defaultModelId,
    );
    _stylePrompt = TextEditingController(text: e?.defaultStylePrompt ?? '');
    _negativePrompt = TextEditingController(
      text:
          e?.defaultNegativePrompt ??
          'lowres, bad anatomy, bad hands, text, error, missing fingers, blurry, watermark',
    );
    _workflowJson = TextEditingController(text: e?.customWorkflowJson ?? '');
    _workflowName = e?.workflowName ?? '';
    _timeoutSeconds = TextEditingController(
      text: (e?.timeoutSeconds ?? 120).toString(),
    );
    _maxRetries = (e?.maxRetries ?? 0).clamp(0, 5);
    if (_protocol == ImageGenerationProtocol.comfyUi) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _baseUrl.text.trim().isNotEmpty) {
          _fetchComfyWorkflows();
        }
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _baseUrl.dispose();
    _apiKey.dispose();
    _modelId.dispose();
    _stylePrompt.dispose();
    _negativePrompt.dispose();
    _workflowJson.dispose();
    _timeoutSeconds.dispose();
    super.dispose();
  }

  bool get _supportsModelDiscovery => switch (_protocol) {
    ImageGenerationProtocol.openAiImages ||
    ImageGenerationProtocol.openAiChatImage ||
    ImageGenerationProtocol.geminiNative ||
    ImageGenerationProtocol.volcengineSeedream ||
    ImageGenerationProtocol.sdWebUi => true,
    ImageGenerationProtocol.novelAi ||
    ImageGenerationProtocol.comfyUi => false,
  };

  void _changeProtocol(ImageGenerationProtocol next) {
    final prev = _protocol;
    setState(() {
      _protocol = next;
      _fetchError = null;
      _discoveredModels = const [];
      if (_name.text.trim().isEmpty || _name.text.trim() == prev.label) {
        _name.text = next.label;
      }
      if (_baseUrl.text.trim().isEmpty ||
          _baseUrl.text.trim() == prev.defaultBaseUrl) {
        _baseUrl.text = next.defaultBaseUrl;
      }
      if (_modelId.text.trim().isEmpty ||
          _modelId.text.trim() == prev.defaultModelId) {
        _modelId.text = next.defaultModelId;
      }
    });
  }

  Future<void> _pickTextProvider() async {
    final picked = await showModalBottomSheet<ModelProvider>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) =>
          _TextProviderPickerSheet(providers: widget.textProviders),
    );
    if (picked != null && mounted) {
      _importFromTextProvider(picked);
    }
  }

  void _importFromTextProvider(ModelProvider provider) {
    final s = NyxStrings.of(context);
    setState(() {
      _baseUrl.text = provider.baseUrl;
      _apiKey.text = provider.apiKey;
      if (_name.text.trim() == _protocol.label) {
        _name.text = s.text('${provider.name}（生图）', '${provider.name} (Image)');
      }
    });
    if (_supportsModelDiscovery) {
      _fetchModels();
    }
  }

  Future<void> _fetchModels() async {
    final s = NyxStrings.of(context);
    final baseUrl = _baseUrl.text.trim();
    if (baseUrl.isEmpty) {
      setState(
        () => _fetchError = s.text('请先填写接口地址', 'Please enter Base URL first'),
      );
      return;
    }
    setState(() {
      _fetchingModels = true;
      _fetchError = null;
    });
    try {
      List<String> ids;
      if (_protocol == ImageGenerationProtocol.sdWebUi) {
        ids = await _fetchSdWebUiModels(baseUrl);
      } else {
        final modelProtocol = _protocol == ImageGenerationProtocol.geminiNative
            ? ModelProtocol.geminiGenerateContent
            : ModelProtocol.openAiChat;
        ids = await _catalogClient.fetch(
          baseUrl: baseUrl,
          apiKey: _apiKey.text.trim(),
          protocol: modelProtocol,
        );
      }
      final sorted = _prioritizeImageModels(ids);
      if (!mounted) return;
      setState(() {
        _fetchingModels = false;
        _discoveredModels = sorted;
        if (sorted.isEmpty) {
          _fetchError = s.text('未发现可用模型', 'No available models found');
        }
      });
      if (sorted.isNotEmpty && mounted) {
        final picked = await _showModelPickerSheet(sorted);
        if (picked != null && mounted) {
          setState(() => _modelId.text = picked);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fetchingModels = false;
        _fetchError = s.text(
          '获取失败，请检查地址与密钥',
          'Failed to fetch. Check URL and API key.',
        );
      });
    }
  }

  Future<List<String>> _fetchSdWebUiModels(String baseUrl) async {
    final clean = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final resp = await http
        .get(Uri.parse('$clean/sdapi/v1/sd-models'))
        .timeout(const Duration(seconds: 12));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('HTTP ${resp.statusCode}');
    }
    final list = jsonDecode(resp.body);
    if (list is! List) return const [];
    return [
      for (final item in list)
        if (item is Map && (item['model_name'] ?? item['title']) != null)
          '${item['model_name'] ?? item['title']}',
    ];
  }

  Future<void> _fetchComfyWorkflows() async {
    final s = NyxStrings.of(context);
    final baseUrl = _baseUrl.text.trim();
    if (baseUrl.isEmpty) {
      setState(
        () => _workflowFetchError = s.text(
          '请先填写接口地址',
          'Please enter Base URL first',
        ),
      );
      return;
    }
    final clean = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    setState(() {
      _fetchingWorkflows = true;
      _workflowFetchError = null;
    });
    try {
      final apiKey = _apiKey.text.trim();
      final resp = await http
          .get(
            Uri.parse('$clean/api/userdata?dir=nyx'),
            headers: apiKey.isEmpty
                ? null
                : {'Authorization': 'Bearer $apiKey'},
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw Exception('HTTP ${resp.statusCode}');
      }
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      final files = <String>[
        if (decoded is List)
          for (final item in decoded)
            if (item is String && item.endsWith('.json'))
              item.substring(0, item.length - 5),
      ];
      if (!mounted) return;
      setState(() {
        _fetchingWorkflows = false;
        _workflowFiles = files;
        if (files.isEmpty) {
          _workflowFetchError = s.text(
            'ComfyUI 的 nyx 目录下没有工作流',
            'No workflows found in the nyx folder',
          );
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fetchingWorkflows = false;
        _workflowFetchError = s.text('获取失败：$e', 'Failed to fetch: $e');
      });
    }
  }

  static bool _looksLikeImageModel(String id) {
    final lower = id.toLowerCase();
    return lower.contains('image') ||
        lower.contains('dall-e') ||
        lower.contains('flux') ||
        lower.contains('seedream') ||
        lower.contains('imagen') ||
        lower.contains('midjourney') ||
        lower.contains('mj') ||
        lower.contains('kolors') ||
        lower.contains('cogview') ||
        lower.contains('wanx') ||
        lower.contains('qwen-image') ||
        lower.contains('ideogram') ||
        lower.contains('recraft') ||
        lower.contains('stable-diffusion') ||
        lower.contains('sdxl') ||
        lower.contains('sd3');
  }

  List<String> _prioritizeImageModels(List<String> ids) {
    final imageFirst = <String>[];
    final others = <String>[];
    for (final id in ids) {
      if (_looksLikeImageModel(id)) {
        imageFirst.add(id);
      } else {
        others.add(id);
      }
    }
    return [...imageFirst, ...others];
  }

  Future<String?> _showModelPickerSheet(List<String> models) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _ImageModelPickerSheet(
        models: models,
        selected: _modelId.text.trim(),
        isImageModel: _looksLikeImageModel,
      ),
    );
  }

  void _submit() {
    final id =
        widget.existing?.id ??
        'img-profile-${DateTime.now().millisecondsSinceEpoch}';
    final parsedTimeout = int.tryParse(_timeoutSeconds.text.trim());
    final timeoutSeconds = (parsedTimeout ?? 120).clamp(15, 600);
    Navigator.pop(
      context,
      ImageGenerationProfile(
        id: id,
        name: _name.text.trim().isEmpty ? _protocol.label : _name.text.trim(),
        protocol: _protocol,
        baseUrl: _baseUrl.text.trim(),
        apiKey: _apiKey.text.trim(),
        modelId: _modelId.text.trim(),
        defaultAspectRatio: _aspectRatio,
        defaultStylePrompt: _stylePrompt.text.trim(),
        defaultNegativePrompt: _negativePrompt.text.trim(),
        customWorkflowJson: _workflowJson.text.trim(),
        workflowName: _workflowName,
        timeoutSeconds: timeoutSeconds,
        maxRetries: _maxRetries,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.88;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxSheetHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: nyx.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.auto_awesome_outlined,
                    size: 18,
                    color: nyx.accent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.existing == null
                            ? s.text('新增生图接口', 'Add Image Endpoint')
                            : s.text('编辑生图接口', 'Edit Image Endpoint'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        _protocol.label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: nyx.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: s.cancel,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: nyx.border.withValues(alpha: 0.6)),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _EditorSectionCard(
                    title: s.text('接口协议', 'Protocol'),
                    trailing: widget.textProviders.isEmpty
                        ? null
                        : TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                            ),
                            onPressed: _pickTextProvider,
                            icon: const Icon(Icons.link_rounded, size: 15),
                            label: Text(
                              s.text('复用模型连接', 'Reuse model'),
                              style: theme.textTheme.labelMedium,
                            ),
                          ),
                    child: DropdownButtonFormField<ImageGenerationProtocol>(
                      initialValue: _protocol,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                      ),
                      items: [
                        for (final p in ImageGenerationProtocol.values)
                          DropdownMenuItem<ImageGenerationProtocol>(
                            value: p,
                            child: Text(p.label),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) _changeProtocol(value);
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  _EditorSectionCard(
                    title: s.text('连接配置', 'Connection'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _name,
                          decoration: InputDecoration(
                            labelText: s.text('配置名称', 'Name'),
                            filled: true,
                            fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _baseUrl,
                          decoration: InputDecoration(
                            labelText: 'Base URL',
                            hintText: 'https://api.openai.com/v1',
                            filled: true,
                            fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _apiKey,
                          obscureText: _obscureKey,
                          decoration: InputDecoration(
                            labelText: 'API Key',
                            filled: true,
                            fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                            suffixIcon: IconButton(
                              onPressed: () =>
                                  setState(() => _obscureKey = !_obscureKey),
                              icon: Icon(
                                _obscureKey
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 19,
                              ),
                            ),
                          ),
                        ),
                        if (!_protocol.supportsCustomWorkflow) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: _modelId,
                            decoration: InputDecoration(
                              labelText: s.text('模型 ID', 'Model ID'),
                              hintText:
                                  'gpt-image-1 / gemini-2.5-flash-image-preview',
                              filled: true,
                              fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                              suffixIcon: _supportsModelDiscovery
                                  ? Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: TextButton.icon(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                          ),
                                        ),
                                        onPressed: _fetchingModels
                                            ? null
                                            : _fetchModels,
                                        icon: _fetchingModels
                                            ? const SizedBox(
                                                width: 13,
                                                height: 13,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : const Icon(
                                                Icons.refresh_rounded,
                                                size: 16,
                                              ),
                                        label: Text(
                                          _discoveredModels.isEmpty
                                              ? s.text('拉取', 'Fetch')
                                              : s.text('选择', 'Pick'),
                                        ),
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                          if (_fetchError != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              _fetchError!,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.error,
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _EditorSectionCard(
                    title: s.text('画面与风格', 'Output & Style'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          s.text('默认画幅比例', 'Default aspect ratio'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: nyx.muted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final r in ImageAspectRatio.values)
                              _PillOption(
                                label: r.label,
                                selected: _aspectRatio == r,
                                onTap: () => setState(() => _aspectRatio = r),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _stylePrompt,
                          decoration: InputDecoration(
                            labelText: s.text('默认画风提示词', 'Default style'),
                            hintText: s.text(
                              '日系动漫插画，干净线条，柔和光影',
                              'Anime illustration, clean lineart, soft lighting',
                            ),
                            filled: true,
                            fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                          ),
                          minLines: 1,
                          maxLines: 1,
                        ),
                        if (_protocol.supportsNegativePrompt) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: _negativePrompt,
                            decoration: InputDecoration(
                              labelText: s.text(
                                '默认负面提示词',
                                'Default negative prompt',
                              ),
                              filled: true,
                              fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                            ),
                            maxLines: 2,
                          ),
                        ],
                        if (_protocol.supportsCustomWorkflow) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  key: ValueKey('workflow-$_workflowName'),
                                  initialValue: _workflowName.isEmpty
                                      ? null
                                      : _workflowName,
                                  decoration: InputDecoration(
                                    labelText: s.text(
                                      'ComfyUI 工作流',
                                      'ComfyUI workflow',
                                    ),
                                    hintText: s.text(
                                      '点击右侧刷新获取',
                                      'Tap refresh to load',
                                    ),
                                    filled: true,
                                    fillColor: nyx.surfaceAlt.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                  items: [
                                    if (_workflowName.isNotEmpty &&
                                        !_workflowFiles.contains(_workflowName))
                                      DropdownMenuItem<String>(
                                        value: _workflowName,
                                        child: Text(
                                          _workflowName,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    for (final name in _workflowFiles)
                                      DropdownMenuItem<String>(
                                        value: name,
                                        child: Text(
                                          name,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                  onChanged: (value) {
                                    if (value != null) {
                                      setState(() => _workflowName = value);
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (_workflowName.isNotEmpty)
                                IconButton(
                                  tooltip: s.text(
                                    '清空已选工作流',
                                    'Clear selected workflow',
                                  ),
                                  onPressed: () =>
                                      setState(() => _workflowName = ''),
                                  icon: const Icon(Icons.clear),
                                ),
                              IconButton(
                                tooltip: s.text(
                                  '获取工作流列表',
                                  'Refresh workflows',
                                ),
                                onPressed: _fetchingWorkflows
                                    ? null
                                    : _fetchComfyWorkflows,
                                icon: _fetchingWorkflows
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.refresh),
                              ),
                            ],
                          ),
                          if (_workflowFetchError != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              _workflowFetchError!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.error,
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          TextField(
                            controller: _workflowJson,
                            decoration: InputDecoration(
                              labelText: s.text(
                                '备用：工作流 JSON',
                                'Fallback: workflow JSON',
                              ),
                              hintText:
                                  '{{prompt}} / {{negative}} / {{ref_image_1}}',
                              filled: true,
                              fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                            ),
                            minLines: 2,
                            maxLines: 5,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _EditorSectionCard(
                    title: s.text('请求与稳定性', 'Reliability'),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _timeoutSeconds,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: s.text('超时（秒）', 'Timeout (s)'),
                              hintText: '120',
                              filled: true,
                              fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: _maxRetries,
                            decoration: InputDecoration(
                              labelText: s.text('失败重试', 'Retries'),
                              filled: true,
                              fillColor: nyx.surfaceAlt.withValues(alpha: 0.5),
                            ),
                            items: [
                              for (var i = 0; i <= 5; i++)
                                DropdownMenuItem<int>(
                                  value: i,
                                  child: Text(
                                    i == 0
                                        ? s.text('不重试', 'None (0)')
                                        : s.text('$i 次', '$i'),
                                  ),
                                ),
                            ],
                            onChanged: (value) {
                              if (value != null) {
                                setState(() => _maxRetries = value);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: nyx.border.withValues(alpha: 0.6)),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, bottom + 16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(s.cancel),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _submit,
                    child: Text(s.save),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EditorSectionCard extends StatelessWidget {
  const _EditorSectionCard({
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: nyx.border.withValues(alpha: 0.7), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _PillOption extends StatelessWidget {
  const _PillOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Material(
      color: selected ? nyx.accent.withValues(alpha: 0.14) : nyx.surfaceAlt,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? nyx.accent : nyx.border.withValues(alpha: 0.7),
              width: selected ? 1.2 : 0.8,
            ),
          ),
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: selected ? nyx.accent : nyx.text,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _ImageModelPickerSheet extends StatefulWidget {
  const _ImageModelPickerSheet({
    required this.models,
    required this.selected,
    required this.isImageModel,
  });

  final List<String> models;
  final String selected;
  final bool Function(String id) isImageModel;

  @override
  State<_ImageModelPickerSheet> createState() => _ImageModelPickerSheetState();
}

class _ImageModelPickerSheetState extends State<_ImageModelPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.models
        : [
            for (final m in widget.models)
              if (m.toLowerCase().contains(q)) m,
          ];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.68,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                hintText: NyxStrings.tr(context, '搜索模型', 'Search models'),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
              itemCount: filtered.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final id = filtered[index];
                final isSelected = id == widget.selected;
                final recommended = widget.isImageModel(id);
                return ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  selected: isSelected,
                  selectedTileColor: nyx.accent.withValues(alpha: 0.1),
                  title: Text(
                    id,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: isSelected
                          ? FontWeight.w600
                          : FontWeight.normal,
                    ),
                  ),
                  trailing: recommended
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: nyx.accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            NyxStrings.tr(context, '图像', 'Image'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: nyx.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      : null,
                  onTap: () => Navigator.pop(context, id),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TextProviderPickerSheet extends StatefulWidget {
  const _TextProviderPickerSheet({required this.providers});

  final List<ModelProvider> providers;

  @override
  State<_TextProviderPickerSheet> createState() =>
      _TextProviderPickerSheetState();
}

class _TextProviderPickerSheetState extends State<_TextProviderPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.providers
        : [
            for (final p in widget.providers)
              if (p.name.toLowerCase().contains(q) ||
                  p.baseUrl.toLowerCase().contains(q))
                p,
          ];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.62,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                hintText: NyxStrings.tr(
                  context,
                  '搜索已有连接名称或地址',
                  'Search existing connection name or URL',
                ),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
              itemCount: filtered.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final p = filtered[index];
                return ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  title: Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    p.baseUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                  onTap: () => Navigator.pop(context, p),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
