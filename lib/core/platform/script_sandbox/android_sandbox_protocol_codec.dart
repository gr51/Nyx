// 负责 Android 沙箱 Pigeon 消息与共享 WebHost 协议对象之间的纯编解码与错误映射。
import 'package:flutter/services.dart';

import '../generated/web_host.g.dart' as web_host;
import '../web_host_port.dart';
import 'sandbox_script_lease.dart';

web_host.WebHostScopeMessage encodeWebHostScope(WebHostScope scope) =>
    web_host.WebHostScopeMessage(
      sessionId: scope.sessionId,
      epoch: scope.epoch,
      generation: scope.generation,
    );

WebHostScope decodeWebHostScope(web_host.WebHostScopeMessage scope) => (
  sessionId: scope.sessionId,
  epoch: scope.epoch,
  generation: scope.generation,
);

WebHostException decodeWebHostCommandFailure(
  web_host.WebHostCommandResult result,
) {
  final failure = result.failure;
  if (failure == null) return const WebHostException('failed');
  final code = switch (failure.code) {
    web_host.WebHostFailureCode.unavailable => 'unavailable',
    web_host.WebHostFailureCode.busy => 'busy',
    web_host.WebHostFailureCode.stale => 'stale',
    web_host.WebHostFailureCode.invalidInput => 'invalid_input',
    web_host.WebHostFailureCode.inputTooLarge => 'input_too_large',
    web_host.WebHostFailureCode.forbidden => 'forbidden',
    web_host.WebHostFailureCode.limit => 'resource_limit',
    web_host.WebHostFailureCode.timeout => 'timeout',
    web_host.WebHostFailureCode.closed => 'closed',
    web_host.WebHostFailureCode.failed => 'failed',
    web_host.WebHostFailureCode.rendererGone => 'renderer_gone',
    web_host.WebHostFailureCode.notFound => 'not_found',
    web_host.WebHostFailureCode.conflict => 'conflict',
    web_host.WebHostFailureCode.saveFailed => 'save_failed',
    web_host.WebHostFailureCode.denied => 'denied',
  };
  final recovery = switch (failure.recovery) {
    web_host.WebHostRecoveryAction.retry => WebHostRecovery.retry,
    web_host.WebHostRecoveryAction.remount => WebHostRecovery.remount,
    _ => WebHostRecovery.none,
  };
  return WebHostException(code, recovery: recovery);
}

// Pigeon 在通道未注册时返回 channel-error；与旧 MethodChannel 的
// MissingPluginException 同义，统一归类为宿主不可用。
WebHostException decodeWebHostPlatformFailure(PlatformException error) =>
    WebHostException(
      error.code == 'channel-error' ? 'unavailable' : error.code,
    );

web_host.WebHostFailureMessage encodeWebHostFailure(WebHostFailure failure) =>
    web_host.WebHostFailureMessage(
      code: switch (failure.code) {
        'unavailable' => web_host.WebHostFailureCode.unavailable,
        'busy' => web_host.WebHostFailureCode.busy,
        'stale' => web_host.WebHostFailureCode.stale,
        'invalid' ||
        'invalid_input' => web_host.WebHostFailureCode.invalidInput,
        'input_too_large' => web_host.WebHostFailureCode.inputTooLarge,
        'forbidden' => web_host.WebHostFailureCode.forbidden,
        'limit' || 'resource_limit' => web_host.WebHostFailureCode.limit,
        'timeout' => web_host.WebHostFailureCode.timeout,
        'closed' => web_host.WebHostFailureCode.closed,
        'renderer_gone' => web_host.WebHostFailureCode.rendererGone,
        'not_found' => web_host.WebHostFailureCode.notFound,
        'conflict' => web_host.WebHostFailureCode.conflict,
        'save_failed' => web_host.WebHostFailureCode.saveFailed,
        'denied' => web_host.WebHostFailureCode.denied,
        _ => web_host.WebHostFailureCode.failed,
      },
      recovery: switch (failure.recovery) {
        WebHostRecovery.retry => web_host.WebHostRecoveryAction.retry,
        WebHostRecovery.remount => web_host.WebHostRecoveryAction.remount,
        WebHostRecovery.none => web_host.WebHostRecoveryAction.none,
      },
    );

WebHostFailure decodeWebHostRevocationFailure(
  web_host.WebHostRevocationReason? reason,
) => WebHostFailure(switch (reason) {
  web_host.WebHostRevocationReason.cancelled => 'cancelled',
  web_host.WebHostRevocationReason.timeout => 'timeout',
  web_host.WebHostRevocationReason.stale => 'stale',
  web_host.WebHostRevocationReason.unavailable => 'unavailable',
  web_host.WebHostRevocationReason.closed => 'closed',
  null => 'stale',
});

WebHostDocumentIdentity decodeWebHostDocumentIdentity(
  WebHostInstance instance,
  web_host.WebHostDocumentIdentity document,
) => WebHostDocumentIdentity(
  instance: instance,
  revision: document.revision,
  frameId: document.frameId,
  documentUrl: document.documentUrl,
  documentLeaseId: document.documentLeaseId,
  origin: document.origin,
  isMainFrame: document.isMainFrame,
);

Map<Object?, Object?> buildSandboxScriptRequestPayload(
  web_host.WebHostEventMessage event,
  Map<String, Object?> payload,
) {
  final request = event.request;
  final document = request?.document;
  if (request == null || document == null) {
    throw const WebHostException('stale');
  }
  return {
    ...payload,
    'sessionId': event.scope.sessionId,
    'epoch': event.scope.epoch,
    'generation': event.scope.generation,
    'id': document.frameId,
    'documentUrl': document.documentUrl,
    'documentLeaseId': document.documentLeaseId,
    'revision': document.revision,
    'requestId': request.requestId,
    'requestLeaseId': request.requestLeaseId,
    'remainingTimeoutMs': event.remainingTimeoutMs,
  };
}

WebHostMessage decodeSandboxScriptMessage(
  WebHostInstance instance,
  Map<Object?, Object?> raw, {
  required int currentRevision,
}) {
  final identity = readCompatibilityScriptIdentity(raw);
  final method = raw['method'];
  if (identity == null ||
      method is! String ||
      identity.sessionId != instance.scope.sessionId ||
      identity.epoch != instance.scope.epoch ||
      identity.generation != instance.scope.generation ||
      (raw.containsKey('backgroundScriptId')
          ? identity.revision != 1
          : identity.revision != currentRevision)) {
    throw const WebHostException('stale');
  }
  final uri = Uri.tryParse(identity.documentUrl);
  if (uri == null ||
      uri.scheme != 'https' ||
      !RegExp(r'^[0-9a-f-]{36}\.invalid$').hasMatch(uri.host) ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !(raw.containsKey('backgroundScriptId')
          ? RegExp(r'^/background/[0-9a-f-]{36}$').hasMatch(uri.path) &&
                identity.frameId == 'background-${uri.pathSegments.last}'
          : RegExp('^/frame/${RegExp.escape(identity.frameId)}/[1-9][0-9]*\$')
                .hasMatch(uri.path))) {
    throw const WebHostException('invalid_input');
  }
  return WebHostMessage(
    document: WebHostDocumentIdentity(
      instance: instance,
      revision: identity.revision,
      frameId: identity.frameId,
      documentUrl: identity.documentUrl,
      documentLeaseId: identity.documentLeaseId,
      origin: uri.origin,
      // 原生 relay 核验的是显式挂载的作者子文档，不把它提升为主帧。
      isMainFrame: false,
    ),
    eventId: identity.requestLeaseId,
    name: method,
    capability: method,
    payload: {
      for (final entry in raw.entries) entry.key as String: entry.value,
    },
    request: (
      requestId: identity.requestId,
      requestLeaseId: identity.requestLeaseId,
    ),
  );
}

web_host.WebHostDocumentIdentity encodeSandboxControlDocument(
  Map<String, Object?> arguments,
) {
  final url = arguments['documentUrl']! as String;
  return web_host.WebHostDocumentIdentity(
    frameId: arguments['frameId']! as String,
    documentUrl: url,
    documentLeaseId: arguments['documentLeaseId']! as String,
    revision: arguments['revision']! as int,
    origin: Uri.parse(url).origin,
    isMainFrame: false,
  );
}
