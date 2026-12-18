// 管理脚本按钮与动态宏的注册、租约清理与触发。
part of 'chat_native_plugin_host.dart';

extension _ChatNativePluginControls on ChatNativePluginHost {
  void _hostSetButtons(
    NyxPluginHostContext plugin,
    List<Map<String, Object?>> buttons, {
    required bool Function() isDocumentCurrent,
    required Future<void> Function(String name) onPress,
  }) {
    _checkPluginContext(plugin);
    if (!isDocumentCurrent()) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    if (buttons.length > 64) throw ArgumentError('脚本按钮最多 64 个');
    final names = <String>{};
    final copy = <Map<String, Object?>>[];
    for (final button in buttons) {
      final name = button['name'];
      if (button.length != 2 || name is! String || button['visible'] is! bool) {
        throw ArgumentError('脚本按钮需要 name 和 visible');
      }
      _validateButtonName(name);
      if (!names.add(name)) throw ArgumentError('脚本按钮名称重复');
      copy.add(Map.unmodifiable({'name': name, 'visible': button['visible']}));
    }
    _scriptButtons[plugin.pluginId] = List.unmodifiable(copy);
    _buttonBindings[plugin.pluginId] = (
      owner: plugin,
      isDocumentCurrent: isDocumentCurrent,
      onPress: onPress,
    );
    _scriptButtonChanges.add(null);
  }

  List<Map<String, Object?>> _hostListButtons(NyxPluginHostContext plugin) {
    _checkPluginContext(plugin);
    _pruneButtons();
    return identical(_buttonBindings[plugin.pluginId]?.owner, plugin)
        ? _scriptButtons[plugin.pluginId] ?? const []
        : const [];
  }

  Future<void> _hostPressButton(NyxPluginHostContext plugin, String name) async {
    _checkPluginContext(plugin);
    _validateButtonName(name);
    _pruneButtons();
    final binding = _buttonBindings[plugin.pluginId];
    if (!identical(registry.contextFor(plugin.pluginId), plugin) ||
        binding == null ||
        !identical(binding.owner, plugin) ||
        !_scriptButtons[plugin.pluginId]!.any(
          (button) => button['name'] == name && button['visible'] == true,
        )) {
      throw StateError('脚本按钮不可用');
    }
    await binding.onPress(name);
    _checkPluginContext(plugin);
    if (!binding.isDocumentCurrent()) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    eventBus.publish('buttons.pressed', sessionId, {'name': name});
  }

  void _checkPluginContext(NyxPluginHostContext plugin) {
    if (!isCurrent ||
        !plugin.isCurrent ||
        plugin.sessionId != sessionId ||
        !identical(
          _registrationFor(plugin.pluginId)?.release,
          plugin.release,
        ) ||
        (_scriptBindings[plugin.pluginId]?.isDocumentCurrent() == false)) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  static void _validateButtonName(String name) {
    if (name.trim().isEmpty || name.length > 256) {
      throw ArgumentError.value(name, 'name');
    }
  }

  void _pruneButtons() {
    for (final binding in _buttonBindings.values.toList()) {
      if (!binding.owner.isCurrent || !binding.isDocumentCurrent()) {
        _revokeButtons(binding.owner);
      }
    }
  }

  void _revokeButtons(NyxPluginHostContext plugin) {
    if (!identical(_buttonBindings[plugin.pluginId]?.owner, plugin)) return;
    _buttonBindings.remove(plugin.pluginId);
    _scriptButtons.remove(plugin.pluginId);
    if (!_scriptButtonChanges.isClosed) _scriptButtonChanges.add(null);
  }

  int _hostRegisterMacro(
    NyxPluginHostContext plugin,
    String name,
    String callbackId, {
    required bool Function() isRegistrationCurrent,
  }) {
    _checkMacroContext(plugin);
    _validateMacroName(name);
    if (callbackId.isEmpty || callbackId.length > 128) {
      throw ArgumentError.value(callbackId, 'callbackId');
    }
    if (!isRegistrationCurrent()) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    _pruneMacros();
    final owner = _registeredMacros[name];
    if (owner != null && owner != plugin.pluginId) {
      throw StateError('宏名称已被其他插件注册');
    }
    if (owner == null && _registeredMacros.length >= 64) {
      throw ArgumentError('当前会话最多注册 64 个宏');
    }
    final registrationId = ++_macroRegistrationSequence;
    _registeredMacros[name] = plugin.pluginId;
    _macroBindings[name] = (
      owner: plugin,
      callbackId: callbackId,
      registrationId: registrationId,
      isCurrent: isRegistrationCurrent,
    );
    return registrationId;
  }

  bool _hostUnregisterMacro(
    NyxPluginHostContext plugin,
    String name, {
    int? registrationId,
  }) {
    _checkMacroContext(plugin);
    _validateMacroName(name);
    _pruneMacros();
    final binding = _macroBindings[name];
    if (binding == null ||
        !identical(binding.owner, plugin) ||
        (registrationId != null && binding.registrationId != registrationId)) {
      return false;
    }
    _macroBindings.remove(name);
    _registeredMacros.remove(name);
    return true;
  }

  Map<String, String> _hostListMacros(NyxPluginHostContext plugin) {
    _checkMacroContext(plugin);
    _pruneMacros();
    return Map.unmodifiable(_registeredMacros);
  }

  void _checkMacroContext(NyxPluginHostContext plugin) {
    if (!isCurrent ||
        !plugin.isCurrent ||
        plugin.sessionId != sessionId ||
        _registrationFor(plugin.pluginId)?.release.digest !=
            plugin.release.digest) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  static void _validateMacroName(String name) {
    if (ChatNativePluginHost._macroName.stringMatch(name) != name) {
      throw ArgumentError.value(name, 'name');
    }
  }

  void _pruneMacros() {
    for (final entry in _macroBindings.entries.toList()) {
      if (entry.value.owner.isCurrent && entry.value.isCurrent()) continue;
      _macroBindings.remove(entry.key);
      _registeredMacros.remove(entry.key);
    }
  }

  void _revokeMacros(NyxPluginHostContext plugin) {
    for (final entry in _macroBindings.entries.toList()) {
      if (!identical(entry.value.owner, plugin)) continue;
      _macroBindings.remove(entry.key);
      _registeredMacros.remove(entry.key);
    }
  }

}
