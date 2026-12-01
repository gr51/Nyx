// 定义插件和表格提取可等待并取消的辅助生成结果句柄。

final class ChatPluginGenerationOperation {
  const ChatPluginGenerationOperation({
    required this.result,
    required this.cancel,
  });

  final Future<String> result;
  final void Function() cancel;
}
