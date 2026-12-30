// 定义语音输入的识别引擎接口、会话回调与失败类别，供输入框把语音转成草稿文字。

/// 识别失败的类别；界面据此决定提示文案和按钮是否置灰。
enum SpeechInputFailure {
  /// 用户拒绝了麦克风权限。
  permissionDenied,

  /// 设备没有可用的系统识别服务。
  unavailable,

  /// 未安装离线语音模型包且设备无系统识别服务。
  modelMissing,

  /// 识别服务需要联网但网络不可用或超时。
  network,

  /// 识别服务正忙或被其他应用占用。
  busy,

  /// 本次没有听到可识别的语音。
  noSpeech,

  /// 其他识别失败。
  failed,
}

final class SpeechInputException implements Exception {
  const SpeechInputException(this.failure);

  final SpeechInputFailure failure;

  @override
  String toString() => 'SpeechInputException(${failure.name})';
}

/// 一次识别会话的回调。[onResult] 的 [text] 为本次会话累计识别的完整文字。
typedef SpeechSessionCallbacks = ({
  void Function(String text, bool isFinal) onResult,
  void Function() onDone,
  void Function(SpeechInputFailure failure) onError,
});

/// 系统语音识别引擎。
abstract interface class SpeechRecognizer {
  /// 请求权限并检查识别服务；失败时抛出 [SpeechInputException]。
  Future<void> prepare();

  /// 开始一次识别会话；需先成功调用 [prepare]。
  Future<void> start(SpeechSessionCallbacks callbacks);

  /// 结束收音，已听到的内容仍会作为最终结果回送。
  Future<void> stop();

  /// 立即结束会话并丢弃未回送的结果。
  Future<void> cancel();

  /// 释放底层录音与原生识别器资源。
  Future<void> dispose();
}
