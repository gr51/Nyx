// 把酒馆助手 API 外观与协议映射封装在独立兼容 feature 中。
import 'package:nyx/core/platform/compatibility/compatibility_method_catalog.dart';
import 'tavern_protocol.dart';
import 'jsr_compat_bridge_script.dart';

/// 经过 JSON 边界校验后交给原生宿主的请求。
final class TavernNativeRequest {
  const TavernNativeRequest._(this.method, this.params);

  final String method;
  final Map<String, Object?> params;
}

/// 酒馆脚本协议入口；业务状态和操作仍由 Nyx 原生宿主实现。
final class TavernCompatibilityBridge {
  const TavernCompatibilityBridge({this.version = '4.12.2'});

  final String version;

  static const protocolVersion = JsrCompatBridgeScript.protocolVersion;
  static const cardHostCapabilities =
      JsrCompatBridgeScript.cardHostCapabilities;
  static final cardHostCapabilitiesWithWorldbookWrites =
      JsrCompatBridgeScript.cardHostCapabilitiesWithWorldbookWrites;

  /// 兼容旧别名及 runtime 已转换的原生方法，但不扩大宿主的授权范围。
  static TavernNativeRequest mapRequest(
    String method,
    Map<String, Object?> params,
  ) {
    final native =
        CompatibilityMethodCatalog.bridgeMethods[method] ??
        TavernProtocol.fail(TavernError.unavailable);
    final safe = TavernProtocol.object(params);
    if (native == 'chat.messages.set' || native == 'chat.messages.create') {
      final field = native == 'chat.messages.set' ? 'patches' : 'drafts';
      final source = method == native ? field : 'messages';
      if (!safe.containsKey(source) ||
          const {
            'messages',
            'patches',
            'drafts',
          }.any((key) => key != source && safe.containsKey(key))) {
        TavernProtocol.fail(TavernError.invalid);
      }
      if (source != field) {
        // 只重命名负载字段；其余参数原样交由宿主验证，不能在转换时吞掉。
        return TavernNativeRequest._(
          native,
          Map<String, Object?>.unmodifiable({
            for (final entry in safe.entries)
              (entry.key == source ? field : entry.key): entry.value,
          }),
        );
      }
    }
    return TavernNativeRequest._(native, safe);
  }

  String generate({
    Map<String, Object?> initialState = const {},
    Map<String, Object> hostCapabilities = const {},
  }) => JsrCompatBridgeScript(version: version)
      .generate(initialState: initialState, hostCapabilities: hostCapabilities);
}
