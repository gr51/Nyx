// 验证 JSR 兼容桥接脚本的公开 API、变量作用域与安全配置编码。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/jsr_compat_bridge_script.dart';

void main() {
  group('JsrCompatBridgeScript', () {
    test('卡片首帧配置保留 localStorage 任意字符串键', () {
      final script = const JsrCompatBridgeScript().generate(
        initialState: {
          'localStorage': <String, String>{'__proto__': 'literal'},
        },
      );
      final config = jsonDecode(
        script.substring(script.lastIndexOf('})(') + 3, script.length - 2),
      ) as Map<String, dynamic>;
      expect(config['state']['localStorage'], [
        ['__proto__', 'literal'],
      ]);
    });

    test('所有要求的助手入口都位于公开 API 并发布到 window 与 TavernHelper', () {
      final script = const JsrCompatBridgeScript().generate();
      final api = RegExp(r'const api = \{([\s\S]*?)\n\};')
          .firstMatch(script)!
          .group(1)!;
      for (final name in [
        'getTavernHelperVersion',
        'getChatMessages',
        'getVariables',
        'insertVariables',
        'eventOn',
        'eventOnce',
        'eventMakeFirst',
        'eventMakeLast',
        'eventClearEvent',
        'eventClearListener',
        'eventClearAll',
        'generate',
        'injectPrompts',
        'substitudeMacros',
        'getLorebookEntries',
        'getWorldbookNames',
        'getCharWorldbookNames',
        'getChatWorldbookName',
        'getWorldbook',
        'getGlobalWorldbookNames',
        'replaceWorldbook',
        'updateWorldbookWith',
      ]) {
        expect(api, matches(RegExp('\\b$name\\b')), reason: '$name 必须可由脚本调用');
      }
      expect(script, contains('Object.assign(window, api)'));
      expect(
        script,
        contains(
          'window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api)',
        ),
      );
      expect(api, contains("generateUsing('generate.start',input)"));
      expect(
        script,
        contains(
          "return exposeWorldbookRead(await readWorldbook(name, 'worldbook.entries', options));",
        ),
      );
    });

    test('getVariables 包含七个受校验作用域及消息、脚本和扩展定位', () {
      final script = const JsrCompatBridgeScript().generate();
      final scopeList = RegExp(r"if \(!\[([^\]]+)\]\.includes\(type\)\)")
          .firstMatch(script)!
          .group(1)!;
      final scopes = RegExp(r"'([^']+)'")
          .allMatches(scopeList)
          .map((match) => match.group(1));
      expect(
        scopes,
        unorderedEquals([
          'global',
          'character',
          'preset',
          'chat',
          'message',
          'script',
          'extension',
        ]),
      );
      expect(script, contains('function getVariables(option)'));
      expect(script, contains('clone(readVariables(t))'));
      expect(script, contains('swipes_data[t.swipe_id]'));
      expect(script, contains("t.type + ':' + t[t.type + '_id']"));
    });

    test('通用桥不默认声称宿主支持，卡片能力明确标出部分支持与未接通入口', () {
      final generic = const JsrCompatBridgeScript().generate();
      final genericConfig = jsonDecode(
        generic.substring(generic.lastIndexOf('})(') + 3, generic.length - 2),
      ) as Map<String, dynamic>;
      expect(genericConfig['hostCapabilities'], isEmpty);
      final card = const JsrCompatBridgeScript().generate(
        hostCapabilities: JsrCompatBridgeScript.cardHostCapabilities,
      );
      final config = jsonDecode(
        card.substring(card.lastIndexOf('})(') + 3, card.length - 2),
      ) as Map<String, dynamic>;
      final capabilities = config['hostCapabilities'] as Map<String, dynamic>;
      expect(capabilities['state.flush'], isTrue);
      for (final name in [
        'chat.set',
        'slash.trigger',
        'worldbook.entries',
        'worldbook.settings',
        'worldbook.character',
        'worldbook.get',
        'worldbook.names',
        'worldbook.characterNames',
        'worldbook.chatName',
      ]) {
        expect(capabilities[name], 'partial', reason: name);
      }
      for (final name in [
        'chat.create',
        'chat.delete',
        'chat.rotate',
        'worldbook.replace',
        'generate.start',
        'generate.raw',
        'generate.cancel',
        'prompt.inject',
        'events.emit',
        'vars.write.character',
        'vars.read.global',
      ]) {
        expect(capabilities[name], isFalse, reason: name);
      }
      expect(card, contains("fail('unsupported')"));
      expect(card, contains('getNyxCapabilities: () => capabilities'));
      expect(card, contains('getNyxBridgeState: () => Object.freeze'));
    });

    test('所有公开 API 都有能力映射或精确的宿主能力别名', () {
      final script = const JsrCompatBridgeScript().generate();
      final api = RegExp(r'const api = \{([\s\S]*?)\n\};')
          .firstMatch(script)!
          .group(1)!;
      final aliases = RegExp(
        r'const publicCapabilityAliases = Object.freeze\(\{([\s\S]*?)\n\}\);',
      ).firstMatch(script)!.group(1)!;
      final names = RegExp(
        r'^\s{2}([A-Za-z_$][\w$]*)(?::|,|\s)',
        multiLine: true,
      ).allMatches(api).map((m) => m.group(1)).toSet();
      final mapped = RegExp(r"([A-Za-z_$][\w$]*)\s*:\s*'")
          .allMatches(aliases)
          .map((m) => m.group(1))
          .toSet();
      expect(names.difference(mapped), isEmpty);
      expect(
        script,
        contains(
          "requireCapability('getTavernHelperVersion'); return config.version",
        ),
      );
    });

    test('兼容请求转换到规范原生方法并保留完整写入参数', () {
      final script = const JsrCompatBridgeScript().generate();
      for (final mapping in [
        "case 'chat.set': return ['chat.messages.set', { patches: params.messages,",
        "case 'chat.create': return ['chat.messages.create', { drafts: params.messages,",
        "case 'chat.delete': return ['chat.messages.delete', { message_ids: params.message_ids,",
        "case 'chat.rotate': return ['chat.messages.rotate', { begin: params.begin, middle: params.middle,",
        "case 'vars.set': return ['vars.replace', params]",
        "case 'state.flush': return ['state.persist', params]",
        "case 'worldbook.get': return ['resource.worldbook.get', params]",
        "case 'worldbook.replace': return ['resource.worldbook.replace', params]",
        "case 'worldbook.entries': return ['resource.worldbook.entries', params]",
        "case 'worldbook.settings': return ['resource.worldbook.settings', params]",
        "case 'worldbook.character': return ['resource.worldbook.character', params]",
        "case 'slash.trigger': return ['commands.execute', params]",
        "case 'generate.start': return ['generation.start', params]",
        "case 'generate.raw': return ['generation.raw', params]",
        "case 'generate.cancel': return ['generation.cancel', params]",
        "case 'storage.set': return ['storage.entries.set', params]",
        "case 'storage.remove': return ['storage.entries.remove', params]",
        "case 'storage.clear': return ['storage.entries.clear', params]",
        "case 'storage.reset': return ['storage.entries.reset', params]",
      ]) {
        expect(script, contains(mapping), reason: mapping);
      }
      expect(
        script,
        contains(
          'options: params.options, opId: params.opId, expectedRevision: params.expectedRevision',
        ),
      );
      expect(script, contains("'storage.set': 'storage.entries.set'"));
      expect(script, contains("'storage.reset': 'storage.entries.reset'"));
      expect(
        script,
        contains(
          'const key = own(nativeCapabilities, native) ? native : alias',
        ),
      );
      expect(
        script,
        contains(
          "if (own(capabilities, name) && capabilities[name] === 'unsupported') fail('unsupported')",
        ),
      );
      expect(
        script,
        contains(
          "? 'unknown' : declaredCapabilities[key] === 'partial' ? 'partial'",
        ),
      );
      expect(script, contains('if (signal?.aborted) fail(\'cancelled\')'));
      expect(script, contains('shared.state = copy(shared.committed);'));
      expect(
        script,
        contains(
          'state = localSnapshot(next); committed = localSnapshot(saved); mutation++;',
        ),
      );
      expect(
        script,
        contains("request('state.flush', {revision}, {signal: persistSignal})"),
      );
      expect(script, contains("return ['vars.get', params]"));
      expect(script, contains("'vars.read.' + t.type"));
      expect(
        script,
        contains(
          "injects: [...(Array.isArray(config.injects) ? config.injects : []), ...injected]",
        ),
      );
      expect(
        script,
        contains(
          'for (const [name, alias] of Object.entries(publicCapabilityAliases))',
        ),
      );
      expect(script, contains("const { filter, once, ...prompt } = entry"));
      expect(
        script,
        contains('context.characterData = record(context.characterData)'),
      );
      expect(script, contains('getNyxCapabilities: \'compat.diagnostics\''));
    });

    test('世界书读写缓存入口使用当前作用域并拒绝全局世界书写入', () {
      final script = const JsrCompatBridgeScript().generate();
      expect(
        script,
        contains(
          "const params = {name, ...(method === 'worldbook.entries' ? {options} : {}),",
        ),
      );
      expect(
        script,
        contains('offset, ...(revision === undefined ? {} : {revision})'),
      );
      expect(script, contains("books.status !== 'ready'"));
      expect(script, contains("chat.status !== 'ready'"));
      expect(script, contains("scope !== 'current'"));
      expect(
        script,
        contains('new Set(books.names).size !== books.names.length'),
      );
      expect(
        script,
        contains("getGlobalWorldbookNames: 'worldbook.globalNames'"),
      );
      expect(
        script,
        contains(
          "case 'worldbook.globalNames': return ['resource.worldbook.globalNames', params]",
        ),
      );
      expect(script, contains("request('worldbook.globalNames', {})"));
      expect(
        script,
        contains(
          "'getGlobalWorldbookNames': nativeCapabilities['resource.worldbook.globalNames']",
        ),
      );
      expect(script, contains("request('worldbook.replace'"));
    });

    test('读取冲突校验与可选取消信号留在桥内且不伪造生成生命周期', () {
      final script = const JsrCompatBridgeScript().generate();
      expect(script, contains('hooks.same(next, shared.committed)'));
      expect(script, contains('async function flush({signal} = {})'));
      expect(
        script,
        contains(
          'bridge.request(nativeMethod, clone(nativeParams), {signal: controller?.signal ?? signal})',
        ),
      );
      for (final event in ['GENERATION_STARTED', 'GENERATION_ENDED']) {
        expect(script, isNot(contains('dispatch(iframe_events.$event')));
      }
    });

    test('版本、协议和初始状态嵌入为 JSON，脚本闭合字符安全转义', () {
      const state = {
        'context': {'characterName': '</script>\u2028\u2029'},
      };
      final script = const JsrCompatBridgeScript(version: '5.6.7')
          .generate(initialState: state);
      final config = jsonDecode(
        script.substring(script.lastIndexOf('})(') + 3, script.length - 2),
      ) as Map<String, dynamic>;
      expect(config['abi'], JsrCompatBridgeScript.protocolVersion);
      expect(config['version'], '5.6.7+nyx.compat.1');
      expect(config['state'], state);
      expect(script, isNot(contains('</script>')));
      expect(script, contains(r'\u003c/script>\u2028\u2029'));
      expect(
        () => const JsrCompatBridgeScript(version: 'invalid').generate(),
        throwsArgumentError,
      );
    });

    test('离线 Vue/YAML/Zod 库与 Lodash 回退、内联 module 等待逻辑完整', () {
      final script = const JsrCompatBridgeScript().generate();
      for (final symbol in [
        'const offlineLibraries = bridge.offlineLibraries ?? {};',
        'const offlineLibraryModules = bridge.offlineLibraryModules ?? {};',
        "for (const name of ['_', 'Vue', 'z', 'YAML'])",
        'if (!module) {',
        "name === '_' ? module.default : module",
        'initializeGlobal(name, value);',
        'bridge.offlineLibrariesReady = Promise.resolve();',
        'if (!window._) {',
        'takeRight: n =>',
        'mapValues: fn =>',
        'pickBy: fn =>',
        "if (['__proto__','prototype','constructor'].includes(k)) return obj;",
        '__nyx_mod_done_',
      ]) {
        expect(script, contains(symbol), reason: symbol);
      }
    });
  });
}
