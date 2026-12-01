// 内置供应商的官方 API Key 管理页地址表，按接口地址主机名匹配当前编辑的供应商。

abstract final class ModelProviderKeyLinks {
  /// 接口地址主机名到官方控制台 Key 管理页。
  static const byHost = <String, String>{
    'api.openai.com': 'https://platform.openai.com/api-keys',
    'api.anthropic.com': 'https://console.anthropic.com/settings/keys',
    'generativelanguage.googleapis.com': 'https://aistudio.google.com/apikey',
    'api.deepseek.com': 'https://platform.deepseek.com/api_keys',
    'openrouter.ai': 'https://openrouter.ai/settings/keys',
    'api.x.ai': 'https://console.x.ai/',
    'open.bigmodel.cn': 'https://open.bigmodel.cn/usercenter/apikeys',
    'api.minimax.io': 'https://platform.minimax.io/user-center/basic-information/interface-key',
  };

  /// 接口地址属于内置供应商时返回其 Key 管理页，否则为 null。
  static Uri? forBaseUrl(String baseUrl) {
    final host = Uri.tryParse(baseUrl.trim())?.host.toLowerCase();
    if (host == null || host.isEmpty) return null;
    final link = byHost[host];
    return link == null ? null : Uri.parse(link);
  }
}
