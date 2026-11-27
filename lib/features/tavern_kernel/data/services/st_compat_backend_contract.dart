// 校验酒馆前端的请求并将兼容路由转交给当前运行时的 Nyx Core 端口。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/st_compat_bundle.dart';

typedef StCompatJson = Map<String, Object?>;

/// WebView 传输层将原生 FormData 解包为这两个字段，超过上限时应立即停止读取。
final class StCompatAvatarForm {
  const StCompatAvatarForm({required this.bytes, this.overwriteName});

  final Uint8List bytes;
  final String? overwriteName;
}

final class StCompatExtensionInstall {
  const StCompatExtensionInstall({required this.extension, this.author = ''});

  final StExtensionEntry extension;
  final String author;
}

final class StCompatAsset {
  const StCompatAsset(this.bytes, this.mimeType);

  final Uint8List bytes;
  final String mimeType;
}

/// 端口绑定本次运行时的授权和会话。宿主校验资源归属、处置过期调用，
/// 从自有连接生成回复，并自行决定是否授权扩展来源和安装范围。
final class StCompatHostPorts {
  const StCompatHostPorts({
    required this.readSettings,
    required this.saveSettings,
    required this.listCharacters,
    required this.readCharacter,
    required this.readChat,
    required this.saveChat,
    required this.uploadFile,
    required this.listAvatars,
    required this.uploadAvatar,
    required this.deleteAvatar,
    required this.discoverExtensions,
    required this.generate,
    this.installExtension,
    this.streamGeneration,
    this.readExtensionAsset,
  });

  /// 仅返回可对兼容前端公开的设置，不包含凭据及 Nyx 连接配置。
  final Future<StCompatJson> Function() readSettings;
  final Future<void> Function(StCompatJson settings) saveSettings;
  final Future<List<StCompatJson>> Function() listCharacters;
  final Future<StCompatJson?> Function(String avatar) readCharacter;
  final Future<List<StCompatJson>?> Function(String avatar, String chat)
  readChat;
  final Future<void> Function(
    String avatar,
    String chat,
    List<StCompatJson> rows,
  )
  saveChat;

  /// 返回附件的本地交付路径（以 /user/files/ 开头，不是磁盘路径）。
  final Future<String> Function(String name, Uint8List bytes) uploadFile;
  final Future<List<String>> Function() listAvatars;
  final Future<String> Function(
    Uint8List bytes,
    String? overwriteName,
    StCompatJson? crop,
  )
  uploadAvatar;
  final Future<bool> Function(String name) deleteAvatar;
  final Future<List<StExtensionEntry>> Function() discoverExtensions;
  final Future<StCompatExtensionInstall> Function(
    Uri repository,
    String? branch,
    bool global,
  )?
  installExtension;
  final Future<StCompatJson> Function(StCompatJson input) generate;

  /// 监听时发起生成；取消监听后停止传输并释放 Core 的生成租约。
  final Stream<StCompatJson> Function(StCompatJson input)? streamGeneration;

  /// 只读取已授权扩展的公开资源；传入相对于 scripts/extensions 的路径。
  final Future<StCompatAsset?> Function(String relativePath)?
  readExtensionAsset;
}

/// 带明确状态的宿主业务拒绝，避免将异常内容或路径暴露给脚本。
enum StCompatHostRejection implements Exception {
  denied(403, 'denied'),
  missing(404, 'not_found'),
  integrity(400, 'integrity'),
  busy(409, 'busy'),
  unavailable(503, 'unavailable');

  const StCompatHostRejection(this.status, this.code);
  final int status;
  final String code;
}

final class StCompatBackendResponse {
  const StCompatBackendResponse._({
    required this.status,
    required this.headers,
    this.bytes,
    this.stream,
  });

  final int status;
  final Map<String, String> headers;
  final Uint8List? bytes;
  final Stream<Uint8List>? stream;
}

/// 接收已通过 WebView 会话与源校验的请求。target 必须是尚未经 URI 库规整的
/// 原始 origin-form 路径（可带查询串）；传输层负责将 AbortSignal 传到 SSE 监听。
final class StCompatBackendContract {
  /// csrfToken 由宿主为每次挂载独立生成；原版酒馆启动时会读取这个令牌。
  StCompatBackendContract(this.ports, {required String csrfToken})
    : _csrfToken = csrfToken {
    if (!_csrfPattern.hasMatch(csrfToken)) {
      throw ArgumentError('Invalid compatibility CSRF token');
    }
  }

  final StCompatHostPorts ports;
  final String _csrfToken;

  static const maxJsonBytes = 4 * 1024 * 1024;
  static const maxUploadBytes = 8 * 1024 * 1024;
  static const maxUploadJsonBytes = ((maxUploadBytes + 2) ~/ 3) * 4 + 1024;
  static const maxAssetBytes = 32 * 1024 * 1024;
  static const _maxEventBytes = 256 * 1024;
  static const _maxStreamBytes = 16 * 1024 * 1024;
  static const _extensionPrefix = '/scripts/extensions/';
  static const _readOnlyPosts = {
    '/api/settings/get',
    '/api/characters/all',
    '/api/avatars/get',
  };
  static const _postRoutes = {
    ..._readOnlyPosts,
    '/api/settings/save',
    '/api/characters/get',
    '/api/chats/get',
    '/api/chats/save',
    '/api/files/upload',
    '/api/avatars/upload',
    '/api/avatars/delete',
    '/api/extensions/install',
    '/api/backends/chat-completions/generate',
  };

  Future<StCompatBackendResponse> handle({
    required String method,
    required String target,
    String? contentType,
    String? csrfToken,
    Uint8List? body,
    StCompatAvatarForm? avatarForm,
  }) async {
    try {
      final queryStart = target.indexOf('?');
      if (target.length > 6144 || target.contains('#')) _invalid();
      final path = normalizePath(
        queryStart < 0 ? target : target.substring(0, queryStart),
      );
      final query = queryStart < 0 ? null : target.substring(queryStart + 1);
      final isAsset = path.startsWith(_extensionPrefix);
      final isDiscovery = path == '/api/extensions/discover';
      final isCsrf = path == '/csrf-token';
      final isPost = _postRoutes.contains(path);
      if (!isPost && !isDiscovery && !isAsset && !isCsrf) {
        return _error(404, 'not_found');
      }
      final expectedMethod = isPost ? 'POST' : 'GET';
      if (method != expectedMethod && !(isAsset && method == 'HEAD')) {
        return _json(
          const {'error': 'method_not_allowed'},
          status: 405,
          extraHeaders: {'Allow': isAsset ? 'GET, HEAD' : expectedMethod},
        );
      }
      if (query != null && !isAsset && path != '/api/avatars/upload') {
        _invalid();
      }
      if (isPost && csrfToken != _csrfToken) return _error(403, 'denied');
      if (path == '/api/avatars/upload') {
        if (body?.isNotEmpty == true) _invalid();
        return await _uploadAvatar(avatarForm, query);
      }
      if (avatarForm != null) _invalid();
      if (!isPost) {
        if (body?.isNotEmpty == true) _invalid();
        if (isCsrf) return _json({'token': _csrfToken});
        if (isAsset) return await _asset(path, method == 'HEAD');
        return _json([
          for (final entry in await ports.discoverExtensions())
            if (entry.enabled)
              {
                'name': _extensionId(entry.id),
                'type': entry.id.startsWith('third-party/')
                    ? 'local'
                    : 'system',
              },
        ]);
      }
      final input = _readOnlyPosts.contains(path) && body?.isNotEmpty != true
          ? const <String, Object?>{}
          : _parseObject(
              body,
              contentType,
              path == '/api/files/upload' ? maxUploadJsonBytes : maxJsonBytes,
            );
      return await _post(path, input);
    } on _ContractError catch (error) {
      return _error(error.status, error.code);
    } on StCompatHostRejection catch (error) {
      return _error(error.status, error.code);
    } catch (_) {
      return _error(500, 'host_failure');
    }
  }

  Future<StCompatBackendResponse> _post(String path, StCompatJson input) async {
    switch (path) {
      case '/api/settings/get':
        _keys(input, const {});
        final settings = _encodeJson(await ports.readSettings(), maxJsonBytes);
        return _json({
          for (final key in _settingsLists) key: const <Object?>[],
          'settings': utf8.decode(settings),
          'enable_extensions': true,
          'enable_extensions_auto_update': false,
          'enable_accounts': false,
          'request_compression': const {'enabled': false},
        });
      case '/api/settings/save':
        await ports.saveSettings(input);
        return _json(const {'result': 'ok'});
      case '/api/characters/all':
        _keys(input, const {});
        return _json(await ports.listCharacters());
      case '/api/characters/get':
        _keys(input, const {'avatar_url'});
        final result = await ports.readCharacter(_name(input['avatar_url']));
        return result == null ? _error(404, 'not_found') : _json(result);
      case '/api/chats/get':
        _keys(input, const {'avatar_url', 'file_name', 'ch_name'});
        _validateChatLabel(input);
        final avatar = _name(input['avatar_url']);
        final chat = input['file_name'];
        if (chat == null || chat == '') return _json(const <String, Object?>{});
        final rows = await ports.readChat(avatar, _name(chat));
        return _json(rows ?? const <String, Object?>{});
      case '/api/chats/save':
        _keys(input, const {
          'avatar_url',
          'file_name',
          'ch_name',
          'chat',
          'force',
        });
        _validateChatLabel(input);
        _optionalBool(input, 'force');
        // force 是 ST 的完整性覆盖请求；Nyx 不让脚本跳过宿主的版本检查。
        final chatRows = input['chat'];
        if (chatRows is! List<Object?>) _invalid();
        final rows = <StCompatJson>[
          for (final row in chatRows)
            if (row is StCompatJson) row else _invalid(),
        ];
        await ports.saveChat(
          _name(input['avatar_url']),
          _name(input['file_name']),
          List.unmodifiable(rows),
        );
        return _json(const {'ok': true});
      case '/api/files/upload':
        _keys(input, const {'name', 'data'});
        final name = _name(input['name']);
        final data = input['data'];
        final uploadPath = await ports.uploadFile(name, _attachmentBytes(data));
        final normalized = normalizePath(uploadPath);
        if (!normalized.startsWith('/user/files/')) {
          throw StateError('Invalid attachment URL');
        }
        final segments = normalized.split('/');
        return _json({
          'path': '/user/files/${Uri.encodeComponent(segments.sublist(3).join('/'))}',
        });
      case '/api/avatars/get':
        _keys(input, const {});
        return _json([
          for (final avatar in await ports.listAvatars()) _name(avatar),
        ]);
      case '/api/avatars/delete':
        _keys(input, const {'avatar'});
        final removed = await ports.deleteAvatar(_name(input['avatar']));
        return removed
            ? _json(const {'result': 'ok'})
            : _error(404, 'not_found');
      case '/api/extensions/install':
        return _install(input);
      case '/api/backends/chat-completions/generate':
        return _generate(input);
      default:
        return _error(404, 'not_found');
    }
  }

  Future<StCompatBackendResponse> _uploadAvatar(
    StCompatAvatarForm? form,
    String? query,
  ) async {
    if (form == null || form.bytes.isEmpty) _invalid();
    if (form.bytes.length > maxUploadBytes) _limit();
    StCompatJson? crop;
    if (query != null) {
      if (!query.startsWith('crop=') ||
          query.contains('&') ||
          query.length > 2048) {
        _invalid();
      }
      final raw = _decodeComponent(query.substring(5), query: true);
      crop = _parseObject(
        Uint8List.fromList(utf8.encode(raw)),
        'application/json',
        1024,
      );
      _keys(crop, const {
        'x',
        'y',
        'width',
        'height',
        'rotate',
        'scaleX',
        'scaleY',
        'want_resize',
      });
      for (final key in const ['x', 'y', 'width', 'height']) {
        final value = crop[key];
        if (value is! num ||
            value.abs() > 65536 ||
            ((key == 'width' || key == 'height') && value <= 0)) {
          _invalid();
        }
      }
      for (final key in const ['rotate', 'scaleX', 'scaleY']) {
        final value = crop[key];
        if (crop.containsKey(key) && (value is! num || value.abs() > 360)) {
          _invalid();
        }
      }
      _optionalBool(crop, 'want_resize');
    }
    final overwrite = form.overwriteName;
    // Core 对图片解码、像素尺寸、裁剪和写入目标做最终校验。
    final name = await ports.uploadAvatar(
      Uint8List.fromList(form.bytes),
      overwrite == null || overwrite.isEmpty ? null : _name(overwrite),
      crop,
    );
    return _json({'path': _name(name)});
  }

  Future<StCompatBackendResponse> _install(StCompatJson input) async {
    _keys(input, const {'url', 'global', 'branch'});
    final url = input['url'];
    if (url is! String || url.length > 2048 || _urlWhitespace.hasMatch(url)) {
      _invalid();
    }
    final repository = Uri.tryParse(url);
    if (repository == null ||
        repository.scheme != 'https' ||
        !repository.hasAuthority ||
        repository.host.isEmpty ||
        repository.authority.contains('@') ||
        repository.port != 443 ||
        repository.hasQuery ||
        repository.hasFragment) {
      _invalid();
    }
    final pathStart = url.indexOf('/', 'https://'.length);
    if (pathStart < 0) _invalid();
    normalizePath(url.substring(pathStart));
    final branch = input['branch'];
    if (branch != null &&
        (branch is! String ||
            branch.length > 128 ||
            !_branch.hasMatch(branch) ||
            branch.contains('..') ||
            branch
                .split('/')
                .any(
                  (part) =>
                      part.isEmpty ||
                      part.startsWith('.') ||
                      part.endsWith('.lock'),
                ))) {
      _invalid();
    }
    final global = _optionalBool(input, 'global');
    final install = ports.installExtension;
    if (install == null) throw StCompatHostRejection.denied;
    final result = await install(repository, branch as String?, global);
    final id = _extensionId(result.extension.id);
    if (!id.startsWith('third-party/')) {
      throw StateError('Invalid extension ID');
    }
    return _json({
      'display_name': result.extension.displayName,
      'version': result.extension.version,
      'author': result.author,
      'folderName': id.split('/').last,
      'extensionPath': 'scripts/extensions/$id',
    });
  }

  Future<StCompatBackendResponse> _generate(StCompatJson input) async {
    final messages = input['messages'];
    if (messages is! List<Object?> ||
        messages.isEmpty ||
        messages.length > 2048 ||
        messages.any(
          (row) =>
              row is! StCompatJson ||
              !_roles.contains(row['role']) ||
              !(row['content'] is String ||
                  row['content'] is List<Object?> ||
                  (row['content'] == null &&
                      row['role'] == 'assistant' &&
                      row['tool_calls'] is List<Object?>)),
        )) {
      _invalid();
    }
    // 不转发 ST 自带的连接、代理、自定义认证或提供商字段。
    final generation = Map<String, Object?>.unmodifiable({
      'messages': messages,
      for (final key in _generationOptions)
        if (input.containsKey(key)) key: input[key],
    });
    if (!_optionalBool(input, 'stream')) {
      return _json(await ports.generate(generation));
    }
    final generateStream = ports.streamGeneration;
    if (generateStream == null) throw StCompatHostRejection.unavailable;
    return StCompatBackendResponse._(
      status: 200,
      headers: _headers('text/event-stream; charset=utf-8'),
      stream: _events(() => generateStream(generation)),
    );
  }

  static Stream<Uint8List> _events(
    Stream<StCompatJson> Function() source,
  ) async* {
    var bytesSent = 0;
    // 保留末尾 SSE 事件所需空间；超限时取消 Core 的上游监听。
    try {
      await for (final event in source()) {
        final payload = _encodeJson(event, _maxEventBytes);
        final frame = BytesBuilder(copy: false)
          ..add(ascii.encode('data: '))
          ..add(payload)
          ..add(ascii.encode('\n\n'));
        bytesSent += frame.length;
        if (bytesSent > _maxStreamBytes - 128) _limit();
        yield frame.takeBytes();
      }
    } on _ContractError catch (error) {
      yield Uint8List.fromList(
        ascii.encode('data: {"error":"${error.code}"}\n\n'),
      );
    } catch (_) {
      yield Uint8List.fromList(
        ascii.encode('data: {"error":"generation_failed"}\n\n'),
      );
    }
    yield Uint8List.fromList(ascii.encode('data: [DONE]\n\n'));
  }

  Future<StCompatBackendResponse> _asset(String path, bool head) async {
    final relative = path.substring(_extensionPrefix.length);
    final parts = relative.split('/');
    final idParts = parts.first == 'third-party' ? 2 : 1;
    if (parts.length <= idParts) _invalid();
    _extensionId(parts.take(idParts).join('/'));
    final readAsset = ports.readExtensionAsset;
    if (readAsset == null) return _error(404, 'not_found');
    final asset = await readAsset(relative);
    if (asset == null) return _error(404, 'not_found');
    if (asset.bytes.length > maxAssetBytes) _limit();
    if (!_mime.hasMatch(asset.mimeType)) throw StateError('Invalid asset MIME');
    return StCompatBackendResponse._(
      status: 200,
      headers: _headers(asset.mimeType, {
        'Content-Length': '${asset.bytes.length}',
      }),
      bytes: head ? null : Uint8List.fromList(asset.bytes).asUnmodifiableView(),
    );
  }

  /// 每段只解码一次，不合并斜杠、不移除点段；文件名保留 Unicode。
  static String normalizePath(String rawPath) {
    if (!rawPath.startsWith('/') || rawPath.length > 4096) _invalid();
    if (rawPath == '/') return rawPath;
    final parts = rawPath.substring(1).split('/');
    if (parts.length > 32 || rawPath.contains('?') || rawPath.contains('#')) {
      _invalid();
    }
    return '/${parts.map((part) => _name(_decodeComponent(part))).join('/')}';
  }

  static String _decodeComponent(String value, {bool query = false}) {
    if (!value.contains('%')) return value;
    try {
      return query
          ? Uri.decodeQueryComponent(value)
          : Uri.decodeComponent(value);
    } on FormatException {
      _invalid();
    } on ArgumentError {
      _invalid();
    }
  }

  static String _name(Object? value) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 255 ||
        utf8.encode(value).length > 255 ||
        value != value.trim() ||
        value.startsWith('.') ||
        value.endsWith('.') ||
        _unsafeName.hasMatch(value)) {
      _invalid();
    }
    return value;
  }

  static String _extensionId(String id) {
    final parts = id.split('/');
    if (parts.length > 2 ||
        id == 'third-party' ||
        (parts.length == 2 && parts.first != 'third-party') ||
        parts.any(
          (part) => part.endsWith('.') || !_extensionSegment.hasMatch(part),
        )) {
      _invalid();
    }
    return id;
  }

  static bool _optionalBool(StCompatJson input, String key) {
    if (!input.containsKey(key)) return false;
    final value = input[key];
    if (value is! bool) _invalid();
    return value;
  }

  static void _keys(StCompatJson input, Set<String> allowed) {
    if (input.keys.any((key) => !allowed.contains(key))) _invalid();
  }

  static void _validateChatLabel(StCompatJson input) {
    if (!input.containsKey('ch_name')) return;
    final label = input['ch_name'];
    if (label is! String || label.length > 1024 || _controls.hasMatch(label)) {
      _invalid();
    }
  }

  static Uint8List _attachmentBytes(Object? data) {
    if (data is! String || data.isEmpty || data.length % 4 != 0) _invalid();
    final padding = data.endsWith('==') ? 2 : (data.endsWith('=') ? 1 : 0);
    if (data.length ~/ 4 * 3 - padding > maxUploadBytes) _limit();
    for (var index = 0; index < data.length - padding; index++) {
      final unit = data.codeUnitAt(index);
      if (!(unit >= 65 && unit <= 90 ||
          unit >= 97 && unit <= 122 ||
          unit >= 48 && unit <= 57 ||
          unit == 43 ||
          unit == 47)) {
        _invalid();
      }
    }
    try {
      return base64Decode(data);
    } on FormatException {
      _invalid();
    }
  }

  static StCompatJson _parseObject(Uint8List? bytes, String? type, int limit) {
    if (bytes == null || bytes.isEmpty) _invalid();
    if (bytes.length > limit) _limit();
    if (type == null || !_jsonMime.hasMatch(type.trim())) {
      throw const _ContractError(415, 'unsupported_media_type');
    }
    try {
      final text = utf8.decode(bytes);
      var depth = 0;
      var quoted = false;
      var escaped = false;
      for (final unit in text.codeUnits) {
        if (quoted) {
          if (escaped) {
            escaped = false;
          } else if (unit == 92) {
            escaped = true;
          } else if (unit == 34) {
            quoted = false;
          }
        } else if (unit == 34) {
          quoted = true;
        } else if (unit == 91 || unit == 123) {
          if (++depth > 32) _limit();
        } else if (unit == 93 || unit == 125) {
          if (--depth < 0) _invalid();
        }
      }
      final value = jsonDecode(text);
      if (value is! StCompatJson) _invalid();
      return _boundedJson(value, limit) as StCompatJson;
    } on FormatException {
      _invalid();
    }
  }

  static Object? _boundedJson(Object? value, int limit) {
    var nodes = 0;
    var remaining = limit;
    void use(int count) {
      remaining -= count;
      if (remaining < 0) _limit();
    }

    Object? visit(Object? item, int depth) {
      if (++nodes > 65536 || depth > 32) _limit();
      if (item is String) {
        if (item.length > remaining) _limit();
        use(utf8.encode(jsonEncode(item)).length);
      } else if (item is num) {
        if (!item.isFinite || item.abs() > 9007199254740991) _invalid();
        use(jsonEncode(item).length);
      } else if (item == null || item is bool) {
        use(item == false ? 5 : 4);
      } else if (item is List<Object?>) {
        use(item.isEmpty ? 2 : item.length + 1);
        return List<Object?>.unmodifiable(
          item.map((entry) => visit(entry, depth + 1)),
        );
      } else if (item is StCompatJson) {
        use(item.isEmpty ? 2 : item.length * 2 + 1);
        return Map<String, Object?>.unmodifiable({
          for (final entry in item.entries)
            _jsonKey(entry.key, use): visit(entry.value, depth + 1),
        });
      } else {
        _invalid();
      }
      return item;
    }

    return visit(value, 1);
  }

  static String _jsonKey(String value, void Function(int) use) {
    if (value.length > 1024 ||
        _controls.hasMatch(value) ||
        const {'__proto__', 'prototype', 'constructor'}.contains(value)) {
      _invalid();
    }
    use(utf8.encode(jsonEncode(value)).length);
    return value;
  }

  static Uint8List _encodeJson(Object? value, int limit) =>
      Uint8List.fromList(utf8.encode(jsonEncode(_boundedJson(value, limit))));

  static StCompatBackendResponse _json(
    Object? value, {
    int status = 200,
    Map<String, String> extraHeaders = const {},
  }) => StCompatBackendResponse._(
    status: status,
    headers: _headers('application/json; charset=utf-8', extraHeaders),
    bytes: _encodeJson(value, maxJsonBytes).asUnmodifiableView(),
  );

  static Map<String, String> _headers(
    String type, [
    Map<String, String> extra = const {},
  ]) => Map.unmodifiable({
    'Content-Type': type,
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    ...extra,
  });

  static StCompatBackendResponse _error(int status, String code) =>
      _json({'error': code}, status: status);

  static Never _invalid() => throw const _ContractError(400, 'invalid_input');
  static Never _limit() => throw const _ContractError(413, 'input_too_large');

  static final _unsafeName = RegExp(r'[/\\:%?#<>"|*\x00-\x1f\x7f-\x9f]');
  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
  static final _urlWhitespace = RegExp(r'[\s\\\x00-\x1f\x7f-\x9f]');
  static final _branch = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9._/-]*$');
  static final _extensionSegment = RegExp(
    r'^[A-Za-z0-9_-][A-Za-z0-9_.-]{0,127}$',
  );
  static final _csrfPattern = RegExp(r'^[A-Za-z0-9_-]{32,128}$');
  static final _jsonMime = RegExp(
    r'^application/json(?:\s*;\s*charset\s*=\s*(?:"utf-8"|utf-8))?$',
    caseSensitive: false,
  );
  static final _mime = RegExp(r'^[a-z0-9.+-]+/[a-z0-9.+-]+$');
  static const _roles = {
    'system',
    'developer',
    'user',
    'assistant',
    'tool',
    'function',
  };
  static const _generationOptions = {
    'temperature',
    'top_p',
    'max_tokens',
    'max_completion_tokens',
    'stop',
    'presence_penalty',
    'frequency_penalty',
    'seed',
    'n',
    'logit_bias',
    'logprobs',
    'top_logprobs',
    'tools',
    'tool_choice',
    'response_format',
  };
  static const _settingsLists = {
    'koboldai_settings',
    'koboldai_setting_names',
    'world_names',
    'novelai_settings',
    'novelai_setting_names',
    'openai_settings',
    'openai_setting_names',
    'textgenerationwebui_presets',
    'textgenerationwebui_preset_names',
    'themes',
    'movingUIPresets',
    'quickReplyPresets',
    'instruct',
    'context',
    'sysprompt',
    'reasoning',
  };
}

final class _ContractError implements Exception {
  const _ContractError(this.status, this.code);
  final int status;
  final String code;
}
