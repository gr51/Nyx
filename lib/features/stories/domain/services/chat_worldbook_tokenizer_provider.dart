// 定义本地世界书 tokenizer provider 契约，并将可信 tokenizer 注册表交给模型路由。
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/services/model_worldbook_tokenizers.dart';

/// 提供仅由本地真实分词实现创建的绑定；不支持的模型必须返回空注册表。
abstract interface class ChatWorldbookTokenizerProvider {
  ModelWorldbookTokenizers forConfiguration(ModelConfiguration configuration);
}

/// 直接调用 ChatRouteAllocation.prepare 时使用的进程级回退 provider。
/// NyxApp 的生产聊天链路优先通过应用依赖显式注入 provider。
/// 默认未支持，尚未注册真实引擎时不会改变世界书预算行为。
abstract final class ChatWorldbookTokenizerProviders {
  static ChatWorldbookTokenizerProvider _current =
      const UnsupportedChatWorldbookTokenizerProvider();

  static ChatWorldbookTokenizerProvider get current => _current;

  static set current(ChatWorldbookTokenizerProvider provider) {
    _current = provider;
  }
}

/// 由宿主注入对应 tokenizer binding 的本地注册 provider。
///
/// 实际模型及连接匹配仍由 ModelRoutePlanner 与 binding 执行；注册表不按
/// 模型名称推测算法，也不把凭据或 tokenizer 实例写入配置或会话。
final class RegisteredChatWorldbookTokenizerProvider
    implements ChatWorldbookTokenizerProvider {
  RegisteredChatWorldbookTokenizerProvider(
    Iterable<ModelWorldbookTokenizerBinding> bindings,
  ) : _tokenizers = ModelWorldbookTokenizers(bindings);

  final ModelWorldbookTokenizers _tokenizers;

  @override
  ModelWorldbookTokenizers forConfiguration(ModelConfiguration configuration) =>
      _tokenizers;
}

/// 本地没有真实 tokenizer 实现时使用的明确未支持 provider。
final class UnsupportedChatWorldbookTokenizerProvider
    implements ChatWorldbookTokenizerProvider {
  const UnsupportedChatWorldbookTokenizerProvider();

  static const ModelWorldbookTokenizers _unsupported =
      ModelWorldbookTokenizers.unsupported();

  @override
  ModelWorldbookTokenizers forConfiguration(ModelConfiguration configuration) =>
      _unsupported;
}
