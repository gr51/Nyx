// 管理沙箱后台脚本的启停意图、挂载代次追踪、状态通告与租约请求分发。
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../web_host_port.dart';
import 'background_scripts.dart';
import 'sandbox_script_lease.dart';
import 'sandbox_surface_models.dart';

typedef SandboxBackgroundFrameBinding = ({
  String scriptId,
  int mount,
  SandboxScriptFrameGate gate,
});

final class SandboxBackgroundController {
  SandboxBackgroundController({
    required this.sessionId,
    required this.epoch,
    required this.scriptSet,
    required this.enabledScriptMethods,
    required this.isVisible,
    required this.scriptLeases,
    this.onRequest,
  });

  final String sessionId;
  final int epoch;
  final SandboxBackgroundScriptSet? scriptSet;
  final Set<String> enabledScriptMethods;
  final bool Function() isVisible;
  final SandboxScriptLeaseRegistry scriptLeases;
  final SandboxBackgroundScriptRequest? onRequest;

  static final _backgroundDocumentUrl = RegExp(
    r'^https://[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.invalid/background/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static const _backgroundEventKeys = {
    'sessionId',
    'epoch',
    'generation',
    'documentKind',
    'id',
    'revision',
    'documentUrl',
    'mount',
    'state',
  };

  final _frames = <String, SandboxBackgroundFrameBinding>{};
  final _statuses = <String, SandboxBackgroundScriptStatus>{};
  final _documents = <String, String>{};
  final _mounts = <String, int>{};
  final _retiredMounts = <String, int>{};
  final _statusRevision = ValueNotifier(0);

  bool activeWanted = false;
  int _requestSerial = 0;

  ValueListenable<int> get statusRevision => _statusRevision;
  Map<String, SandboxBackgroundScriptStatus> get statuses =>
      Map.unmodifiable(_statuses);

  SandboxBackgroundFrameBinding? frameOf(String frameId) => _frames[frameId];

  int nextActivationSerial() => ++_requestSerial;
  bool isCurrentActivationSerial(int serial) => serial == _requestSerial;

  void resetForStart() {
    _retiredMounts.clear();
    _clearStatuses();
    _statusRevision.value++;
  }

  void resetForDetach() {
    revokeFrames();
    activeWanted = false;
    _retiredMounts.clear();
    _clearStatuses();
    _statusRevision.value++;
  }

  void revokeFrames({String? url}) {
    for (final entry in _frames.entries.toList()) {
      if (url != null && entry.value.gate.document?.url != url) continue;
      entry.value.gate.blocked = true;
      scriptLeases.revokeAll(
        SandboxScriptRevocation.stale,
        frameId: entry.key,
      );
      _frames.remove(entry.key);
    }
  }

  void _clearStatuses() {
    _statuses.clear();
    _documents.clear();
    _mounts.clear();
  }

  void receiveState(
    Map<Object?, Object?> value, {
    required bool ready,
    required bool scriptsEnabled,
    required int generation,
  }) {
    if ((!ready && value['state'] != 'revoked') ||
        !scriptsEnabled ||
        scriptSet == null ||
        value['sessionId'] != sessionId ||
        value['epoch'] != epoch ||
        value['generation'] != generation ||
        value.length != _backgroundEventKeys.length ||
        !value.keys.every(_backgroundEventKeys.contains) ||
        value['documentKind'] != 'background') {
      return;
    }
    final id = value['id'];
    final revision = value['revision'];
    final documentUrl = value['documentUrl'];
    final mount = value['mount'];
    final rawState = value['state'];
    if (id is! String ||
        revision is! int ||
        mount is! int ||
        mount < 1 ||
        documentUrl is! String ||
        documentUrl.length > 512 ||
        !_backgroundDocumentUrl.hasMatch(documentUrl) ||
        rawState is! String) {
      return;
    }
    final script = scriptSet!.scripts
        .where((candidate) => candidate.id == id)
        .firstOrNull;
    if (script == null || revision != 1) return;
    final previousUrl = _documents[id];
    final previousMount = _mounts[id];
    if (rawState == 'revoked' ||
        rawState == 'failed' ||
        rawState == 'timeout') {
      revokeFrames(url: documentUrl);
    }
    if (rawState == 'revoked') {
      _retiredMounts.update(
        id,
        (previous) => mount > previous ? mount : previous,
        ifAbsent: () => mount,
      );
      if (previousUrl == documentUrl && previousMount == mount) {
        _documents.remove(id);
        _mounts.remove(id);
        _statuses.remove(id);
        _statusRevision.value++;
      }
      return;
    }
    final status = switch (rawState) {
      'ready' => SandboxBackgroundScriptStatus.ready,
      'failed' => SandboxBackgroundScriptStatus.failed,
      'timeout' => SandboxBackgroundScriptStatus.timeout,
      _ => null,
    };
    if (status == null ||
        mount <= (_retiredMounts[id] ?? 0) ||
        (previousUrl != null &&
            (previousUrl != documentUrl || mount <= (previousMount ?? 0)))) {
      return;
    }
    // native 可见性恢复会自主挂载；有效 scope/mount 的终态无需等待 Dart ACK。
    if (!activeWanted || mount <= (_retiredMounts[id] ?? 0)) {
      return;
    }
    _documents[id] = documentUrl;
    _mounts[id] = mount;
    _statuses[id] = status;
    _statusRevision.value++;
  }

  Future<Object?> handleRequest(
    Map<Object?, Object?> value, {
    required bool Function() isReady,
    required SandboxSurfaceState Function() readState,
    required int generation,
    WebHostMessageLease? sharedLease,
  }) async {
    final identity = readCompatibilityScriptIdentity(value);
    final id = value['backgroundScriptId'];
    final mount = value['backgroundMount'];
    final method = value['method'];
    final params = value['params'];
    final timeout = value['remainingTimeoutMs'];
    final callback = onRequest;
    if (!isReady() ||
        !activeWanted ||
        !isVisible() ||
        callback == null ||
        identity == null ||
        id is! String ||
        mount is! int ||
        mount < 1 ||
        method is! String ||
        !enabledScriptMethods.contains(method) ||
        params is! Map ||
        timeout is! int ||
        timeout <= 0 ||
        timeout > compatibilityScriptMaxTimeout.inMilliseconds ||
        identity.sessionId != sessionId ||
        identity.epoch != epoch ||
        identity.generation != generation ||
        identity.revision != 1 ||
        !_backgroundDocumentUrl.hasMatch(identity.documentUrl) ||
        identity.frameId !=
            'background-${Uri.parse(identity.documentUrl).pathSegments.last}' ||
        mount <= (_retiredMounts[id] ?? 0) ||
        (sharedLease != null && !sharedLease.isCurrent())) {
      throw const WebHostException('stale');
    }
    final script = scriptSet?.scripts
        .where((script) => script.id == id)
        .firstOrNull;
    if (script == null) throw const WebHostException('unavailable');
    final document = (
      url: identity.documentUrl,
      leaseId: identity.documentLeaseId,
    );
    final bound = _frames.putIfAbsent(
      identity.frameId,
      () => (scriptId: id, mount: mount, gate: SandboxScriptFrameGate()),
    );
    final gate = bound.gate;
    if (bound.scriptId != id ||
        bound.mount != mount ||
        !gate.admits(document)) {
      throw const WebHostException('stale');
    }
    if (sharedLease != null) {
      unawaited(
        sharedLease.ended.then((failure) {
          if (failure != null) {
            scriptLeases.revoke(identity, SandboxScriptRevocation.stale);
          }
        }),
      );
    }
    try {
      bool leaseCurrent() {
        final ready = isReady();
        final visible = isVisible();
        final gateSame = identical(_frames[identity.frameId]?.gate, gate);
        final admits = gate.admits(document);
        final ok =
            ready &&
            activeWanted &&
            visible &&
            (sharedLease == null || sharedLease.isCurrent()) &&
            gateSame &&
            admits;
        if (kDebugMode && !ok) {
          debugPrint(
            '[SandboxSurface] background lease stale ready=$ready '
            'wanted=$activeWanted visible=$visible '
            'gate=$gateSame admits=$admits '
            'frame=${identity.frameId} state=${readState()}',
          );
        }
        return ok;
      }

      return await scriptLeases.run(
        identity,
        remainingTimeout: Duration(milliseconds: timeout),
        isCurrent: leaseCurrent,
        dispatch: (lease) {
          gate.document ??= document;
          return callback(
            script,
            method,
            normalizeSandboxPlatformMap(params),
            lease,
          );
        },
      );
    } on SandboxScriptLeaseRejection catch (error) {
      throw WebHostException(error.code);
    }
  }

  void dispose() {
    _statusRevision.dispose();
  }
}
