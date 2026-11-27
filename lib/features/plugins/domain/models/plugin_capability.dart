// 定义插件 ABI 能力名称，可安装的权限与局部运行宿主实际实现的能力保持一致。
enum PluginCapability {
  storageLocal('storage.local', '插件独立本地存储'),
  uiRender('ui.render', '呈现界面'),
  chatRead('chat.read', '读取会话'),
  chatGenerate('chat.generate', '请求模型生成（每次确认）'),
  variablesRead('variables.read', '读取变量'),
  variablesWrite('variables.write', '修改变量');

  const PluginCapability(this.id, this.label);
  final String id;
  final String label;
}

abstract final class PluginApi {
  static const abiVersion = 1;
  static const supportedCapabilities = {
    PluginCapability.storageLocal,
    PluginCapability.uiRender,
    PluginCapability.chatRead,
    PluginCapability.chatGenerate,
  };
}
