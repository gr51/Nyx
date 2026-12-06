// 将卡片弹窗与通知交给页面注入的统一服务，按原生文档归属清理并响应请求撤销。
part of 'chat_card_script_host.dart';

extension _CardScriptInteractions on ChatCardScriptHost {
  Future<Object?> _dispatchInteraction(
    String method,
    Map<String, Object?> params,
    ChatCardScriptRequestContext request,
  ) async {
    _check(request.isCurrent);
    final service = interactionService;
    if (service == null) throw StateError('unavailable');
    if (_interactionOwners.length >= 32 &&
        !_interactionOwners.containsKey(request.documentId)) {
      throw StateError('limit');
    }
    final owner = _interactionOwners.putIfAbsent(
      request.documentId,
      Object.new,
    );
    final cancelled = Future.any<void>([
      _interactionLifetime.future,
      request.revoked,
    ]);
    try {
      switch (method) {
        case 'ui.popup':
          ChatCardScriptHost._keys(params, const {
            'kind',
            'message',
            'title',
            'defaultValue',
            'confirmLabel',
            'cancelLabel',
            'multiline',
            'customButtons',
          });
          final result = await service.popup(
            PluginPopupRequest.fromJson(params),
            owner: owner,
            isCurrent: () => _current(request.isCurrent),
            cancelled: cancelled,
          );
          _check(request.isCurrent);
          return result.toJson();
        case 'ui.notice':
          ChatCardScriptHost._keys(params, const {
            'message',
            'title',
            'kind',
            'durationMs',
            'id',
          });
          final id = await service.notify(
            PluginNoticeRequest.fromJson(params),
            owner: owner,
            isCurrent: () => _current(request.isCurrent),
            // 通知正常回执后继续可见；文档释放和宿主关闭负责撤销。
            cancelled: _interactionLifetime.future,
          );
          final native = request.nativeLease;
          if (native != null) {
            unawaited(
              native.ended.then<void>((reason) async {
                if (reason != null) {
                  await service.clearNotices(owner: owner, id: id);
                }
              }),
            );
          }
          if (!_current(request.isCurrent)) {
            await service.clearNotices(owner: owner, id: id);
            throw StateError('unavailable');
          }
          return id;
        case 'ui.notice.clear':
          ChatCardScriptHost._keys(params, const {'id'});
          final id = params['id'];
          if (id != null && (id is! String || id.isEmpty || id.length > 128)) {
            throw StateError('invalid');
          }
          await service.clearNotices(owner: owner, id: id as String?);
          return null;
        default:
          throw StateError('unavailable');
      }
    } on PluginInteractionCancelled {
      throw StateError('revoked');
    } on ArgumentError {
      throw StateError('invalid');
    } on TypeError {
      throw StateError('invalid');
    }
  }
}
