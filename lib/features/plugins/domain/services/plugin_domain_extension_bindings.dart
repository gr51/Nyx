// 将已激活的公开插件扩展接到领域消费者，并按注册身份同步撤销，避免失败启动污染全局目录。
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';
import 'package:nyx/features/smart_import/domain/services/native_status_hud_source.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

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
          _revoke[entry.key] = ReplyVariableProjection.install(
            owner: owner,
            sessionId: sessionId,
            create: () => _LeasedProjector(value.create(), current),
            strip: (text) => current() ? value.stripDirectives(text) : text,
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

final class _LeasedProjector implements MessageVariableProjector {
  const _LeasedProjector(this.delegate, this.current);
  final ReplyVariableProjector delegate;
  final bool Function() current;

  @override
  Map<String, Object?> project({required Map<String, Object?> base, required List<ChatTurn> turns, int? endBefore}) =>
      current() ? delegate.project(base: base, turns: turns, endBefore: endBefore) : Map.unmodifiable(base);

  @override
  bool acceptsRelease({required Map<String, Object?> variables, required ChatTurn turn, required ReplyVariableReleaseRange range}) =>
      current() && delegate.acceptsRelease(variables: variables, turn: turn, range: range);

  @override
  MessageVariableView? latestView(ChatMessageStream stream, List<ChatTurn> turns) {
    final active = delegate;
    return current() && active is MessageVariableProjector
        ? active.latestView(stream, turns)
        : null;
  }
}

final class _LeasedInterpreter implements RuleImportBlockInterpreter {
  const _LeasedInterpreter(this.delegate, this.current);
  final RuleImportBlockInterpreter delegate;
  final bool Function() current;
  @override
  String get id => delegate.id;
  @override
  bool ownsText(String text) => current() && delegate.ownsText(text);
  @override
  RuleImportBlockResult interpret(String text) => current() ? delegate.interpret(text) : const RuleImportBlockResult();
  @override
  RuleImportNodeResult interpretNode(Map node, {String? kind, String? label, String? content}) =>
      current() ? delegate.interpretNode(node, kind: kind, label: label, content: content) : const RuleImportNodeResult();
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
  List<NyxCardStatusHudItem>? parse(String source) => current() ? delegate.parse(source) : null;
}
