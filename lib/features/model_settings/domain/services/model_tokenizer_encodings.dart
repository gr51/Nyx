// 用封闭的官方模型名称表选择已内置词表，未知名称与其他协议始终保留估算。
import '../models/model_protocol.dart';

abstract final class ModelTokenizerEncodings {
  static String? resolve(String modelId, ModelProtocol protocol) =>
      protocol == ModelProtocol.openAiChat ? models[modelId] : null;

  // 不使用前缀、子串、大小写折叠或代理部署别名推断编码。
  static const models = <String, String>{
    'gpt-4o': 'o200k_base',
    'gpt-4o-2024-05-13': 'o200k_base',
    'gpt-4o-2024-08-06': 'o200k_base',
    'gpt-4o-2024-11-20': 'o200k_base',
    'gpt-4o-mini': 'o200k_base',
    'gpt-4o-mini-2024-07-18': 'o200k_base',
    'gpt-4.1': 'o200k_base',
    'gpt-4.1-2025-04-14': 'o200k_base',
    'gpt-4.1-mini': 'o200k_base',
    'gpt-4.1-mini-2025-04-14': 'o200k_base',
    'gpt-4.1-nano': 'o200k_base',
    'gpt-4.1-nano-2025-04-14': 'o200k_base',
    'gpt-5': 'o200k_base',
    'gpt-5-2025-08-07': 'o200k_base',
    'gpt-5-mini': 'o200k_base',
    'gpt-5-mini-2025-08-07': 'o200k_base',
    'gpt-5-nano': 'o200k_base',
    'gpt-5-nano-2025-08-07': 'o200k_base',
    'o1': 'o200k_base',
    'o1-2024-12-17': 'o200k_base',
    'o1-mini': 'o200k_base',
    'o1-mini-2024-09-12': 'o200k_base',
    'o1-preview': 'o200k_base',
    'o1-preview-2024-09-12': 'o200k_base',
    'o3': 'o200k_base',
    'o3-2025-04-16': 'o200k_base',
    'o3-mini': 'o200k_base',
    'o3-mini-2025-01-31': 'o200k_base',
    'o4-mini': 'o200k_base',
    'o4-mini-2025-04-16': 'o200k_base',
    'gpt-4': 'cl100k_base',
    'gpt-4-0314': 'cl100k_base',
    'gpt-4-0613': 'cl100k_base',
    'gpt-4-32k': 'cl100k_base',
    'gpt-4-32k-0314': 'cl100k_base',
    'gpt-4-32k-0613': 'cl100k_base',
    'gpt-4-turbo': 'cl100k_base',
    'gpt-4-turbo-2024-04-09': 'cl100k_base',
    'gpt-4-turbo-preview': 'cl100k_base',
    'gpt-4-0125-preview': 'cl100k_base',
    'gpt-4-1106-preview': 'cl100k_base',
    'gpt-3.5-turbo': 'cl100k_base',
    'gpt-3.5-turbo-0125': 'cl100k_base',
    'gpt-3.5-turbo-1106': 'cl100k_base',
    'gpt-3.5-turbo-0613': 'cl100k_base',
    'gpt-3.5-turbo-0301': 'cl100k_base',
    'gpt-3.5-turbo-16k': 'cl100k_base',
    'gpt-3.5-turbo-16k-0613': 'cl100k_base',
  };
}
