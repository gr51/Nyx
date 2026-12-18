// 持有外壳的可重建状态，统一管理备份写入者注册、首屏加载与清理。
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/features/appearance/domain/repositories/appearance_repository.dart';
import 'package:nyx/features/appearance/domain/repositories/background_image_repository.dart';
import 'package:nyx/features/appearance/domain/repositories/custom_style_repository.dart';
import 'package:nyx/features/appearance/presentation/view_models/background_image_view_model.dart';
import 'package:nyx/features/appearance/presentation/view_models/custom_style_view_model.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_validation.dart';
import 'package:nyx/features/onboarding/domain/repositories/onboarding_repository.dart';
import 'package:nyx/features/onboarding/presentation/view_models/onboarding_view_model.dart';
import 'package:nyx/features/plugins/data/services/application_plugin_imports.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:flutter/foundation.dart' show Listenable;

import 'app_memory_services.dart';

import '../data/chat_persistence_owner.dart';
import 'package:nyx/features/plugins/domain/extensions/native_status_hud_source.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/services/plugin_card_configs.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';
import '../theme/nyx_appearance_controller.dart';

/// 启动与备份恢复走同一套装配；聊天页面仍持有各自的会话状态。
final class AppShellScope {
  AppShellScope({
    required AppearanceRepository? appearanceRepository,
    required BackgroundImageRepository backgroundImageRepository,
    required CustomStyleRepository customStyleRepository,
    required OnboardingRepository onboardingRepository,
    required CharacterRepository characters,
    required ModelConnectionRepository connections,
    TableRepository? tables,
    RuleRepository? rules,
    CardStorageRepository? cardStorage,
    required this.plugins,
    required PluginSessionStateRepository pluginStates,
  }) : appearance = NyxAppearanceController(repository: appearanceRepository),
       pluginImports = ApplicationPluginImports(plugins, pluginStates),
       memoryVectors = AppMemoryServices(connections: connections),
       backgrounds = BackgroundImageViewModel(backgroundImageRepository),
       customStyle = CustomStyleViewModel(repository: customStyleRepository),
       chatPersistence = ChatPersistenceOwner(
         tables: tables,
         rules: rules,
         cardStorage: cardStorage,
       ),
       onboarding = OnboardingViewModel(
         repository: onboardingRepository,
         characters: characters,
         loadConfiguredModel: () async {
           final configuration = await connections.loadConfiguration();
           ModelConfigurationValidation.check(configuration);
           return configuration.label(configuration.currentTarget);
         },
       );

  final AppMemoryServices memoryVectors;
  final NyxAppearanceController appearance;
  final BackgroundImageViewModel backgrounds;
  final CustomStyleViewModel customStyle;
  final ChatPersistenceOwner chatPersistence;
  final OnboardingViewModel onboarding;
  final PluginInstallationRepository plugins;
  final ApplicationPluginImports pluginImports;

  Listenable get pluginChanges => _PluginInstallationListenable(plugins);

  final _unregisterWriters = <void Function()>[];

  void registerWriters(
    void Function() Function(BackupWriterLifecycleOwner) register,
  ) {
    for (final owner in <BackupWriterLifecycleOwner>[
      appearance,
      backgrounds,
      customStyle,
      chatPersistence,
      pluginImports,
    ]) {
      _unregisterWriters.add(register(owner));
    }
  }

  Future<void> load({Future<void>? entranceReady}) async {
    await Future.wait<void>([
      onboarding.load(),
      pluginImports.load(),
      appearance.ready,
      backgrounds.ready,
      customStyle.load(),
      ?entranceReady,
    ]);
  }

  Future<void> dispose() async {
    pluginImports.dispose();
    NyxReplyVariableProjections.instance.clear();
    ReplyVariableProjection.clear();
    NativeStatusHudSources.instance.clear();
    NativeCardPluginConfigs.instance.clear();
    // 新作用域加载失败时，注册表仍会收尾已接收的 I/O，但不能恢复这些缓存。
    for (final unregister in _unregisterWriters) {
      unregister();
    }
    _unregisterWriters.clear();
    onboarding.dispose();
    appearance.dispose();
    backgrounds.dispose();
    customStyle.dispose();
    await memoryVectors.close();
    await chatPersistence.close();
  }
}

final class _PluginInstallationListenable implements Listenable {
  const _PluginInstallationListenable(this._repository);

  final PluginInstallationRepository _repository;

  @override
  void addListener(void Function() listener) => _repository.addListener(listener);

  @override
  void removeListener(void Function() listener) =>
      _repository.removeListener(listener);
}
