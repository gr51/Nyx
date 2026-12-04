// 把酒馆助手 API 外观与协议映射封装在独立兼容 feature 中。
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

  static const _nativeMethods = <String>{
    'session.state',
    'state.snapshot',
    'state.reset',
    'state.persist',
    'chat.get',
    'chat.messages.get',
    'chat.messages.last',
    'chat.draft.get',
    'chat.draft.set',
    'chat.messages.set',
    'chat.messages.create',
    'chat.messages.delete',
    'chat.messages.rotate',
    'vars.get',
    'vars.replace',
    'event.subscribe',
    'event.unsubscribe',
    'event.emit',
    'event.emitAndWait',
    'event.ack',
    'prompt.inject',
    'script.buttons.set',
    'events.subscribe',
    'events.unsubscribe',
    'events.emit',
    'events.emitAndWait',
    'resource.snapshot',
    'resource.worldbook.get',
    'resource.worldbook.document',
    'resource.worldbook.replace',
    'resource.worldbook.entries',
    'resource.worldbook.settings',
    'resource.worldbook.settings.set',
    'resource.worldbook.character',
    'resource.worldbook.names',
    'resource.worldbook.characterNames',
    'resource.worldbook.chatName',
    'resource.worldbook.globalNames',
    'worldbook.globalNames',
    'worldbook.names',
    'worldbook.entries',
    'worldbook.chatName',
    'character.get',
    'persona.get',
    'preset.get',
    'session.resources',
    'resource.document',
    'macro.substitute',
    'commands.execute',
    'helper.version',
    'generation.start',
    'generation.raw',
    'generation.cancel',
    'storage.entries.set',
    'storage.entries.remove',
    'storage.entries.clear',
    'storage.entries.reset',
  };

  static const _methods = <String, String>{
    'state.flush': 'state.persist',
    'chat.set': 'chat.messages.set',
    'chat.create': 'chat.messages.create',
    'chat.delete': 'chat.messages.delete',
    'chat.rotate': 'chat.messages.rotate',
    'vars.set': 'vars.replace',
    'events.emit': 'events.emit',
    'worldbook.get': 'resource.worldbook.get',
    'worldbook.document': 'resource.worldbook.document',
    'worldbook.replace': 'resource.worldbook.replace',
    'worldbook.entries': 'resource.worldbook.entries',
    'worldbook.settings': 'resource.worldbook.settings',
    'worldbook.settings.set': 'resource.worldbook.settings.set',
    'worldbook.character': 'resource.worldbook.character',
    'slash.trigger': 'commands.execute',
    'generate.start': 'generation.start',
    'generate.raw': 'generation.raw',
    'generate.cancel': 'generation.cancel',
    'storage.set': 'storage.entries.set',
    'storage.remove': 'storage.entries.remove',
    'storage.clear': 'storage.entries.clear',
    'storage.reset': 'storage.entries.reset',
  };

  /// 兼容旧别名及 runtime 已转换的原生方法，但不扩大宿主的授权范围。
  static TavernNativeRequest mapRequest(
    String method,
    Map<String, Object?> params,
  ) {
    final native =
        _methods[method] ??
        (_nativeMethods.contains(method)
            ? method
            : TavernProtocol.fail(TavernError.unavailable));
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
