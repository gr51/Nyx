// 绑定当前会话身份的设置导航，不打开工坊的全局配置或资产编辑页。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/character_worldbook.dart';

import 'package:nyx/features/personas/data/repositories/local_persona_avatar_repository.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/repositories/persona_avatar_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_avatar.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_avatar_image.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import '../pages/chat_plugins_page.dart';
import '../pages/chat_resource_picker.dart';

import '../pages/chat_appearance_page.dart';
import '../pages/chat_session_note_page.dart';
import '../pages/chat_story_script_page.dart';
import '../pages/chat_sampling_page.dart';
import '../pages/chat_character_overrides_page.dart';
import '../view_models/chat_view_model.dart';
import '../widgets/chat_appearance_scope.dart';
import '../widgets/chat_greeting_picker.dart';
import '../widgets/chat_model_picker.dart';
import '../widgets/chat_worldbook_settings_dialog.dart';
import '../widgets/chat_persona_picker.dart';
import '../widgets/chat_session_save_status.dart';
import '../../domain/models/chat_appearance_overrides.dart';

abstract final class ChatSessionSettingsRoutes {
  static Future<void> openSampling({required BuildContext context,
    required ChatViewModel model, required NyxAppearance defaults}) async {
    final token = model.captureSettings();
    if (token == null || !model.canChangeModel) return;
    final session = model.currentSession!;
    final initial = session.samplingOverrides;
    var expected = initial;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
      ListenableBuilder(listenable: model, builder: (context, _) {
        if (!model.isSettingsCurrent(token)) return Scaffold(appBar: AppBar(), body: const Center(child: Text('会话已切换')));
        return ChatAppearanceScope(defaults: defaults, overrides: session.appearanceOverrides,
          child: ChatSamplingPage(initial: initial, canApply: model.canChangeModel, onApply: (value) async {
            final saved = await model.setSamplingOverrides(token, value, expected: expected);
            if (model.isSettingsCurrent(token) && session.samplingOverrides == value) expected = value;
            return saved;
          }));
      })));
  }

  static Future<void> openCharacterOverrides({required BuildContext context,
    required ChatViewModel model, required NyxAppearance defaults}) async {
    final token = model.captureSettings();
    if (token == null || !model.canChangeModel) return;
    final session = model.currentSession!;
    final initial = session.characterOverrides;
    var expected = initial;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
      ListenableBuilder(listenable: model, builder: (context, _) {
        if (!model.isSettingsCurrent(token)) {
          return Scaffold(appBar: AppBar(), body: const Center(child: Text('会话已切换')));
        }
        return ChatAppearanceScope(defaults: defaults, overrides: session.appearanceOverrides,
          child: ChatCharacterOverridesPage(character: session.character, initial: initial,
            canApply: model.canChangeModel, onApply: (value) async {
              final saved = await model.setCharacterOverrides(token, value, expected: expected);
              if (model.isSettingsCurrent(token) && session.characterOverrides == value) expected = value;
              return saved;
            }));
      })));
  }

  static Future<void> openSessionNote({
    required BuildContext context,
    required ChatViewModel model,
    required NyxAppearance defaults,
  }) async {
    final token = model.captureSettings();
    if (token == null) return;
    var expected = model.sessionNote;
    final initial = expected;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          if (!model.isSettingsCurrent(token)) {
            return const Scaffold(body: SafeArea(child: Center(child: Text('会话已切换'))));
          }
          return ChatAppearanceScope(
            defaults: defaults, overrides: model.currentSession!.appearanceOverrides,
            child: ChatSessionNotePage(
              initial: initial, canSave: model.canChangeModel,
              onSave: (value) async {
                final saved = await model.setSessionNote(token, value, expected: expected);
                if (!model.isSettingsCurrent(token)) return '会话已切换';
                if (model.sessionNote == value) expected = value;
                return saved ? null : '备注未保存或已变化，请重试';
              },
            ),
          );
        },
      ),
    ));
  }

  static Future<void> openStoryScript({
    required BuildContext context,
    required ChatViewModel model,
    required NyxAppearance defaults,
  }) async {
    final token = model.captureSettings();
    if (token == null) return;
    var expected = model.storyScript;
    final initial = expected;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          if (!model.isSettingsCurrent(token)) {
            return const Scaffold(body: SafeArea(child: Center(child: Text('会话已切换'))));
          }
          return ChatAppearanceScope(
            defaults: defaults,
            overrides: model.currentSession!.appearanceOverrides,
            child: ChatStoryScriptPage(
              initial: initial,
              canSave: model.canChangeModel,
              onSave: (value) async {
                final saved = await model.setStoryScript(
                  token,
                  value,
                  expected: expected,
                );
                if (!model.isSettingsCurrent(token)) return '会话已切换';
                if (model.storyScript == value) expected = value;
                return saved ? null : '剧情剧本未保存或已变化，请重试';
              },
            ),
          );
        },
      ),
    ));
  }

  static Future<void> openGreeting({
    required BuildContext context,
    required ChatViewModel model,
    required NyxAppearance defaults,
  }) async {
    final token = model.captureSettings();
    if (token == null || !model.canChangeOpening) return;
    final initialAppearance = model.currentSession!.appearanceOverrides;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      sheetAnimationStyle: NyxMotion.reduced(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          final current = model.isSettingsCurrent(token);
          final session = current ? model.currentSession! : null;
          return ChatAppearanceScope(
            overrides: current
                ? session!.appearanceOverrides
                : initialAppearance,
            defaults: defaults,
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.65,
                child: current && model.canChangeOpening
                    ? ChatGreetingPicker(
                        choices: session!.openingChoices,
                        previews: [
                          for (var index = 0;
                              index < session.openingChoices.length;
                              index++)
                            session.previewOpening(index),
                        ],
                        selectedIndex: session.openingIndex,
                        onSelect: (index) {
                          if (model.selectOpening(token, index)) {
                            Navigator.of(context).pop();
                          }
                        },
                      )
                    : const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('当前会话无法更改开场白'),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }

  static Future<void> openModel({
    required BuildContext context,
    required ChatViewModel model,
    required ModelConnectionRepository repository,
    required NyxAppearance defaults,
  }) async {
    final token = model.captureSettings();
    if (token == null || !model.canChangeModel) return;
    final initialTarget = model.currentSession!.modelTarget;
    final initialAppearance = model.currentSession!.appearanceOverrides;
    final result = await showDialog<ChatModelSelectionResult>(
      context: context,
      builder: (_) => ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          final current = model.isSettingsCurrent(token);
          return ChatAppearanceScope(
            overrides: current
                ? model.currentSession!.appearanceOverrides
                : initialAppearance,
            defaults: defaults,
            child: current
                ? ChatModelPicker(
                    repository: repository,
                    initialTarget: initialTarget,
                  )
                : const Scaffold(
                    body: SafeArea(child: Center(child: Text('会话已切换'))),
                  ),
          );
        },
      ),
    );
    if (result != null) model.setModelTarget(token, result.target);
  }

  /// Chooses who the user is in this conversation. The personas themselves
  /// are only edited in the workshop.
  static Future<void> openPersona({
    required BuildContext context,
    required ChatViewModel model,
    required NyxAppearance defaults,
    PersonaRepository? personaRepository,
  }) async {
    final token = model.captureSettings();
    if (token == null || !model.canChangeModel) return;
    final initialAppearance = model.currentSession!.appearanceOverrides;
    const avatarRepository = LocalPersonaAvatarRepository();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      sheetAnimationStyle: NyxMotion.reduced(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => PersonaAvatarScope(
        repository: avatarRepository,
        child: ListenableBuilder(
          listenable: model,
          builder: (context, _) {
            final current = model.isSettingsCurrent(token);
            return ChatAppearanceScope(
              overrides: current
                  ? model.currentSession!.appearanceOverrides
                  : initialAppearance,
              defaults: defaults,
              child: current
                  ? ChatPersonaPicker(
                      library: model.personaLibrary,
                      selectedId: model.currentSession!.personaId,
                      unavailable: model.personasUnavailable,
                      onEditPersona: personaRepository == null
                          ? null
                          : (persona) => _editSessionPersona(
                              context,
                              model,
                              personaRepository,
                              avatarRepository,
                              persona,
                            ),
                      onSelect: (id) {
                        if (model.setPersona(token, id)) {
                          Navigator.of(context).pop();
                        }
                      },
                    )
                  : const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('会话已切换'),
                    ),
            );
          },
        ),
      ),
    );
  }

  static Future<void> _editSessionPersona(
    BuildContext context,
    ChatViewModel model,
    PersonaRepository repository,
    PersonaAvatarRepository avatarRepository,
    Persona persona,
  ) async {
    final nameController = TextEditingController(text: persona.name);
    final descController = TextEditingController(text: persona.description);
    var nextAvatarId = persona.avatarId;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => PersonaAvatarScope(
        repository: avatarRepository,
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('编辑人设'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      PersonaAvatar(
                        name: nameController.text.trim().isEmpty
                            ? persona.name
                            : nameController.text.trim(),
                        avatarId: nextAvatarId,
                        size: 52,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: () async {
                                try {
                                  final picked = await avatarRepository.pick();
                                  if (picked != null) {
                                    setDialogState(() => nextAvatarId = picked);
                                  }
                                } catch (_) {}
                              },
                              icon: const Icon(
                                Icons.photo_library_outlined,
                                size: 16,
                              ),
                              label: Text(
                                nextAvatarId == null ? '选择头像' : '更换头像',
                              ),
                            ),
                            if (nextAvatarId != null)
                              TextButton(
                                onPressed: () =>
                                    setDialogState(() => nextAvatarId = null),
                                child: const Text('清除'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(labelText: '名称'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descController,
                    minLines: 3,
                    maxLines: 6,
                    decoration: const InputDecoration(
                      labelText: '描述',
                      alignLabelWithHint: true,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('保存'),
              ),
            ],
          ),
        ),
      ),
    );
    final nextName = nameController.text.trim();
    final nextDesc = descController.text.trim();
    nameController.dispose();
    descController.dispose();
    if (saved != true || nextName.isEmpty) return;
    final library = await repository.load();
    final updated = Persona(
      id: persona.id,
      name: nextName,
      description: nextDesc,
      placement: persona.placement,
      depth: persona.depth,
      role: persona.role,
      avatarId: nextAvatarId,
      title: persona.title,
      lorebook: persona.lorebook,
      connections: persona.connections,
    );
    await repository.save(library.withPersona(updated));
    await model.refreshPersonas();
  }

  static Future<void> openAppearance({
    required BuildContext context,
    required ChatViewModel model,
    required NyxAppearance defaults,
    String? galgameDisabledReason,
  }) async {
    final token = model.captureSettings();
    if (token == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: model,
          builder: (context, _) {
            if (!model.isSettingsCurrent(token)) {
              return const Scaffold(
                body: SafeArea(child: Center(child: Text('会话已切换'))),
              );
            }
            final overrides = model.currentSession!.appearanceOverrides;
            final layoutOverride =
                galgameDisabledReason?.trim().isNotEmpty == true &&
                    ChatAppearanceAdapter.resolve(overrides, defaults).layout ==
                        NyxLayoutMode.galgame
                ? NyxLayoutMode.bubble
                : null;
            return ChatAppearanceScope(
              overrides: overrides,
              defaults: defaults,
              layoutOverride: layoutOverride,
              child: ChatAppearancePage(
                overrides: overrides,
                defaults: defaults,
                onChanged: (value) => model.setAppearance(token, value),
                enabled: model.canChangeAppearance,
                galgameDisabledReason: galgameDisabledReason,
                onBackgroundChanged: (selection) async {
                  if (!model.isSettingsCurrent(token)) return false;
                  final current =
                      model.currentSession!.appearanceOverrides ??
                      const ChatAppearanceOverrides.empty();
                  final next = selection == null
                      ? current.reset(ChatAppearanceField.backgroundImage)
                      : current.copyWith(backgroundImage: selection);
                  return model.setAppearance(token, next.isEmpty ? null : next);
                },
                saveStatus: model.currentSession!.saveFailed
                    ? ChatSessionSaveStatus(
                        session: model.currentSession!,
                        onRetry: () {
                          if (model.isSettingsCurrent(token)) {
                            model.retrySave(model.currentSession!.id);
                          }
                        },
                      )
                    : null,
              ),
            );
          },
        ),
      ),
    );
  }

  static Future<void> openPlugins({
    required BuildContext context,
    required ChatViewModel model,
    required PluginPackageRepository repository,
    required NyxAppearance defaults,
    NyxPluginRuntimeRegistry? Function()? pluginRegistry,
    String? requiredPluginId,
  }) async {
    final token = model.captureSettings();
    if (token == null) return;
    final initialAppearance = model.currentSession!.appearanceOverrides;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: model,
          builder: (context, _) {
            final current = model.isSettingsCurrent(token);
            return ChatAppearanceScope(
              overrides: current
                  ? model.currentSession!.appearanceOverrides
                  : initialAppearance,
              defaults: defaults,
              child: current
                  ? ChatPluginsPage(
                      key: ValueKey(token.epoch),
                      repository: repository,
                      registry: pluginRegistry?.call(),
                      requiredPluginId: requiredPluginId,
                      grants: model.currentSession!.pluginGrants,
                      canChange: model.canChangeResources,
                      onChanged: (values) => model.setPluginGrants(token, values),
                      generationPolicy: model.pluginGenerationPolicy,
                      canChangeGeneration: model.canChangePluginGenerationMode,
                      onGenerationModeChanged: (mode, {required expected}) =>
                          model.setPluginGenerationMode(
                            token,
                            mode,
                            expected: expected,
                          ),
                    )
                  : Scaffold(
                      appBar: AppBar(title: const Text('会话插件')),
                      body: const SafeArea(child: Center(child: Text('会话已切换'))),
                    ),
            );
          },
        ),
      ),
    );
  }

  static Future<void> openResource({
    required BuildContext context,
    required ChatViewModel model,
    required String title,
    required ResourceKind kind,
    required NyxAppearance defaults,
    Future<bool> Function(String)? onInsertQuickPhrase,
  }) async {
    final token = model.captureSettings();
    if (token == null) return;
    final session = model.currentSession!;
    final initialSelection = session.resources;
    final initialAppearance = session.appearanceOverrides;
    final sessionCharacterId = session.character.id;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: model,
          builder: (context, _) {
            final current = model.isSettingsCurrent(token);
            return ChatAppearanceScope(
              overrides: current
                  ? model.currentSession!.appearanceOverrides
                  : initialAppearance,
              defaults: defaults,
              child: current
                  ? ChatResourcePicker(
                      kind: kind,
                      onWorldbookSettings: kind != ResourceKind.worldbook ? null : () {
                        if (!model.isSettingsCurrent(token)) return;
                        final initial = model.currentSession!.worldbookSettings;
                        showDialog<void>(
                          context: context,
                          builder: (_) => ListenableBuilder(
                            listenable: model,
                            builder: (context, _) => ChatWorldbookSettingsDialog(
                              initial: initial,
                              canChange: model.isSettingsCurrent(token) && model.canChangeResources,
                              onApply: (value) => model.setWorldbookSettings(token, value),
                            ),
                          ),
                        );
                      },
                      title: title,
                      repository: model.resources,
                      initialSelection: initialSelection,
                      characterId: sessionCharacterId,
                      characterWorldbookId: characterWorldbookId(
                        sessionCharacterId,
                      ),
                      enabledQuickPhraseIds:
                          model.currentSession!.resources.quickPhraseIds,
                      canChange: model.canChangeResources,
                      onConfirm: (value) {
                        if (!model.isSettingsCurrent(token)) return false;
                        // Commit only this selector, preserving changes to the
                        // other resource kinds made while the page was open.
                        final latest = model.currentSession!.resources;
                        final next = switch (kind) {
                          ResourceKind.preset => latest.withPreset(
                            value.presetMode,
                            value.presetId,
                          ),
                          ResourceKind.worldbook =>
                            latest
                                .withIds(kind, value.idsFor(kind))
                                .withCharacterWorldbook(
                                  value.characterWorldbookId,
                                ),
                          _ => latest.withIds(kind, value.idsFor(kind)),
                        };
                        return model.setResources(token, next);
                      },
                      onInsertQuickPhrase: onInsertQuickPhrase == null
                          ? null
                          : (id) async {
                              if (!model.isSettingsCurrent(token)) return false;
                              return onInsertQuickPhrase(id);
                            },
                    )
                  : Scaffold(
                      appBar: AppBar(title: Text('会话$title')),
                      body: const SafeArea(child: Center(child: Text('会话已切换'))),
                    ),
            );
          },
        ),
      ),
    );
  }
}
