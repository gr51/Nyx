// 承载卡片脚本的生成 RPC：generate.* 经会话生成协调器执行，流式与取消沿用原生租约。
part of 'chat_card_script_host.dart';

/// 生成入口的私有实现，离开宿主租约或取消信号时关闭协调器。
extension ChatCardScriptGeneration on ChatCardScriptHost {
  Future<Object?> _generate(
    String method,
    Map<String, Object?> input,
    ChatCardGenerationHost coordinator,
    ChatCardScriptRequestContext request,
  ) async {
    final params = ChatCardScriptHost._safe(input);
    final native = request._nativeLease;
    if (native == null) throw StateError('unavailable');
    _check(request.isCurrent);
    final Object result;
    // The coordinator already observes native cancellation per job. If only
    // this host's additional source/activation guard ended, fail closed for
    // the coordinator activation as well.
    void Function()? cancel = () {
      if (native.isCurrent()) coordinator.close();
    };
    unawaited(request.revoked.then<void>((_) => cancel?.call()));
    try {
      result = await coordinator.dispatch(method, params, lease: native);
    } on ChatCardGenerationHostFailure catch (failure) {
      throw StateError(failure.code.name);
    } finally {
      cancel = null;
    }
    _check(request.isCurrent);
    return result;
  }

  bool _stopGeneration() {
    chat.stop();
    return true;
  }
}
