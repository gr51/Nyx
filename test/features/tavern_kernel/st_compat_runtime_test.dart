// 验证兼容后端全量路由与安全边界、助手脚本入口，以及页面挂载、返回和生命周期恢复。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/tavern_kernel/data/services/jsr_compat_bridge_script.dart';
import 'package:nyx/features/tavern_kernel/data/services/st_compat_backend_contract.dart';
import 'package:nyx/features/tavern_kernel/domain/models/st_compat_bundle.dart';
import 'package:nyx/features/tavern_kernel/presentation/pages/st_compat_runtime_page.dart';

const _csrf = '0123456789abcdef0123456789abcdef';
const _postRoutes = [
  '/api/settings/get',
  '/api/settings/save',
  '/api/characters/all',
  '/api/characters/get',
  '/api/chats/get',
  '/api/chats/save',
  '/api/files/upload',
  '/api/avatars/get',
  '/api/avatars/upload',
  '/api/avatars/delete',
  '/api/extensions/install',
  '/api/backends/chat-completions/generate',
];
const _messages = [
  {'role': 'user', 'content': '你好'},
];

void main() {
  group('StCompatBackendContract', () {
    late _Host host;
    late StCompatBackendContract backend;
    setUp(() {
      host = _Host();
      backend = StCompatBackendContract(host.ports, csrfToken: _csrf);
    });

    test('CSRF 令牌由 GET 发放且构造器拒绝不合法令牌', () async {
      final response = await backend.handle(
        method: 'GET',
        target: '/csrf-token',
      );
      _expectJson(response, {'token': _csrf});
      expect(response.headers['Cache-Control'], 'no-store');
      expect(response.headers['X-Content-Type-Options'], 'nosniff');
      expect(
        () => StCompatBackendContract(host.ports, csrfToken: 'short'),
        throwsArgumentError,
      );
      expect(host.calls, isEmpty);
    });

    test('settings 读取封装公开设置，保存透传 JSON 到宿主', () async {
      final response = await backend.handle(
        method: 'POST',
        target: '/api/settings/get',
        csrfToken: _csrf,
      );
      expect(response.status, 200);
      final payload = _json(response) as Map<String, dynamic>;
      expect(jsonDecode(payload['settings'] as String), host.settings);
      expect(payload['enable_extensions'], isTrue);
      expect(payload['enable_extensions_auto_update'], isFalse);
      expect(payload['enable_accounts'], isFalse);
      expect(payload['request_compression'], {'enabled': false});
      expect(payload['openai_settings'], isEmpty);
      const settings = {
        'theme': 'dark',
        'extension_settings': {'enabled': true},
      };
      _expectJson(await _post(backend, '/api/settings/save', settings), {
        'result': 'ok',
      });
      expect(host.settings, settings);
      expect(host.calls, ['settings.read', 'settings.save']);
    });

    test('characters 列表、指定头像读取及不存在时的 404', () async {
      _expectJson(await _post(backend, '/api/characters/all'), [
        host.character,
      ]);
      _expectJson(
        await _post(backend, '/api/characters/get', {'avatar_url': '角色.png'}),
        host.character,
      );
      expect(host.characterName, '角色.png');
      host.character = null;
      _expectError(
        await _post(backend, '/api/characters/get', {
          'avatar_url': 'missing.png',
        }),
        404,
        'not_found',
      );
    });

    test('chats 读写保留行内容与名字，空聊天和缺失聊天返回空对象', () async {
      const input = {
        'avatar_url': '角色.png',
        'file_name': '会话.jsonl',
        'ch_name': '角色',
      };
      _expectJson(await _post(backend, '/api/chats/get', input), host.rows);
      expect(host.chatNames, ('角色.png', '会话.jsonl'));
      const rows = [
        {
          'chat_metadata': {'note': 'header'},
        },
        {'name': '角色', 'mes': '回复', 'is_user': false},
      ];
      _expectJson(
        await _post(backend, '/api/chats/save', {
          ...input,
          'chat': rows,
          'force': true,
        }),
        {'ok': true},
      );
      expect(host.savedRows, rows);
      expect(() => host.savedRows!.add({}), throwsUnsupportedError);
      final reads = host.calls.where((call) => call == 'chats.read').length;
      _expectJson(
        await _post(backend, '/api/chats/get', {...input, 'file_name': ''}),
        {},
      );
      _expectJson(
        await _post(backend, '/api/chats/get', {'avatar_url': '角色.png'}),
        {},
      );
      expect(host.calls.where((call) => call == 'chats.read').length, reads);
      host.rows = null;
      _expectJson(await _post(backend, '/api/chats/get', input), {});
    });

    test('files 解码附件并只返回编码后的本地交付路径', () async {
      final bytes = Uint8List.fromList([0, 1, 127, 255]);
      host.uploadPath = '/user/files/附件 空格.txt';
      _expectJson(
        await _post(backend, '/api/files/upload', {
          'name': '附件 空格.txt',
          'data': base64Encode(bytes),
        }),
        {'path': '/user/files/${Uri.encodeComponent('附件 空格.txt')}'},
      );
      expect(host.fileName, '附件 空格.txt');
      expect(host.fileBytes, bytes);
      host.uploadPath = '/private/secret.txt';
      _expectError(
        await _post(backend, '/api/files/upload', {
          'name': 'file.txt',
          'data': 'YQ==',
        }),
        500,
        'host_failure',
      );
    });

    test('avatars 列表、表单裁剪上传、删除及未找到响应', () async {
      _expectJson(await _post(backend, '/api/avatars/get'), ['user.png']);
      final bytes = Uint8List.fromList([1, 2, 3]);
      const crop = {
        'x': 0,
        'y': 2,
        'width': 32,
        'height': 48,
        'want_resize': true,
      };
      _expectJson(
        await backend.handle(
          method: 'POST',
          target:
              '/api/avatars/upload?crop=${Uri.encodeQueryComponent(jsonEncode(crop))}',
          csrfToken: _csrf,
          avatarForm: StCompatAvatarForm(
            bytes: bytes,
            overwriteName: 'user.png',
          ),
        ),
        {'path': 'user.png'},
      );
      expect(host.avatarBytes, bytes);
      expect(host.avatarBytes, isNot(same(bytes)));
      expect(host.overwriteName, 'user.png');
      expect(host.crop, crop);
      _expectJson(
        await _post(backend, '/api/avatars/delete', {'avatar': 'user.png'}),
        {'result': 'ok'},
      );
      expect(host.deletedAvatar, 'user.png');
      host.deleteResult = false;
      _expectError(
        await _post(backend, '/api/avatars/delete', {'avatar': 'absent.png'}),
        404,
        'not_found',
      );
    });

    test('extensions 发现仅包含启用条目，安装转交来源和分支', () async {
      _expectJson(
        await backend.handle(method: 'GET', target: '/api/extensions/discover'),
        [
          {'name': 'system-tools', 'type': 'system'},
          {'name': 'third-party/helper', 'type': 'local'},
        ],
      );
      _expectJson(
        await _post(backend, '/api/extensions/install', {
          'url': 'https://example.org/team/helper',
          'branch': 'release/v1',
          'global': false,
        }),
        {
          'display_name': 'Helper',
          'version': '1.0.0',
          'author': 'Tester',
          'folderName': 'helper',
          'extensionPath': 'scripts/extensions/third-party/helper',
        },
      );
      expect(host.installArgs, (
        Uri.parse('https://example.org/team/helper'),
        'release/v1',
        false,
      ));
      final denied = StCompatBackendContract(
        host.makePorts(install: false),
        csrfToken: _csrf,
      );
      _expectError(
        await _post(denied, '/api/extensions/install', {
          'url': 'https://example.org/team/helper',
        }),
        403,
        'denied',
      );
    });

    test('generate 仅转交消息和采样白名单，不泄露连接或认证字段', () async {
      _expectJson(
        await _post(backend, '/api/backends/chat-completions/generate', {
          'messages': _messages,
          'temperature': 0.7,
          'max_tokens': 128,
          'stream': false,
          'api_key': 'private',
          'reverse_proxy': 'https://untrusted.invalid',
          'custom_url': 'https://untrusted.invalid',
          'model': 'frontend-model',
        }),
        {
          'choices': [
            {
              'message': {'role': 'assistant', 'content': '回复'},
            },
          ],
        },
      );
      expect(host.generation, {
        'messages': _messages,
        'temperature': 0.7,
        'max_tokens': 128,
      });
      expect(
        () => host.generation!['api_key'] = 'changed',
        throwsUnsupportedError,
      );
    });

    test('generate 流式请求惰性监听并输出 SSE 与 DONE，取消释放上游', () async {
      var cancelled = false;
      final source = StreamController<StCompatJson>(
        onCancel: () => cancelled = true,
      );
      addTearDown(source.close);
      host.stream = source.stream;
      final response = await _post(
        backend,
        '/api/backends/chat-completions/generate',
        {'messages': _messages, 'stream': true},
      );
      expect(response.status, 200);
      expect(
        response.headers['Content-Type'],
        'text/event-stream; charset=utf-8',
      );
      expect(host.calls, isEmpty);
      final first = response.stream!.first;
      source.add({'delta': '你好'});
      expect(utf8.decode(await first), 'data: {"delta":"你好"}\n\n');
      expect(cancelled, isTrue);
      expect(host.calls, ['generate.stream']);

      host.stream = Stream.fromIterable([
        {'delta': 'done'},
      ]);
      final completed = await _post(
        backend,
        '/api/backends/chat-completions/generate',
        {'messages': _messages, 'stream': true},
      );
      expect(
        await completed.stream!.map(utf8.decode).join(),
        'data: {"delta":"done"}\n\ndata: [DONE]\n\n',
      );
      final noStream = StCompatBackendContract(
        host.makePorts(streaming: false),
        csrfToken: _csrf,
      );
      _expectError(
        await _post(noStream, '/api/backends/chat-completions/generate', {
          'messages': _messages,
          'stream': true,
        }),
        503,
        'unavailable',
      );
    });

    test('scripts 扩展资源支持 GET、HEAD、查询缓存键与缺失资源', () async {
      final response = await backend.handle(
        method: 'GET',
        target: '/scripts/extensions/third-party/helper/main.js?v=1',
      );
      expect(response.status, 200);
      expect(response.bytes, host.asset!.bytes);
      expect(response.headers['Content-Type'], 'application/javascript');
      expect(response.headers['Content-Length'], '${host.asset!.bytes.length}');
      expect(host.assetPath, 'third-party/helper/main.js');
      final head = await backend.handle(
        method: 'HEAD',
        target: '/scripts/extensions/system-tools/main.js',
      );
      expect(head.status, 200);
      expect(head.bytes, isNull);
      expect(head.headers, response.headers);
      expect(host.assetPath, 'system-tools/main.js');
      host.asset = null;
      _expectError(
        await backend.handle(
          method: 'GET',
          target: '/scripts/extensions/system-tools/missing.js',
        ),
        404,
        'not_found',
      );
      _expectError(
        await backend.handle(
          method: 'GET',
          target: '/scripts/extensions/third-party/helper',
        ),
        400,
        'invalid_input',
      );
      _expectError(
        await backend.handle(method: 'GET', target: '/scripts/private.js'),
        404,
        'not_found',
      );
    });

    for (final route in _postRoutes) {
      test('$route 校验 POST 方法与 CSRF 且拒绝时不调用宿主', () async {
        final wrongMethod = await backend.handle(
          method: 'GET',
          target: route,
          csrfToken: _csrf,
        );
        _expectError(wrongMethod, 405, 'method_not_allowed');
        expect(wrongMethod.headers['Allow'], 'POST');
        for (final token in [null, 'wrong-token']) {
          _expectError(
            await backend.handle(
              method: 'POST',
              target: route,
              csrfToken: token,
              body: _bytes({}),
            ),
            403,
            'denied',
          );
        }
        expect(host.calls, isEmpty);
      });
    }

    for (final route in [
      '/csrf-token',
      '/api/extensions/discover',
      '/scripts/extensions/third-party/helper/main.js',
    ]) {
      test('$route 只允许读取方法', () async {
        final response = await backend.handle(
          method: 'POST',
          target: route,
          csrfToken: _csrf,
        );
        _expectError(response, 405, 'method_not_allowed');
        expect(
          response.headers['Allow'],
          route.startsWith('/scripts/') ? 'GET, HEAD' : 'GET',
        );
        expect(host.calls, isEmpty);
      });
    }

    for (final path in [
      '/scripts/extensions/../private.js',
      '/scripts/extensions/%2e%2e/private.js',
      '/scripts/extensions/%252e%252e/private.js',
      '/scripts/extensions/helper/%2fprivate.js',
      '/scripts/extensions/helper/%5cprivate.js',
      r'/scripts/extensions/helper/..\private.js',
      '/scripts/extensions//private.js',
      '//scripts/extensions/helper/private.js',
      '/scripts/extensions/helper/%00private.js',
      '/scripts/extensions/helper/%ZZ',
      '/api/settings/get#fragment',
      'https://external.invalid/api/settings/get',
    ]) {
      test('拒绝未规整路径 $path', () async {
        _expectError(
          await backend.handle(method: 'GET', target: path),
          400,
          'invalid_input',
        );
        expect(host.calls, isEmpty);
      });
    }

    test('JSON 文件名中的穿越、非法结构、查询和媒体类型均在宿主前拒绝', () async {
      for (final request in <(String, StCompatJson)>[
        ('/api/characters/get', {'avatar_url': '../secret.png'}),
        ('/api/chats/get', {'avatar_url': 'a.png', 'file_name': '../secret'}),
        (
          '/api/chats/save',
          {
            'avatar_url': 'a.png',
            'file_name': 'chat',
            'chat': ['not-an-object'],
          },
        ),
        ('/api/files/upload', {'name': '../secret', 'data': 'YQ=='}),
        ('/api/files/upload', {'name': 'a.txt', 'data': '%%%='}),
        ('/api/avatars/delete', {'avatar': r'..\secret.png'}),
        ('/api/settings/get', {'unexpected': true}),
        ('/api/settings/save', {'__proto__': {}}),
        ('/api/backends/chat-completions/generate', {'messages': []}),
        (
          '/api/backends/chat-completions/generate',
          {
            'messages': [
              {'role': 'invalid', 'content': 'x'},
            ],
          },
        ),
      ]) {
        _expectError(
          await _post(backend, request.$1, request.$2),
          400,
          'invalid_input',
        );
      }
      _expectError(
        await backend.handle(
          method: 'POST',
          target: '/api/settings/save',
          csrfToken: _csrf,
          contentType: 'text/plain',
          body: _bytes({}),
        ),
        415,
        'unsupported_media_type',
      );
      for (final text in ['[]', '{', '{"x":NaN}']) {
        _expectError(
          await backend.handle(
            method: 'POST',
            target: '/api/settings/save',
            csrfToken: _csrf,
            contentType: 'application/json',
            body: Uint8List.fromList(utf8.encode(text)),
          ),
          400,
          'invalid_input',
        );
      }
      _expectError(
        await _post(backend, '/api/settings/get?token=value'),
        400,
        'invalid_input',
      );
      _expectError(
        await backend.handle(
          method: 'GET',
          target: '/csrf-token',
          body: _bytes({}),
        ),
        400,
        'invalid_input',
      );
      _expectError(
        await backend.handle(method: 'GET', target: '/not-supported'),
        404,
        'not_found',
      );
      expect(host.calls, isEmpty);
    });

    test('安装拒绝非 HTTPS、凭据、路径穿越及非法分支', () async {
      for (final url in [
        'http://example.org/helper',
        'https://user:pass@example.org/helper',
        'https://example.org:8443/helper',
        'https://example.org/../helper',
        'https://example.org/%2e%2e/helper',
        'https://example.org/helper?token=secret',
      ]) {
        _expectError(
          await _post(backend, '/api/extensions/install', {'url': url}),
          400,
          'invalid_input',
        );
      }
      for (final branch in [
        '../main',
        'release/../main',
        '.hidden',
        'main.lock',
      ]) {
        _expectError(
          await _post(backend, '/api/extensions/install', {
            'url': 'https://example.org/helper',
            'branch': branch,
          }),
          400,
          'invalid_input',
        );
      }
      expect(host.calls, isEmpty);
    });

    test('头像表单拒绝穿越名、无效裁剪和混入 JSON 正文', () async {
      final form = StCompatAvatarForm(bytes: Uint8List.fromList([1]));
      _expectError(
        await backend.handle(
          method: 'POST',
          target: '/api/avatars/upload',
          csrfToken: _csrf,
          avatarForm: StCompatAvatarForm(
            bytes: form.bytes,
            overwriteName: '../avatar.png',
          ),
        ),
        400,
        'invalid_input',
      );
      _expectError(
        await backend.handle(
          method: 'POST',
          target: '/api/avatars/upload',
          csrfToken: _csrf,
          avatarForm: form,
          body: _bytes({}),
        ),
        400,
        'invalid_input',
      );
      _expectError(
        await backend.handle(
          method: 'POST',
          target:
              '/api/avatars/upload?crop=${Uri.encodeQueryComponent(jsonEncode({'x': 0, 'y': 0, 'width': 0, 'height': 32}))}',
          csrfToken: _csrf,
          avatarForm: form,
        ),
        400,
        'invalid_input',
      );
      expect(host.calls, isEmpty);
    });

    test('JSON 正文上限允许恰好边界并拒绝超出一个字节', () async {
      final size = StCompatBackendContract.maxJsonBytes;
      // JSON 空白占用传输字节，但不额外占用宿主数据结构。
      Uint8List body(int length) => Uint8List(length)
        ..fillRange(0, length, 32)
        ..[0] = 123
        ..[1] = 125;
      _expectJson(
        await backend.handle(
          method: 'POST',
          target: '/api/settings/save',
          csrfToken: _csrf,
          contentType: 'application/json',
          body: body(size),
        ),
        {'result': 'ok'},
      );
      host.calls.clear();
      _expectError(
        await backend.handle(
          method: 'POST',
          target: '/api/settings/save',
          csrfToken: _csrf,
          contentType: 'application/json',
          body: body(size + 1),
        ),
        413,
        'input_too_large',
      );
      expect(host.calls, isEmpty);
    });

    test('附件 JSON 信封与解码后的附件分别限制大小', () async {
      _expectError(
        await backend.handle(
          method: 'POST',
          target: '/api/files/upload',
          csrfToken: _csrf,
          contentType: 'application/json',
          body: Uint8List(StCompatBackendContract.maxUploadJsonBytes + 1),
        ),
        413,
        'input_too_large',
      );
      _expectError(
        await _post(backend, '/api/files/upload', {
          'name': 'large.bin',
          'data': base64Encode(
            Uint8List(StCompatBackendContract.maxUploadBytes + 1),
          ),
        }),
        413,
        'input_too_large',
      );
      expect(host.calls, isEmpty);
    });

    test('头像上传允许上限字节数并拒绝超出上限', () async {
      _expectJson(
        await backend.handle(
          method: 'POST',
          target: '/api/avatars/upload',
          csrfToken: _csrf,
          avatarForm: StCompatAvatarForm(
            bytes: Uint8List(StCompatBackendContract.maxUploadBytes),
          ),
        ),
        {'path': 'user.png'},
      );
      expect(host.avatarBytes!.length, StCompatBackendContract.maxUploadBytes);
      host.calls.clear();
      _expectError(
        await backend.handle(
          method: 'POST',
          target: '/api/avatars/upload',
          csrfToken: _csrf,
          avatarForm: StCompatAvatarForm(
            bytes: Uint8List(StCompatBackendContract.maxUploadBytes + 1),
          ),
        ),
        413,
        'input_too_large',
      );
      expect(host.calls, isEmpty);
    });

    test('扩展资源和宿主 JSON 响应均受输出大小限制', () async {
      host.asset = StCompatAsset(
        Uint8List(StCompatBackendContract.maxAssetBytes + 1),
        'application/javascript',
      );
      _expectError(
        await backend.handle(
          method: 'GET',
          target: '/scripts/extensions/helper/main.js',
        ),
        413,
        'input_too_large',
      );
      host.settings = {'large': 'x' * StCompatBackendContract.maxJsonBytes};
      _expectError(
        await _post(backend, '/api/settings/get'),
        413,
        'input_too_large',
      );
    });

    test('SSE 单事件超限或宿主失败只输出受控错误与 DONE', () async {
      for (final oversized in [true, false]) {
        host.stream = oversized
            ? Stream.value({'delta': 'x' * (256 * 1024)})
            : Stream.error(StateError('private host path'));
        final response = await _post(
          backend,
          '/api/backends/chat-completions/generate',
          {'messages': _messages, 'stream': true},
        );
        expect(
          await response.stream!.map(utf8.decode).join(),
          'data: {"error":"${oversized ? 'input_too_large' : 'generation_failed'}"}\n\ndata: [DONE]\n\n',
        );
      }
    });

    test('宿主业务拒绝保留状态码，意外异常不泄露内容', () async {
      for (final rejection in StCompatHostRejection.values) {
        host.failure = rejection;
        _expectError(
          await _post(backend, '/api/settings/get'),
          rejection.status,
          rejection.code,
        );
      }
      host.failure = StateError('private/path/password');
      _expectError(
        await _post(backend, '/api/settings/get'),
        500,
        'host_failure',
      );
    });
  });

  group('JsrCompatBridgeScript', () {
    test('所有要求的助手入口都位于公开 API 并发布到 window 与 TavernHelper', () {
      final script = const JsrCompatBridgeScript().generate();
      final api = RegExp(r'const api = \{([\s\S]*?)\n\};')
          .firstMatch(script)!
          .group(1)!;
      for (final name in [
        'getTavernHelperVersion',
        'getChatMessages',
        'getVariables',
        'eventOn',
        'generate',
        'injectPrompts',
        'substitudeMacros',
        'getLorebookEntries',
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
      expect(api, contains("request('worldbook.entries',{ name, options })"));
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
      expect(script, contains('clone(readVariables(target(option, true)))'));
      expect(
        script,
        contains('state.messages[t.message_id].swipes_data[t.swipe_id]'),
      );
      expect(script, contains("t.type + ':' + t[t.type + '_id']"));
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
  });

  group('StCompatRuntimePage', () {
    testWidgets('未安装时展示下载引导，点击才下载且不挂载 WebView', (tester) async {
      final page = _PageHarness(installed: false);
      await tester.pumpWidget(MaterialApp(home: page.build()));
      await tester.pump();
      expect(find.text('尚未安装酒馆兼容包'), findsOneWidget);
      expect(find.text('下载兼容包'), findsOneWidget);
      expect(page.downloads, 0);
      expect(page.mounts, isEmpty);
      expect(page.saved, isEmpty);
      expect(page.startups, [true]);
      await tester.tap(find.text('下载兼容包'));
      await tester.pumpAndSettle();
      expect(page.downloads, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('已安装时挂载当前会话的 WebView，依赖就绪后才启用 JSR 扩展', (tester) async {
      final page = _PageHarness();
      await _pumpPage(tester, page);
      expect(find.byKey(const ValueKey('test-webview')), findsOneWidget);
      expect(find.text('尚未安装酒馆兼容包'), findsNothing);
      expect(page.mount.sessionId, 'session-compat');
      expect(page.mount.bundle, page.bundle);
      expect(page.mount.initialRoute, '/');
      expect(page.mount.foreground, isTrue);
      expect(page.mount.enabledExtensions.map((entry) => entry.id), [
        'system-tools',
      ]);
      expect(page.startups, isEmpty);
      page.jsr = JsrBundleDescriptor(
        version: '4.12.2',
        entryScriptPath: '/jsr/main.js',
        verified: true,
      );
      await tester.pumpWidget(MaterialApp(home: page.build()));
      expect(page.mount.jsr, page.jsr);
      expect(page.mount.enabledExtensions.map((entry) => entry.id), [
        'system-tools',
        'third-party/helper',
      ]);
      await _ready(tester, page);
      expect(page.startups, [true]);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(page.saved.last.lifecycleState, StCompatLifecycleState.running);
    });

    testWidgets('PopScope 先关闭设置，再消费 WebView 历史，最后保存并退出路由', (tester) async {
      final page = _PageHarness();
      var webBacks = 0;
      var consumeBack = true;
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('原生聊天')),
        ),
      );
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => page.build()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _ready(
        tester,
        page,
        goBack: () async {
          webBacks++;
          return consumeBack;
        },
      );
      expect(
        tester.widget<PopScope<Object?>>(find.byType(PopScope<Object?>)).canPop,
        isFalse,
      );
      await tester.tap(find.byTooltip('运行时设置'));
      await tester.pumpAndSettle();
      expect(find.text('兼容包 1.13.4'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('兼容包 1.13.4'), findsNothing);
      expect(webBacks, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(webBacks, 1);
      expect(find.byType(StCompatRuntimePage), findsOneWidget);
      consumeBack = false;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(webBacks, 2);
      expect(find.byType(StCompatRuntimePage), findsNothing);
      expect(find.text('原生聊天'), findsOneWidget);
      expect(page.saved.last.lifecycleState, StCompatLifecycleState.paused);
    });

    testWidgets('后台保存当前路由，前台恢复同一挂载并递增快照', (tester) async {
      final page = _PageHarness();
      await _pumpPage(tester, page);
      await _ready(tester, page);
      final element = tester.element(
        find.byKey(const ValueKey('test-webview')),
      );
      page.mount.onRouteChanged('/chats/current');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 251));
      final before = page.saved.last.revision;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(page.mount.foreground, isFalse);
      expect(
        page.saved.last.lifecycleState,
        StCompatLifecycleState.backgrounded,
      );
      expect(page.saved.last.activeRoute, '/chats/current');
      expect(page.saved.last.enabledExtensionIds, ['system-tools']);
      expect(page.saved.last.revision, greaterThan(before));
      // 生命周期状态在保存快照中表达，不依赖详情抽屉是否展开。
      expect(
        page.saved.last.lifecycleState,
        StCompatLifecycleState.backgrounded,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(page.mount.foreground, isTrue);
      expect(page.saved.last.lifecycleState, StCompatLifecycleState.running);
      expect(page.saved.last.activeRoute, '/chats/current');
      expect(find.text('运行中'), findsOneWidget);
      expect(
        tester.element(find.byKey(const ValueKey('test-webview'))),
        same(element),
      );
      for (var i = 1; i < page.saved.length; i++) {
        expect(page.saved[i].revision, greaterThan(page.saved[i - 1].revision));
      }
    });

    testWidgets('冷启动读取完成后挂载恢复路由，就绪前显示正在恢复', (tester) async {
      final recovery = Completer<StCompatRuntimeRecovery?>();
      final page = _PageHarness()..load = (_) => recovery.future;
      await _pumpPage(tester, page);
      expect(page.mounts, isEmpty);
      recovery.complete((
        snapshot: StCompatRuntimeSnapshot(
          sessionId: 'session-compat',
          lifecycleState: StCompatLifecycleState.backgrounded,
          activeRoute: '/chats/recovered',
          enabledExtensionIds: ['system-tools'],
          capturedAt: DateTime.utc(2026, 11, 27),
          revision: 41,
        ),
        processRecreated: true,
      ));
      await tester.pump();
      await tester.pump();
      expect(page.mount.initialRoute, '/chats/recovered');
      await tester.tap(find.byTooltip('运行时设置'));
      await tester.pump();
      expect(find.text('正在恢复'), findsOneWidget);
      expect(
        page.saved.last.lifecycleState,
        StCompatLifecycleState.processRecreated,
      );
      expect(page.saved.last.revision, greaterThan(41));
      await _ready(tester, page);
      expect(find.text('正在恢复'), findsNothing);
      expect(find.text('运行中'), findsOneWidget);
    });

    testWidgets('读取失败展示恢复错误且不挂载，用户重试后可恢复', (tester) async {
      final page = _PageHarness()
        ..load = (_) async => throw StateError('disk unavailable');
      await _pumpPage(tester, page);
      expect(find.text('无法恢复兼容会话。'), findsOneWidget);
      expect(page.mounts, isEmpty);
      expect(page.startups, [false]);
      page.load = (_) async => null;
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump();
      await _ready(tester, page);
      expect(find.byKey(const ValueKey('test-webview')), findsOneWidget);
      expect(page.startups, [false, true]);
    });
  });
}

Uint8List _bytes(Object? value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));
Object? _json(StCompatBackendResponse response) =>
    jsonDecode(utf8.decode(response.bytes!));
void _expectJson(StCompatBackendResponse response, Object? value) {
  expect(response.status, 200);
  expect(response.headers['Content-Type'], 'application/json; charset=utf-8');
  expect(_json(response), value);
}

void _expectError(StCompatBackendResponse response, int status, String code) {
  expect(response.status, status);
  expect(_json(response), {'error': code});
}

Future<StCompatBackendResponse> _post(
  StCompatBackendContract backend,
  String route, [
  StCompatJson input = const {},
]) => backend.handle(
  method: 'POST',
  target: route,
  csrfToken: _csrf,
  contentType: 'application/json; charset=utf-8',
  body: _bytes(input),
);

class _Host {
  final calls = <String>[];
  Object? failure;
  StCompatJson settings = {'theme': 'light'};
  StCompatJson? character = {'name': '角色', 'avatar': '角色.png'};
  String? characterName;
  List<StCompatJson>? rows = [
    {'mes': '你好', 'is_user': true},
  ];
  (String, String)? chatNames;
  List<StCompatJson>? savedRows;
  String uploadPath = '/user/files/file.txt';
  String? fileName;
  Uint8List? fileBytes;
  Uint8List? avatarBytes;
  String? overwriteName;
  StCompatJson? crop;
  String? deletedAvatar;
  bool deleteResult = true;
  (Uri, String?, bool)? installArgs;
  StCompatJson? generation;
  Stream<StCompatJson> stream = const Stream.empty();
  StCompatAsset? asset = StCompatAsset(
    Uint8List.fromList(utf8.encode('export {};')),
    'application/javascript',
  );
  String? assetPath;
  StCompatHostPorts get ports => makePorts();

  void call(String name) {
    calls.add(name);
    if (failure case final failure?) throw failure;
  }

  StCompatHostPorts makePorts({bool install = true, bool streaming = true}) =>
      StCompatHostPorts(
        readSettings: () async {
          call('settings.read');
          return settings;
        },
        saveSettings: (value) async {
          call('settings.save');
          settings = value;
        },
        listCharacters: () async {
          call('characters.list');
          return [?character];
        },
        readCharacter: (name) async {
          call('characters.read');
          characterName = name;
          return character;
        },
        readChat: (avatar, chat) async {
          call('chats.read');
          chatNames = (avatar, chat);
          return rows;
        },
        saveChat: (avatar, chat, rows) async {
          call('chats.save');
          chatNames = (avatar, chat);
          savedRows = rows;
        },
        uploadFile: (name, bytes) async {
          call('files.upload');
          fileName = name;
          fileBytes = bytes;
          return uploadPath;
        },
        listAvatars: () async {
          call('avatars.list');
          return ['user.png'];
        },
        uploadAvatar: (bytes, name, value) async {
          call('avatars.upload');
          avatarBytes = bytes;
          overwriteName = name;
          crop = value;
          return 'user.png';
        },
        deleteAvatar: (name) async {
          call('avatars.delete');
          deletedAvatar = name;
          return deleteResult;
        },
        discoverExtensions: () async {
          call('extensions.discover');
          return _extensions;
        },
        installExtension: !install
            ? null
            : (uri, branch, global) async {
                call('extensions.install');
                installArgs = (uri, branch, global);
                return StCompatExtensionInstall(
                  extension: _extensions[1],
                  author: 'Tester',
                );
              },
        generate: (input) async {
          call('generate');
          generation = input;
          return {
            'choices': [
              {
                'message': {'role': 'assistant', 'content': '回复'},
              },
            ],
          };
        },
        streamGeneration: !streaming
            ? null
            : (input) {
                call('generate.stream');
                generation = input;
                return stream;
              },
        readExtensionAsset: (path) async {
          call('scripts.read');
          assetPath = path;
          return asset;
        },
      );
}

final _extensions = [
  StExtensionEntry(
    id: 'system-tools',
    displayName: 'System tools',
    version: '1.0.0',
  ),
  StExtensionEntry(
    id: 'third-party/helper',
    displayName: 'Helper',
    version: '1.0.0',
    requiresJsr: true,
  ),
  StExtensionEntry(
    id: 'disabled',
    displayName: 'Disabled',
    version: '1.0.0',
    enabled: false,
  ),
];

class _PageHarness {
  _PageHarness({StCompatBundleManifest? bundle, bool installed = true})
    : bundle = bundle ?? (installed ? _bundle() : null);
  StCompatBundleManifest? bundle;
  JsrBundleDescriptor? jsr;
  final mounts = <StCompatWebViewMount>[];
  final saved = <StCompatRuntimeSnapshot>[];
  final startups = <bool>[];
  int downloads = 0;
  Future<StCompatRuntimeRecovery?> Function(String) load = (_) async => null;
  StCompatWebViewMount get mount => mounts.last;

  Widget build() => StCompatRuntimePage(
    sessionId: 'session-compat',
    bundle: bundle,
    jsr: jsr,
    extensions: _extensions,
    loadSnapshot: (id) => load(id),
    saveSnapshot: (snapshot) async => saved.add(snapshot),
    onDownloadBundle: () async => downloads++,
    onStartup: startups.add,
    buildWebView: (context, mount) {
      mounts.add(mount);
      return const SizedBox.expand(key: ValueKey('test-webview'));
    },
  );
}

StCompatBundleManifest _bundle() => StCompatBundleManifest(
  stVersion: '1.13.4',
  jsrVersion: '4.12.2',
  bundleDigestSha256: 'a' * 64,
  installedAt: DateTime.utc(2026, 11, 27),
  entryHtmlPath: '/index.html',
  verified: true,
);

Future<void> _pumpPage(WidgetTester tester, _PageHarness page) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpWidget(MaterialApp(home: page.build()));
  await tester.pump();
}

Future<void> _ready(
  WidgetTester tester,
  _PageHarness page, {
  Future<bool> Function()? goBack,
}) async {
  page.mount.onReady(goBack ?? () async => false);
  await tester.pump();
  await tester.pumpAndSettle();
}
