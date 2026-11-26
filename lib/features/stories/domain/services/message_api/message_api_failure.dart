// 定义消息 API 的固定失败分类，隔离正文、身份、凭据和底层异常。
enum MessageApiError { denied, stale, invalid, unavailable, limit }

final class MessageApiFailure implements Exception {
  const MessageApiFailure(this.code);

  final MessageApiError code;

  @override
  String toString() => 'MessageApiFailure(${code.name}, <redacted>)';
}

Never messageApiFail(MessageApiError code) => throw MessageApiFailure(code);
