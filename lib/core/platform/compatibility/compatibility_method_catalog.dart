// 统一兼容方法、旧别名与能力键；各边界从同一词表派生既有准入范围。

/// 别名接入哪些边界由协议定义，不从脚本参数扩展。
final class CompatibilityMethodAlias {
  const CompatibilityMethodAlias(
    this.name, {
    this.bridge = true,
    this.passthrough = false,
    this.android = false,
    this.capability = true,
  });
  final String name;
  final bool bridge;
  final bool passthrough;
  final bool android;
  final bool capability;
}

final class CompatibilityMethodDefinition {
  const CompatibilityMethodDefinition(
    this.id, {
    this.operation,
    this.bridgeOperation = true,
    this.bridgePassthrough = false,
    this.androidOperation = false,
    this.surfaceOperation = false,
    this.aliases = const [],
  });
  final String id;
  final String? operation;
  final bool bridgeOperation;
  final bool bridgePassthrough;
  final bool androidOperation;
  final bool surfaceOperation;
  final List<CompatibilityMethodAlias> aliases;
  String get hostOperation => operation ?? id;
}

/// 只定义协议词汇；可用能力仍由当前会话宿主逐次计算和授权。
abstract final class CompatibilityMethodCatalog {
  static const methods = <CompatibilityMethodDefinition>[
    // 通用沙箱消息只在可信调用方显式启用时传输，不授予任何兼容业务方法。
    CompatibilityMethodDefinition('sandbox.message'),
    CompatibilityMethodDefinition(
      'state.persist',
      operation: 'state.flush',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'chat.messages.get',
      operation: 'chat.get',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'chat.history',
      operation: 'chat.history',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('ui.popup', androidOperation: true),
    CompatibilityMethodDefinition('ui.notice', androidOperation: true),
    CompatibilityMethodDefinition('ui.notice.clear', androidOperation: true),
    CompatibilityMethodDefinition('chat.draft.get'),
    CompatibilityMethodDefinition('chat.draft.set'),
    CompatibilityMethodDefinition(
      'chat.messages.set',
      operation: 'chat.set',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'chat.messages.create',
      operation: 'chat.create',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'chat.messages.delete',
      operation: 'chat.delete',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'chat.messages.rotate',
      operation: 'chat.rotate',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('vars.get'),
    CompatibilityMethodDefinition(
      'vars.replace',
      aliases: [CompatibilityMethodAlias('vars.set', android: true)],
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.get',
      operation: 'worldbook.get',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.document',
      operation: 'worldbook.document',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.replace',
      operation: 'worldbook.replace',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.entries',
      operation: 'worldbook.entries',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.settings',
      operation: 'worldbook.settings',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.settings.set',
      operation: 'worldbook.settings.set',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.character',
      operation: 'worldbook.character',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.names',
      operation: 'worldbook.names',
      androidOperation: true,
      bridgePassthrough: true,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.characterNames',
      operation: 'worldbook.characterNames',
      androidOperation: true,
      bridgeOperation: false,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.chatName',
      operation: 'worldbook.chatName',
      androidOperation: true,
      bridgePassthrough: true,
    ),
    CompatibilityMethodDefinition(
      'resource.worldbook.globalNames',
      operation: 'worldbook.globalNames',
      androidOperation: true,
      bridgePassthrough: true,
    ),
    CompatibilityMethodDefinition('character.get'),
    CompatibilityMethodDefinition(
      'character.catalog',
      operation: 'character.catalog',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('character.create', androidOperation: true),
    CompatibilityMethodDefinition(
      'character.createOrReplace',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('character.delete', androidOperation: true),
    CompatibilityMethodDefinition('character.update', androidOperation: true),
    CompatibilityMethodDefinition('character.import', androidOperation: true),
    CompatibilityMethodDefinition('chat.import', androidOperation: true),
    CompatibilityMethodDefinition('preset.import', androidOperation: true),
    CompatibilityMethodDefinition('worldbook.import', androidOperation: true),
    CompatibilityMethodDefinition('script.info', androidOperation: true),
    CompatibilityMethodDefinition('script.name', androidOperation: true),
    CompatibilityMethodDefinition('script.trees', androidOperation: true),
    CompatibilityMethodDefinition(
      'script.trees.replace',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'script.trees.update',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('script.info.replace', androidOperation: true),
    CompatibilityMethodDefinition('file.read', androidOperation: true),
    CompatibilityMethodDefinition('file.write', androidOperation: true),
    CompatibilityMethodDefinition('file.delete', androidOperation: true),
    CompatibilityMethodDefinition('extension.catalog', androidOperation: true),
    CompatibilityMethodDefinition('extension.install', androidOperation: true),
    CompatibilityMethodDefinition('extension.uninstall', androidOperation: true),
    CompatibilityMethodDefinition('extension.reinstall', androidOperation: true),
    CompatibilityMethodDefinition('extension.update', androidOperation: true),
    CompatibilityMethodDefinition('worldbook.character.replace', androidOperation: true),
    CompatibilityMethodDefinition('worldbook.character.rebind', androidOperation: true),
    CompatibilityMethodDefinition('worldbook.global.rebind', androidOperation: true),
    CompatibilityMethodDefinition('preset.proxy.names', androidOperation: true),
    CompatibilityMethodDefinition('version.frontend.update', androidOperation: true),
    CompatibilityMethodDefinition('version.helper.update', androidOperation: true),
    CompatibilityMethodDefinition('message.displayed', androidOperation: true),
    CompatibilityMethodDefinition('model.list', androidOperation: true),
    CompatibilityMethodDefinition(
      'macro.like.register',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'macro.like.unregister',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('persona.get'),
    CompatibilityMethodDefinition(
      'persona.catalog',
      operation: 'persona.catalog',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('persona.create', androidOperation: true),
    CompatibilityMethodDefinition(
      'persona.createOrReplace',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('persona.update', androidOperation: true),
    CompatibilityMethodDefinition('persona.delete', androidOperation: true),
    CompatibilityMethodDefinition(
      'persona.default.set',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('preset.get'),
    CompatibilityMethodDefinition(
      'preset.catalog',
      operation: 'preset.catalog',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('preset.create', androidOperation: true),
    CompatibilityMethodDefinition(
      'preset.createOrReplace',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('preset.update', androidOperation: true),
    CompatibilityMethodDefinition('preset.delete', androidOperation: true),
    CompatibilityMethodDefinition('preset.default.set', androidOperation: true),
    CompatibilityMethodDefinition('preset.session.set', androidOperation: true),
    CompatibilityMethodDefinition(
      'preset.session.merge',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition('session.resources'),
    CompatibilityMethodDefinition('resource.document'),
    CompatibilityMethodDefinition(
      'commands.execute',
      operation: 'slash.trigger',
      androidOperation: true,
      surfaceOperation: true,
    ),
    CompatibilityMethodDefinition(
      'generation.start',
      operation: 'generate.start',
      androidOperation: true,
      surfaceOperation: true,
    ),
    CompatibilityMethodDefinition(
      'generation.raw',
      operation: 'generate.raw',
      androidOperation: true,
      surfaceOperation: true,
    ),
    CompatibilityMethodDefinition(
      'generation.cancel',
      operation: 'generate.cancel',
      androidOperation: true,
      surfaceOperation: true,
    ),
    CompatibilityMethodDefinition(
      'storage.entries.set',
      operation: 'storage.set',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'storage.entries.remove',
      operation: 'storage.remove',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'storage.entries.clear',
      operation: 'storage.clear',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'storage.entries.reset',
      operation: 'storage.reset',
      androidOperation: true,
    ),
    CompatibilityMethodDefinition(
      'event.subscribe',
      aliases: [
        CompatibilityMethodAlias('events.subscribe', passthrough: true),
      ],
    ),
    CompatibilityMethodDefinition(
      'event.unsubscribe',
      aliases: [
        CompatibilityMethodAlias('events.unsubscribe', passthrough: true),
      ],
    ),
    CompatibilityMethodDefinition(
      'event.emit',
      aliases: [CompatibilityMethodAlias('events.emit', passthrough: true)],
    ),
    CompatibilityMethodDefinition(
      'event.emitAndWait',
      aliases: [
        CompatibilityMethodAlias('events.emitAndWait', passthrough: true),
      ],
    ),
    CompatibilityMethodDefinition(
      'event.ack',
      aliases: [
        CompatibilityMethodAlias(
          'events.ack',
          bridge: false,
          capability: false,
        ),
      ],
    ),
    CompatibilityMethodDefinition('prompt.inject'),
    CompatibilityMethodDefinition(
      'regex.format',
      androidOperation: true,
      surfaceOperation: true,
    ),
    CompatibilityMethodDefinition(
      'regex.read',
      androidOperation: true,
      surfaceOperation: true,
    ),
    CompatibilityMethodDefinition(
      'regex.replace',
      androidOperation: true,
      surfaceOperation: true,
    ),
    CompatibilityMethodDefinition(
      'regex.import',
      androidOperation: true,
      surfaceOperation: true,
    ),
    CompatibilityMethodDefinition('script.buttons.set'),
  ];

  /// 桥内同步镜像或上下文方法，不作为异步业务宿主的授权方法。
  static const bridgeLocalMethods = <String>{
    'session.state',
    'state.snapshot',
    'state.reset',
    'chat.messages.last',
    'resource.snapshot',
    'macro.substitute',
    'helper.version',
  };

  static final nativeMethods = Set<String>.unmodifiable(
    methods.map((method) => method.id),
  );
  static final hostMethods = Map<String, String>.unmodifiable({
    for (final method in methods) ...{
      method.hostOperation: method.id,
      for (final alias in method.aliases) alias.name: method.id,
    },
  });
  static final hostOperations = Map<String, String>.unmodifiable({
    for (final method in methods) method.id: method.hostOperation,
  });
  static final optionalScriptMethods = Map<String, String>.unmodifiable({
    for (final method in methods) ...{
      method.id: method.id,
      if (method.surfaceOperation) method.hostOperation: method.id,
    },
  });
  static final bridgeMethods = Map<String, String>.unmodifiable({
    for (final method in bridgeLocalMethods) method: method,
    for (final method in methods) ...{
      method.id: method.id,
      if (method.operation != null && method.bridgeOperation)
        method.hostOperation: method.bridgePassthrough
            ? method.hostOperation
            : method.id,
      for (final alias in method.aliases)
        if (alias.bridge)
          alias.name: alias.passthrough ? alias.name : method.id,
    },
  });
  static final capabilityAliases = Map<String, String>.unmodifiable({
    for (final method in methods) ...{
      if (method.operation != null) method.hostOperation: method.id,
      for (final alias in method.aliases)
        if (alias.capability) alias.name: method.id,
    },
  });
  static final androidTransportMethods = Set<String>.unmodifiable({
    for (final method in methods) ...{
      method.id,
      if (method.androidOperation) method.hostOperation,
      for (final alias in method.aliases)
        if (alias.android) alias.name,
    },
  });

  static Set<String> supportedNativeMethods(Map<String, Object> capabilities) =>
      Set<String>.unmodifiable(
        nativeMethods.where(
          (method) =>
              capabilities[method] == true || capabilities[method] == 'partial',
        ),
      );
}
