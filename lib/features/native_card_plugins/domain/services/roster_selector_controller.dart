// 角色/团队选择插件的会话状态：在场队员增删、上场人数约束、编队变量同步与在场角色摘要片段。
import '../../../plugins/domain/extensions/nyx_plugin_extensions.dart';
import '../../../plugins/domain/services/nyx_plugin_sdk.dart';
import '../models/roster_selector_config.dart';
import 'native_card_json.dart';
import 'native_card_plugin_runtime.dart';

final class RosterSelectorController
    extends NativeCardPluginRuntime<RosterSelectorConfig> {
  RosterSelectorController(super.nyx);

  static const injectPromptSetting = 'injectPrompt';

  /// 会话设置关闭注入时不向请求追加在场角色摘要。
  bool get injectPrompt => settings[injectPromptSetting] != false;

  /// 当前在场队员 ID，按加入顺序。
  List<String> party = const [];

  @override
  String get configAlias => 'nyx.roster_selector';

  @override
  RosterSelectorConfig parseConfig(Object raw) => RosterSelectorConfig.parse(raw);

  @override
  Future<void> start() async {
    // 规则或其他插件改写编队变量后保持面板一致。
    listen('chat.reply.completed', _syncFromVariables);
    await super.start();
  }

  @override
  Future<void> onConfigLoaded() async {
    party = const [];
    if (config == null) return;
    await _syncFromVariables(render: false);
  }

  Future<void> _syncFromVariables({bool render = true}) async {
    final config = this.config;
    if (config == null) return;
    final scope = await nyx.variables.readScope(NyxVariableScope.chat);
    if (disposed) return;
    final raw = readVariablePath(scope, config.partyVariable);
    final next = raw is List ? _normalize(config, raw) : config.defaultParty;
    if (_same(next, party)) return;
    party = next;
    if (render) {
      this.render();
      notify();
    }
  }

  /// 锁定成员在前、去重、过滤未知 ID 并截断到上限。
  static List<String> _normalize(RosterSelectorConfig config, Iterable<Object?> ids) {
    final result = <String>[...config.lockedIds];
    for (final id in ids) {
      if (id is String && config.member(id) != null && !result.contains(id)) {
        result.add(id);
      }
    }
    return List.unmodifiable(result.take(config.maxActive));
  }

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  bool get full => config != null && party.length >= config!.maxActive;

  bool canToggle(String id) {
    final config = this.config;
    final member = config?.member(id);
    if (config == null || member == null || member.locked) return false;
    if (party.contains(id)) return party.length > config.minActive;
    return !full;
  }

  Future<void> toggle(String id) {
    if (!canToggle(id)) return Future.value();
    final next = party.contains(id)
        ? [for (final m in party) if (m != id) m]
        : [...party, id];
    return setParty(next);
  }

  Future<void> setParty(List<String> ids) async {
    final config = this.config;
    if (config == null) return;
    final next = _normalize(config, ids);
    if (next.length < config.minActive) return;
    await commit(() async {
      await updateChatVariables((scope) {
        writeVariablePath(scope, config.partyVariable, next);
        if (config.partyNamesVariable case final key?) {
          writeVariablePath(scope, key, [for (final id in next) config.member(id)!.name]);
        }
      });
      party = next;
    });
  }

  /// 在场角色摘要；无人在场时为 null。
  String? promptFragment() {
    final config = this.config;
    if (config == null || party.isEmpty) return null;
    final lines = <String>[];
    for (final id in party) {
      final member = config.member(id);
      if (member == null) continue;
      final head = [
        member.name,
        if (member.role case final role?) '（$role）',
      ].join();
      final stats = member.stats.entries.map((e) => '${e.key} ${e.value}').join('，');
      lines.add('- $head${stats.isEmpty ? '' : '：$stats'}');
      if (member.summary case final summary?) lines.add('  $summary');
    }
    return '[${config.promptHeader}]\n${lines.join('\n')}';
  }

  String summary() {
    final config = this.config;
    if (config == null) return '';
    return [for (final id in party) ?config.member(id)?.name].join('、');
  }
}

final class RosterSelectorPromptProcessor implements NyxPromptProcessor {
  RosterSelectorPromptProcessor(this.controller);
  final RosterSelectorController controller;

  @override
  String get id => 'roster-party';
  @override
  int get priority => 15;

  @override
  List<String> process(List<String> fragments) {
    final fragment = controller.disposed || !controller.injectPrompt
        ? null
        : controller.promptFragment();
    return fragment == null ? fragments : [...fragments, fragment];
  }
}
