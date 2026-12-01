// 验证酒馆兼容桥把公开助手入口映射到原生方法，且不扩大宿主授权范围。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_compatibility_bridge.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';

void main() {
  final map = TavernCompatibilityBridge.mapRequest;
  Matcher failure(TavernError code) => throwsA(
    isA<TavernFailure>().having((error) => error.code, 'code', code),
  );

  test('旧方法及已规范方法均保留参数，未知方法不因同前缀而放行', () {
    const methods = {
      'state.flush': 'state.persist',
      'chat.delete': 'chat.messages.delete',
      'chat.rotate': 'chat.messages.rotate',
      'vars.set': 'vars.replace',
      'events.emit': 'events.emit',
      'chat.messages.get': 'chat.messages.get',
      'vars.get': 'vars.get',
      'resource.worldbook.names': 'resource.worldbook.names',
      'session.resources': 'session.resources',
      'macro.substitute': 'macro.substitute',
      'helper.version': 'helper.version',
      'generation.raw': 'generation.raw',
      'storage.entries.set': 'storage.entries.set',
      'worldbook.get': 'resource.worldbook.get',
      'worldbook.replace': 'resource.worldbook.replace',
      'worldbook.entries': 'resource.worldbook.entries',
      'worldbook.settings': 'resource.worldbook.settings',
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
    const params = {'expectedRevision': 7, 'opId': 'op', 'extra': true};
    for (final entry in methods.entries) {
      for (final method in [entry.key, entry.value]) {
        final request = map(method, params);
        expect(request.method, entry.value);
        expect(request.params, params);
      }
    }
    expect(() => map('storage.entries.other', {}), failure(TavernError.unavailable));
  });

  test('消息转换只重命名负载并深拷贝，规范请求可以再次经过映射', () {
    for (final action in ['set', 'create']) {
      final field = action == 'set' ? 'patches' : 'drafts';
      final message = {'message': '原文'};
      final params = {
        'messages': [message],
        'options': {'refresh': 'none'},
        'expectedRevision': 7,
        'opId': 'op',
        'extra': true,
      };
      final request = map('chat.$action', params);
      message['message'] = '改写';
      expect(request.method, 'chat.messages.$action');
      expect(request.params, {
        field: [{'message': '原文'}],
        'options': {'refresh': 'none'},
        'expectedRevision': 7,
        'opId': 'op',
        'extra': true,
      });
      final again = map(request.method, request.params);
      expect(again.method, request.method);
      expect(again.params, request.params);
    }
  });

  test('旧与规范消息字段不可混用、缺失或以错误别名替代', () {
    for (final action in ['set', 'create']) {
      final field = action == 'set' ? 'patches' : 'drafts';
      final other = action == 'set' ? 'drafts' : 'patches';
      final legacy = 'chat.$action';
      final native = 'chat.messages.$action';
      for (final method in [legacy, native]) {
        expect(() => map(method, {}), failure(TavernError.invalid));
        expect(() => map(method, {'messages': [], field: null}), failure(TavernError.invalid));
        expect(() => map(method, {field: [], other: []}), failure(TavernError.invalid));
      }
      expect(() => map(legacy, {field: []}), failure(TavernError.invalid));
      expect(() => map(native, {'messages': []}), failure(TavernError.invalid));
    }
  });

  test('旧入口和规范入口均执行内核 JSON 边界', () {
    for (final method in ['vars.set', 'vars.replace']) {
      expect(() => map(method, {'variables': {'constructor': 1}}), failure(TavernError.invalid));
      expect(() => map(method, {'value': Object()}), failure(TavernError.invalid));
      expect(() => map(method, {'value': List.filled(2049, 0)}), failure(TavernError.limit));
    }
  });
}
