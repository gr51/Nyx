// 定义本地世界书 tokenizer provider 契约，并将可信 tokenizer 注册表交给模型路由。
import '../models/model_configuration.dart';
import 'model_worldbook_tokenizers.dart';

/// 提供仅由本地真实分词实现创建的绑定；不支持的模型必须返回空注册表。
abstract interface class ChatWorldbookTokenizerProvider {
  ModelWorldbookTokenizers forConfiguration(ModelConfiguration configuration);
}

/// 直接调用路由预算时使用的进程级回退 provider。
/// 生产聊天链路优先通过应用依赖显式注入 provider。
abstract final class ChatWorldbookTokenizerProviders {
  static ChatWorldbookTokenizerProvider current =
      const UnsupportedChatWorldbookTokenizerProvider();
}

/// 由宿主注入对应 tokenizer binding 的本地注册 provider。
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
