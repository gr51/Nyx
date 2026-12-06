// 将有界异步自定义宏接入既有提示词处理器，注册与回调随激活租约撤销。
part of 'nyx_plugin_sdk.dart';

typedef NyxPluginMacroHandler = FutureOr<String> Function(
  String argument,
  NyxPluginMacroContext context,
);

final class NyxPluginMacroContext {
  NyxPluginMacroContext._(this._host, this._definition, this._isRegistered) {
    _host._access._revokeListeners.add(_invalidate);
    _definition.listeners.add(_invalidate);
  }
  final NyxPluginHostContext _host;
  final _PluginMacroDefinition _definition;
  final bool Function() _isRegistered;
  final _revoked = Completer<void>();
  bool _closed = false;

  String get sessionId => _host.sessionId;
  String get pluginId => _host.pluginId;
  Future<void> get revoked => _revoked.future;
  void _invalidate() {
    if (!_revoked.isCompleted) _revoked.complete();
  }

  void _close() {
    _closed = true;
    _host._access._revokeListeners.remove(_invalidate);
    _definition.listeners.remove(_invalidate);
    _invalidate();
  }

  void checkCurrent() {
    _host._access._check();
    if (_closed || !_isRegistered()) throw StateError('宏注册已撤销');
  }
}

final class _PluginMacroDefinition {
  _PluginMacroDefinition(this.handler);
  final NyxPluginMacroHandler handler;
  final listeners = <void Function()>{};
  void revoke() {
    for (final listener in listeners.toList()) {
      listener();
    }
    listeners.clear();
  }
}

/// 宏语法为 {{plugin::plugin-id::name::argument}}，只处理自己的命名空间。
/// 同步正文/正则解析器不调用 JS；异步宏仅参与提示词处理和显式 expand。
final class NyxPluginMacros {
  NyxPluginMacros._(this._host) {
    unawaited(
      _host.revoked.then((_) {
        for (final definition in _definitions.values) {
          definition.revoke();
        }
        _definitions.clear();
      }),
    );
  }

  final NyxPluginHostContext _host;
  final _definitions = <String, _PluginMacroDefinition>{};
  static final _name = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

  void register(
    String name,
    NyxPluginMacroHandler handler, {
    int priority = 0,
  }) {
    _host._access._check();
    _validateName(name);
    if (priority < -100000 || priority > 100000) {
      throw ArgumentError.value(priority, 'priority');
    }
    if (!_definitions.containsKey(name) && _definitions.length >= 32) {
      throw ArgumentError('每个插件最多注册 32 个宏');
    }
    final definition = _PluginMacroDefinition(handler);
    final previous = _definitions[name];
    _definitions[name] = definition;
    try {
      _host.extensions.registerPromptProcessor(
        _PluginMacroProcessor(this, name, definition, priority),
      );
    } on Object {
      if (previous == null) {
        _definitions.remove(name);
      } else {
        _definitions[name] = previous;
      }
      definition.revoke();
      rethrow;
    }
    previous?.revoke();
  }

  bool unregister(String name) {
    _host._access._check();
    _validateName(name);
    final definition = _definitions.remove(name);
    if (definition == null) return false;
    definition.revoke();
    _host.extensions.unregister('promptProcessor', 'macro.$name');
    return true;
  }

  Future<String> expand(String text) async {
    _host._requireActive();
    var result = text;
    // 捕获一次注册视图；异步中替换/撤销会明确失败，不跳到新回调。
    final definitions = Map<String, _PluginMacroDefinition>.of(_definitions);
    final budget = _MacroExpansionBudget();
    for (final entry in definitions.entries) {
      result = await _expandOne(result, entry.key, entry.value, budget);
    }
    return result;
  }

  Future<String> _expandOne(
    String text,
    String name,
    _PluginMacroDefinition definition,
    _MacroExpansionBudget budget,
  ) async {
    if (text.length > 262144) throw ArgumentError('宏输入超过范围');
    final context = NyxPluginMacroContext._(
      _host,
      definition,
      () => identical(_definitions[name], definition),
    );
    try {
      context.checkCurrent();
      final pattern = RegExp(
        r'\{\{plugin::'
        '${RegExp.escape(_host.pluginId)}::${RegExp.escape(name)}'
        r'(?:::([^{}]*))?\}\}',
      );
      final output = StringBuffer();
      var offset = 0;
      for (final match in pattern.allMatches(text)) {
        final remaining = budget.next();
        context.checkCurrent();
        final value = await Future.any<String>([
          Future<String>.sync(
            () => definition.handler(match[1] ?? '', context),
          ),
          context.revoked.then<String>((_) => throw StateError('宏注册已撤销')),
        ]).timeout(remaining);
        context.checkCurrent();
        if (value.length > 65536 ||
            output.length +
                    match.start -
                    offset +
                    value.length +
                    text.length -
                    match.end >
                262144) {
          throw ArgumentError('宏输出超过范围');
        }
        // 回调结果视为字面量，不在本次宏中递归执行自己。
        output.write(text.substring(offset, match.start));
        output.write(value);
        offset = match.end;
      }
      output.write(text.substring(offset));
      context.checkCurrent();
      return output.toString();
    } finally {
      context._close();
    }
  }

  static void _validateName(String name) {
    if (_name.stringMatch(name) != name) {
      throw ArgumentError.value(name, 'name');
    }
  }
}

final class _MacroExpansionBudget {
  final clock = Stopwatch()..start();
  int calls = 0;
  Duration next() {
    if (++calls > 128) throw ArgumentError('宏调用次数超过范围');
    final remaining = const Duration(seconds: 30) - clock.elapsed;
    if (remaining <= Duration.zero) throw TimeoutException('宏展开超时');
    return remaining;
  }
}

final class _PluginMacroProcessor implements NyxPromptProcessor {
  _PluginMacroProcessor(this.owner, this.name, this.definition, this.priority);
  final NyxPluginMacros owner;
  final String name;
  final _PluginMacroDefinition definition;
  @override
  final int priority;
  @override
  String get id => 'macro.$name';

  @override
  Future<List<String>> process(List<String> fragments) async {
    if (fragments.length > 1024 ||
        fragments.fold<int>(0, (size, text) => size + text.length) > 1048576) {
      throw ArgumentError('提示词宏片段超过范围');
    }
    final output = <String>[];
    final budget = _MacroExpansionBudget();
    var units = 0;
    for (final text in fragments) {
      final value = await owner._expandOne(text, name, definition, budget);
      units += value.length;
      if (units > 1048576) throw ArgumentError('提示词宏输出超过范围');
      output.add(value);
    }
    return List.unmodifiable(output);
  }
}
