// 声明 Android 内核平台视图的双向 RPC Pigeon 契约。
import 'package:pigeon/pigeon.dart';

// 使用锁定的 Pigeon 30.0.4；仅在生成器与双端适配器可一并接通时生成：
// dart run pigeon --input pigeons/kernel_host.dart
// 每个 viewId 使用独立原始绑定名，并传给 HostApi 的 messageChannelSuffix
// 与 FlutterApi 的 messageChannelSuffix，隔离不同内核视图的 RPC。
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/core/platform/generated/kernel_host.g.dart',
    dartPackageName: 'nyx',
    kotlinOut:
        'android/app/src/main/kotlin/app/nyx/nyx/kernel/KernelHostApi.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'app.nyx.nyx.kernel',
      errorClassName: 'KernelHostPigeonError',
      useJni: false,
    ),
  ),
)
class KernelHostScopeMessage {
  KernelHostScopeMessage({
    required this.sessionId,
    required this.epoch,
    required this.frameId,
  });

  String sessionId;
  int epoch;
  String frameId;
}

class KernelHostStartRequest {
  KernelHostStartRequest({
    required this.scope,
    required this.features,
  });

  KernelHostScopeMessage scope;
  List<String> features;
}

class KernelHostRawMessage {
  KernelHostRawMessage({
    required this.scope,
    required this.raw,
  });

  KernelHostScopeMessage scope;
  String raw;
}

/// start 等待原生握手结果；send 接受或拒绝单条原始 RPC；close 等待回收。
/// scope 在每次命令中显式传递，原生与 Dart 均校验完整运行身份。
@HostApi()
abstract class NyxKernelHostControlApi {
  @asyncCallback
  bool start(KernelHostStartRequest request);

  @asyncCallback
  bool send(KernelHostRawMessage message);

  @asyncCallback
  void close(KernelHostScopeMessage scope);
}

/// 原生发起 receive 请求并等待 Dart 原始 JSON 回包；closed 撤销同 scope 运行。
/// 回调处理方对迟到或重复的 scope 执行忽略，不向新运行转发旧消息。
@FlutterApi()
abstract class NyxKernelHostCallbackApi {
  @asyncCallback
  String receive(KernelHostRawMessage message);

  @asyncCallback
  void closed(KernelHostScopeMessage scope);
}
