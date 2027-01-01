// 为公开 SDK 的 UI 门面提供可取消对话框与所属通知，复用会话宿主交互端口。
part of 'nyx_plugin_sdk.dart';

abstract interface class NyxPluginInteractionPorts {
  Future<PluginPopupResult> showPluginPopup(
    NyxPluginAccess access,
    PluginPopupRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  });
  Future<String> showPluginNotice(
    NyxPluginAccess access,
    PluginNoticeRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  });
  Future<void> clearPluginNotices(NyxPluginAccess access, {String? id});
}

extension NyxPluginUiInteraction on NyxPluginUi {
  NyxPluginInteractionPorts get _interactions {
    final ports = _runtime._ports;
    if (ports is! NyxPluginInteractionPorts) {
      throw UnsupportedError('宿主未提供插件交互服务');
    }
    return ports as NyxPluginInteractionPorts;
  }

  Future<PluginPopupResult> popup(
    PluginPopupRequest request, {
    NyxPluginCancellationToken? cancellationToken,
  }) async {
    _host._require('ui.render');
    bool current() =>
        _host.isCurrent && !(cancellationToken?.isCancelled ?? false);
    if (!current()) throw const PluginInteractionCancelled();
    final cancelled = Future.any<void>([
      _host.revoked,
      if (cancellationToken != null) cancellationToken.whenCancelled,
    ]);
    final result = await Future.any<PluginPopupResult>([
      _interactions.showPluginPopup(
        _host._access,
        request,
        requestCurrent: current,
        cancelled: cancelled,
      ),
      cancelled.then<PluginPopupResult>(
        (_) => throw const PluginInteractionCancelled(),
      ),
    ]);
    if (!current()) throw const PluginInteractionCancelled();
    return result;
  }

  Future<String> notify(
    PluginNoticeRequest request, {
    NyxPluginCancellationToken? cancellationToken,
  }) async {
    _host._require('ui.render');
    bool current() =>
        _host.isCurrent && !(cancellationToken?.isCancelled ?? false);
    if (!current()) throw const PluginInteractionCancelled();
    final id = await _host._access._call(
      () => _interactions.showPluginNotice(
        _host._access,
        request,
        requestCurrent: current,
        cancelled: Future.any<void>([
          _host.revoked,
          if (cancellationToken != null) cancellationToken.whenCancelled,
        ]),
      ),
    );
    if (!current()) throw const PluginInteractionCancelled();
    return id;
  }

  Future<void> clearNotices({String? id}) async {
    _host._require('ui.render');
    if (id != null && (id.isEmpty || id.length > 128)) {
      throw ArgumentError('通知标识无效');
    }
    await _host._access._call(
      () => _interactions.clearPluginNotices(_host._access, id: id),
    );
  }
}
