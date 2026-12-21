// 将已激活的公开插件扩展接到领域消费者，并按注册身份同步撤销，避免失败启动污染全局目录。
import 'package:nyx/domain/models/status_hud_item.dart';
import 'package:nyx/domain/services/rule_import_interpreter.dart';

import '../extensions/native_status_hud_source.dart';
import '../extensions/nyx_plugin_extensions.dart';

/// 只由会话注册表持有；插件本身不接触进程级登记表。
final class PluginDomainExtensionBindings {
  PluginDomainExtensionBindings({
    required this.sessionId,
    required this.isCurrent,
  }) : _owner = 'plugin-extension-${++_serial}';

  static int _serial = 0;
  final String sessionId;
  final bool Function() isCurrent;
  final String _owner;
  final _published = <String, Object>{};
  final _revoke = <String, void Function()>{};

  void synchronize({
    required Map<String, NyxReplyVariableProjection> projections,
    required Map<String, RuleImportBlockInterpreter> interpreters,
    required Map<String, NativeStatusHudSource> hudSources,
  }) {
    final desired = <String, Object>{
      for (final entry in projections.entries) 'projection:${entry.key}': entry.value,
      for (final entry in interpreters.entries) 'interpreter:${entry.key}': entry.value,
      for (final entry in hudSources.entries) 'hud:${entry.key}': entry.value,
    };
    for (final key in _published.keys.toList()) {
      if (identical(_published[key], desired[key])) continue;
      _revoke.remove(key)?.call();
      _published.remove(key);
    }
    for (final entry in desired.entries) {
      if (_published.containsKey(entry.key)) continue;
      final owner = '$_owner:${entry.key}';
      final value = entry.value;
      var registered = true;
      bool current() => registered && isCurrent();
      switch (value) {
        case NyxReplyVariableProjection():
          _revoke[entry.key] = NyxReplyVariableProjections.instance.register(
            owner: owner,
            sessionId: sessionId,
            projection: value,
            isCurrent: current,
          );
        case RuleImportBlockInterpreter():
          RuleImportInterpreters.instance.register(owner, _LeasedInterpreter(value, current));
          _revoke[entry.key] = () => RuleImportInterpreters.instance.unregister(owner);
        case NativeStatusHudSource():
          NativeStatusHudSources.instance.register(owner, _LeasedHudSource(value, current));
          _revoke[entry.key] = () => NativeStatusHudSources.instance.unregister(owner);
      }
      final revoke = _revoke[entry.key]!;
      _revoke[entry.key] = () {
        registered = false;
        revoke();
      };
      _published[entry.key] = value;
    }
  }

  void dispose() {
    for (final revoke in _revoke.values.toList().reversed) {
      revoke();
    }
    _revoke.clear();
    _published.clear();
  }
}

final class _LeasedInterpreter implements RuleImportBlockInterpreter {
  const _LeasedInterpreter(this.delegate, this.current);
  final RuleImportBlockInterpreter delegate;
  final bool Function() current;
  @override
  String get id => delegate.id;
  @override
  Set<String> get scriptKeys => current() ? delegate.scriptKeys : const {};
  @override
  Set<String> get helperKeys => current() ? delegate.helperKeys : const {};
  @override
  Set<String> get dynamicIdentifiers =>
      current() ? delegate.dynamicIdentifiers : const {};
  @override
  bool ownsText(String text) => current() && delegate.ownsText(text);
  @override
  RuleImportBlockResult interpret(String text) =>
      current() ? delegate.interpret(text) : const RuleImportBlockResult();
  @override
  RuleImportNodeResult interpretNode(
    Map node, {
    String? kind,
    String? label,
    String? content,
  }) => current()
      ? delegate.interpretNode(node, kind: kind, label: label, content: content)
      : const RuleImportNodeResult();
}

final class _LeasedHudSource implements NativeStatusHudSource {
  const _LeasedHudSource(this.delegate, this.current);
  final NativeStatusHudSource delegate;
  final bool Function() current;
  @override
  String get id => delegate.id;
  @override
  bool ownsReplacement(String text) => current() && delegate.ownsReplacement(text);
  @override
  List<NyxCardStatusHudItem>? parse(String source) =>
      current() ? delegate.parse(source) : null;
}
