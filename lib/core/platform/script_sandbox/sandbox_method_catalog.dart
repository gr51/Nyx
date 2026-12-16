// 统一兼容方法、旧别名与能力键；各边界从同一词表派生既有准入范围。

/// 别名接入哪些边界由协议定义，不从脚本参数扩展。
final class SandboxMethodAlias {
  const SandboxMethodAlias(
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

final class SandboxMethodDefinition {
  const SandboxMethodDefinition(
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
  final List<SandboxMethodAlias> aliases;
  String get hostOperation => operation ?? id;
}

/// 只定义协议词汇；可用能力仍由当前会话宿主逐次计算和授权。
abstract final class SandboxMethodCatalog {
  static const methods = <SandboxMethodDefinition>[
    // 通用沙箱消息只在可信调用方显式启用时传输，不授予任何兼容业务方法。
    SandboxMethodDefinition('sandbox.message'),
    SandboxMethodDefinition(
      'state.persist',
      operation: 'state.flush',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'chat.messages.get',
      operation: 'chat.get',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    SandboxMethodDefinition('chat.readMessages'),
    SandboxMethodDefinition(
      'chat.history',
      operation: 'chat.history',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    SandboxMethodDefinition('ui.popup', androidOperation: true),
    SandboxMethodDefinition('ui.notice', androidOperation: true),
    SandboxMethodDefinition('ui.notice.clear', androidOperation: true),
    SandboxMethodDefinition('chat.draft.get'),
    SandboxMethodDefinition('chat.draft.set'),
    SandboxMethodDefinition(
      'chat.messages.set',
      operation: 'chat.set',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'chat.messages.create',
      operation: 'chat.create',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'chat.messages.delete',
      operation: 'chat.delete',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'chat.messages.rotate',
      operation: 'chat.rotate',
      androidOperation: true,
    ),
    SandboxMethodDefinition('vars.get'),
    SandboxMethodDefinition(
      'vars.replace',
      aliases: [SandboxMethodAlias('vars.set', android: true)],
    ),
    SandboxMethodDefinition(
      'resource.worldbook.get',
      operation: 'worldbook.get',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.document',
      operation: 'worldbook.document',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.replace',
      operation: 'worldbook.replace',
      androidOperation: true,
    ),
    SandboxMethodDefinition('worldbook.create', androidOperation: true),
    SandboxMethodDefinition('worldbook.upsert', androidOperation: true),
    SandboxMethodDefinition('worldbook.delete', androidOperation: true),
    SandboxMethodDefinition(
      'resource.worldbook.entries',
      operation: 'worldbook.entries',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.settings',
      operation: 'worldbook.settings',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.settings.get',
      operation: 'worldbook.settings.get',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.settings.set',
      operation: 'worldbook.settings.set',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.character',
      operation: 'worldbook.character',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.names',
      operation: 'worldbook.names',
      androidOperation: true,
      bridgePassthrough: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.characterNames',
      operation: 'worldbook.characterNames',
      androidOperation: true,
      bridgeOperation: false,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.chatName',
      operation: 'worldbook.chatName',
      androidOperation: true,
      bridgePassthrough: true,
    ),
    SandboxMethodDefinition(
      'resource.worldbook.globalNames',
      operation: 'worldbook.globalNames',
      androidOperation: true,
      bridgePassthrough: true,
    ),
    SandboxMethodDefinition('character.get'),
    SandboxMethodDefinition(
      'character.catalog',
      operation: 'character.catalog',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    SandboxMethodDefinition('character.create', androidOperation: true),
    SandboxMethodDefinition(
      'character.createOrReplace',
      androidOperation: true,
    ),
    SandboxMethodDefinition('character.delete', androidOperation: true),
    SandboxMethodDefinition('character.update', androidOperation: true),
    SandboxMethodDefinition('character.import', androidOperation: true),
    SandboxMethodDefinition('chat.import', androidOperation: true),
    SandboxMethodDefinition('preset.import', androidOperation: true),
    SandboxMethodDefinition('worldbook.import', androidOperation: true),
    SandboxMethodDefinition('script.info', androidOperation: true),
    SandboxMethodDefinition('script.name', androidOperation: true),
    SandboxMethodDefinition('script.trees', androidOperation: true),
    SandboxMethodDefinition(
      'script.trees.replace',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'script.trees.update',
      androidOperation: true,
    ),
    SandboxMethodDefinition('script.info.replace', androidOperation: true),
    SandboxMethodDefinition('file.read', androidOperation: true),
    SandboxMethodDefinition('file.write', androidOperation: true),
    SandboxMethodDefinition('file.delete', androidOperation: true),
    SandboxMethodDefinition('extension.catalog', androidOperation: true),
    SandboxMethodDefinition('extension.install', androidOperation: true),
    SandboxMethodDefinition('extension.uninstall', androidOperation: true),
    SandboxMethodDefinition('extension.reinstall', androidOperation: true),
    SandboxMethodDefinition('extension.update', androidOperation: true),
    SandboxMethodDefinition('worldbook.character.replace', androidOperation: true),
    SandboxMethodDefinition('worldbook.character.rebind', androidOperation: true),
    SandboxMethodDefinition('worldbook.global.rebind', androidOperation: true),
    SandboxMethodDefinition('preset.proxy.names', androidOperation: true),
    SandboxMethodDefinition('version.frontend.update', androidOperation: true),
    SandboxMethodDefinition('version.helper.update', androidOperation: true),
    SandboxMethodDefinition('message.displayed', androidOperation: true),
    SandboxMethodDefinition('display.refresh', androidOperation: true),
    SandboxMethodDefinition('model.list', androidOperation: true),
    SandboxMethodDefinition('macro.register', androidOperation: true),
    SandboxMethodDefinition('macro.unregister', androidOperation: true),
    SandboxMethodDefinition('macro.list', androidOperation: true),
    SandboxMethodDefinition(
      'macro.like.register',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'macro.like.unregister',
      androidOperation: true,
    ),
    SandboxMethodDefinition('persona.get'),
    SandboxMethodDefinition(
      'persona.catalog',
      operation: 'persona.catalog',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    SandboxMethodDefinition('persona.create', androidOperation: true),
    SandboxMethodDefinition(
      'persona.createOrReplace',
      androidOperation: true,
    ),
    SandboxMethodDefinition('persona.update', androidOperation: true),
    SandboxMethodDefinition('persona.delete', androidOperation: true),
    SandboxMethodDefinition(
      'persona.default.set',
      androidOperation: true,
    ),
    SandboxMethodDefinition('preset.get'),
    SandboxMethodDefinition(
      'preset.catalog',
      operation: 'preset.catalog',
      bridgePassthrough: true,
      androidOperation: true,
    ),
    SandboxMethodDefinition('preset.create', androidOperation: true),
    SandboxMethodDefinition(
      'preset.createOrReplace',
      androidOperation: true,
    ),
    SandboxMethodDefinition('preset.update', androidOperation: true),
    SandboxMethodDefinition('preset.delete', androidOperation: true),
    SandboxMethodDefinition('preset.default.set', androidOperation: true),
    SandboxMethodDefinition('preset.session.set', androidOperation: true),
    SandboxMethodDefinition(
      'preset.session.merge',
      androidOperation: true,
    ),
    SandboxMethodDefinition('session.resources'),
    SandboxMethodDefinition('resource.document'),
    SandboxMethodDefinition(
      'commands.execute',
      operation: 'slash.trigger',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'generation.start',
      operation: 'generate.start',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'generation.raw',
      operation: 'generate.raw',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'generation.cancel',
      operation: 'generate.cancel',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'storage.entries.set',
      operation: 'storage.set',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'storage.entries.remove',
      operation: 'storage.remove',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'storage.entries.clear',
      operation: 'storage.clear',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'storage.entries.reset',
      operation: 'storage.reset',
      androidOperation: true,
    ),
    SandboxMethodDefinition(
      'event.subscribe',
      aliases: [
        SandboxMethodAlias('events.subscribe', passthrough: true),
      ],
    ),
    SandboxMethodDefinition(
      'event.unsubscribe',
      aliases: [
        SandboxMethodAlias('events.unsubscribe', passthrough: true),
      ],
    ),
    SandboxMethodDefinition(
      'event.emit',
      aliases: [SandboxMethodAlias('events.emit', passthrough: true)],
    ),
    SandboxMethodDefinition(
      'event.emitAndWait',
      aliases: [
        SandboxMethodAlias('events.emitAndWait', passthrough: true),
      ],
    ),
    SandboxMethodDefinition(
      'event.ack',
      aliases: [
        SandboxMethodAlias(
          'events.ack',
          bridge: false,
          capability: false,
        ),
      ],
    ),
    SandboxMethodDefinition('prompt.inject'),
    SandboxMethodDefinition(
      'regex.format',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'regex.read',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'regex.replace',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'regex.import',
      androidOperation: true,
      surfaceOperation: true,
    ),
    SandboxMethodDefinition(
      'script.buttons.set',
      aliases: [SandboxMethodAlias('buttons.set', passthrough: true)],
    ),
    SandboxMethodDefinition('buttons.list'),
    SandboxMethodDefinition('buttons.press'),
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
