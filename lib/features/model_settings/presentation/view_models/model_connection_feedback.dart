// 将连接失败映射为简短恢复提示，不回显地址、密钥或服务响应。
import '../../domain/models/model_connection_failure.dart';

extension ModelConnectionFeedback on ModelConnectionFailure {
  String get message => switch (kind) {
    ModelConnectionFailureKind.invalidAddress => '填写有效接口地址，不含账号、查询参数或片段。',
    ModelConnectionFailureKind.insecureRemoteAddress => '远程地址须使用 HTTPS。',
    ModelConnectionFailureKind.invalidApiKey => '移除密钥中的空格、换行或非法字符。',
    ModelConnectionFailureKind.invalidModelId => '填写有效模型 ID，最多 256 字符。',
    ModelConnectionFailureKind.load => '读取失败，请重试。',
    ModelConnectionFailureKind.save => '保存失败，请重试。',
    ModelConnectionFailureKind.authentication => '认证失败，检查地址和 API Key。',
    ModelConnectionFailureKind.modelsNotFound => '没有模型列表，检查地址或手填模型 ID。',
    ModelConnectionFailureKind.rateLimited => '请求受限，稍后重试。',
    ModelConnectionFailureKind.redirect => '地址发生跳转，请填写最终地址。',
    ModelConnectionFailureKind.timeout => '请求超时，检查网络后重试。',
    ModelConnectionFailureKind.responseTooLarge => '列表过大，请手填模型 ID。',
    ModelConnectionFailureKind.invalidResponse => '列表格式不兼容，请手填模型 ID。',
    ModelConnectionFailureKind.request => '获取失败，检查地址和网络。',
  };
}
