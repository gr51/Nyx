// 持有原生卡蓝图、只读 HUD、脚本面板与规则适配，向聊天页提供通用会话贡献。
import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/services/chat_rule_evaluation.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/stories/presentation/services/chat_session_contribution.dart';
import 'package:nyx/features/stories/presentation/services/nyx_card_native_plugin_adapter.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_session_settings_token.dart';

import '../widgets/native_card_diagnostics.dart';
import '../widgets/native_card_rule_notices.dart';
import '../widgets/native_card_script_panel.dart';
import 'native_card_rule_authorization.dart';

final class NativeCardSessionContribution extends ChatSessionContribution {
  NativeCardSessionContribution(this.owner);

  final ChatSessionContributionContext owner;
  late final _rules = NativeCardRuleAuthorization(
    owner,
    isCurrent: () => !_disposed && owner.isCurrent(),
  );
  ChatSession? _session;
  CharacterCard? _character;
  CharacterNativeBlueprintRepository? _repository;
  ChatSessionSettingsToken? _settings;
  Future<NyxCardNativeBlueprint?>? _blueprint;
  ChatNativePluginRegistration? _registration;
  List<NyxCardNativeDiagnostic> _diagnostics = const [];
  int _load = 0;
  bool _disposed = false;

  // 固定的首方只读入口；卡片只提供显示声明，不声明插件权限。
  static final _hudRelease = NyxPluginRelease(
    manifest: PluginManifestV2(
      id: NyxCardNativePluginAdapter.pluginId,
      name: 'NyxCard 状态栏',
      version: '1.0.0',
      minAppVersion: '1.0.0',
      contributions: PluginContributionManifest(
        slots: const {PluginSlotId.chatStatusHud},
        permissions: const {'variables.read', 'ui.render'},
      ),
    ),
    digest: sha256.convert('nyx:card-native-hud:1.0.0'.codeUnits).toString(),
  );

  bool _isCurrent(int load) {
    final settings = _settings;
    return !_disposed &&
        owner.isCurrent() &&
        _load == load &&
        identical(owner.model.currentSession, _session) &&
        identical(owner.model.currentSession?.character, _character) &&
        identical(owner.characters(), _repository) &&
        settings != null &&
        owner.model.isSettingsCurrent(settings);
  }

  @override
  List<ChatNativePluginRegistration> get registrations =>
      _isCurrent(_load) ? [?_registration] : const [];

  @override
  int get diagnosticCount => _isCurrent(_load) ? _diagnostics.length : 0;

  @override
  void synchronize() {
    if (_disposed) return;
    final model = owner.model;
    final settings = owner.isCurrent() ? model.captureSettings() : null;
    final session = settings == null ? null : model.currentSession;
    final Object? characters = owner.characters();
    final repository = characters is CharacterNativeBlueprintRepository
        ? characters
        : null;
    if (identical(_session, session) &&
        identical(_character, session?.character) &&
        identical(_repository, repository) &&
        _settings?.epoch == settings?.epoch) {
      return;
    }
    _session = session;
    _character = session?.character;
    _repository = repository;
    _settings = settings;
    _blueprint = null;
    _registration = null;
    _diagnostics = const [];
    final load = ++_load;
    if (session == null ||
        repository == null ||
        session.character.format != CharacterCardFormat.nyxCard) {
      return;
    }
    final pending = repository.loadNativeBlueprint(session.character.id);
    _blueprint = pending;
    unawaited(_publishBlueprint(load, pending));
  }

  Future<void> _publishBlueprint(
    int load,
    Future<NyxCardNativeBlueprint?> pending,
  ) async {
    final NyxCardNativeBlueprint? blueprint;
    try {
      blueprint = await pending;
    } on Exception {
      return;
    }
    if (!_isCurrent(load) || blueprint == null) return;
    _diagnostics = blueprint.diagnostics.toList(growable: false);
    if (blueprint.statusHud.isNotEmpty) {
      _registration = NyxCardNativePluginAdapter(blueprint: blueprint)
          .registration(
            release: _hudRelease,
            readProjectedState: () => _isCurrent(load)
                ? ChatRuleEvaluation.projectedVariables(
                    owner.model.currentSession!,
                  )
                : const {},
            changes: owner.model,
            isCurrent: () => _isCurrent(load),
          );
    }
    if (_diagnostics.isNotEmpty || _registration != null) notifyListeners();
  }

  @override
  Future<RulePack?> readRules(ChatSession session) async {
    synchronize();
    if (!identical(_session, session) || !_isCurrent(_load)) return null;
    final load = _load;
    final blueprint = await _blueprint;
    return _isCurrent(load) ? blueprint?.rulePack : null;
  }

  @override
  Future<bool> authorizeRules(ChatSession session, RulePack pack) =>
      _rules.authorize(session, pack);

  @override
  void showDiagnostics(BuildContext context) {
    if (_isCurrent(_load)) {
      unawaited(showNativeCardDiagnostics(context, _diagnostics));
    }
  }

  @override
  Widget? buildComposer(BuildContext context, ChatNativePluginHost host) {
    final session = _session;
    final pending = _blueprint;
    final Object? repository = owner.characters();
    if (!_isCurrent(_load) ||
        !host.isCurrent ||
        session == null ||
        pending == null ||
        repository is! CharacterNativeScriptRepository) {
      return null;
    }
    return NativeCardScriptPanel(
      key: ValueKey('native-card-script:${session.id}'),
      host: host,
      model: owner.model,
      characterId: session.character.id,
      name: session.character.name,
      blueprint: pending,
      repository: repository,
    );
  }

  @override
  Widget wrapConversation(BuildContext context, Widget child) =>
      NativeCardRuleNotices(model: owner.model, child: child);

  @override
  void dispose() {
    _disposed = true;
    _load++;
    _session = null;
    _character = null;
    _repository = null;
    _settings = null;
    _blueprint = null;
    _registration = null;
    _diagnostics = const [];
    super.dispose();
  }
}
