// 定义插件 ABI 能力名称，可安装的权限与局部运行宿主实际实现的能力保持一致。
enum PluginCapability {
  storageLocal('storage.local', '插件独立本地存储'),
  uiRender('ui.render', '呈现界面'),
  chatRead('chat.read', '读取会话'),
  chatGenerate('chat.generate', '请求模型生成（每次确认）'),
  variablesRead('variables.read', '读取变量'),
  variablesWrite('variables.write', '修改变量'),
  chatWrite('chat.write', '修改会话消息'),
  promptRead('prompt.read', '读取提示词片段'),
  promptWrite('prompt.write', '修改提示词片段'),
  resourcesRead('resources.read', '读取会话资源'),
  resourcesWrite('resources.write', '申请会话资源覆盖'),
  eventsSubscribe('events.subscribe', '订阅会话事件'),
  eventsPublish('events.publish', '发布插件事件'),
  filesRead('files.read', '读取插件资源'),
  networkRequest('network.request', '访问获批网络源'),
  tablesRead('tables.read', '读取会话表格'),
  tablesWrite('tables.write', '修改会话表格'),
  commandsRegister('commands.register', '注册插件命令');

  const PluginCapability(this.id, this.label);
  final String id;
  final String label;
}

abstract final class PluginApi {
  static const abiVersion = 1;
  static const abiVersionV2 = 2;
  static const supportedCapabilities = {
    PluginCapability.storageLocal,
    PluginCapability.uiRender,
    PluginCapability.chatRead,
    PluginCapability.chatGenerate,
  };
  static final supportedCapabilitiesV2 = Set<PluginCapability>.unmodifiable(
    PluginCapability.values,
  );

  static Set<PluginCapability> supportedCapabilitiesForAbi(int abiVersion) =>
      switch (abiVersion) {
        PluginApi.abiVersion => supportedCapabilities,
        PluginApi.abiVersionV2 => supportedCapabilitiesV2,
        _ => const <PluginCapability>{},
      };
}
