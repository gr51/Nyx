// 定义原生模型传输协议、推理强度、思考模式与默认 User-Agent 选项。

enum ModelProtocol { openAiChat, anthropicMessages, geminiGenerateContent }

enum ReasoningEffort { auto, low, medium, high, max }

enum ThinkingMode { auto, enabled, disabled }

/// 请求默认附带的 User-Agent 与伴随请求头策略；自定义请求头中的同名字段优先级更高。
enum DefaultUserAgent {
  /// 通用移动端浏览器标识，适配常见反代与网关。
  browser,

  /// Codex CLI 标识及伴随请求头。
  codex,

  /// Claude Code CLI 标识及伴随请求头。
  claude,

  /// Antigravity CLI (agy) 标识及伴随请求头。
  agy;

  static const browserValue =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
  static const codexValue =
      'codex_cli_rs/0.172.0 (Mac OS 15.3.0; arm64) Apple_Terminal';
  static const claudeValue = 'claude-cli/2.1.332 (external, cli)';
  static const agyValue =
      'antigravity/cli/1.5.17 (aidev_client; os_type=linux; arch=amd64)';

  String get headerValue => switch (this) {
    DefaultUserAgent.browser => browserValue,
    DefaultUserAgent.codex => codexValue,
    DefaultUserAgent.claude => claudeValue,
    DefaultUserAgent.agy => agyValue,
  };

  Map<String, String> get companionHeaders => switch (this) {
    DefaultUserAgent.browser => const {},
    DefaultUserAgent.codex => const {
      'originator': 'codex_cli_rs',
      'version': '0.172.0',
    },
    DefaultUserAgent.claude => const {'x-app': 'cli'},
    DefaultUserAgent.agy => const {'X-Goog-Api-Client': 'gl-node/22.17.0'},
  };

  Map<String, String> get defaultHeaders => {
    'User-Agent': headerValue,
    ...companionHeaders,
  };

  /// 兼容读取旧本地配置或备份中已移除的策略名。
  static DefaultUserAgent fromStoredName(String name) => switch (name) {
    'nyx' || 'none' => DefaultUserAgent.browser,
    _ => DefaultUserAgent.values.byName(name),
  };
}
