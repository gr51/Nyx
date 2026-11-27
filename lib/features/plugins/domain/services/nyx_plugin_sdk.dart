// 定义 Nyx 原生插件的会话宿主端口、权限租约与槽位运行时注册表。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';

import '../models/plugin_abi_v2.dart';
import '../models/plugin_package.dart';
import '../repositories/plugin_session_state_repository.dart';
import 'nyx_event_bus.dart';

/// 已通过宿主校验的包标识和实际授予的权限，清单声明本身不授予能力。
final class NyxPluginRelease {
  NyxPluginRelease({
    required this.manifest,
    required this.digest,
    Iterable<String> grantedPermissions = const [],
    Iterable<Uri> networkOrigins = const [],
  }) : grantedPermissions = Set.unmodifiable(grantedPermissions),
       networkOrigins = Set.unmodifiable(networkOrigins.map(_grantOrigin)) {
    manifest.validate();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const PluginPackageException('digest', '插件包摘要无效');
    }
    if (!manifest.contributions.permissions.containsAll(
      this.grantedPermissions,
    )) {
      throw const PluginPackageException('permission', '插件权限未在清单中声明');
    }
  }

  final PluginManifestV2 manifest;
  final String digest;
  final Set<String> grantedPermissions;
  final Set<Uri> networkOrigins;
}

/// 可信适配器在提交会话变更、启动生成或发出请求前应再次检查此租约。
final class NyxPluginAccess {
  NyxPluginAccess._(this.scope);

  final PluginStateScope scope;
  final _revoked = Completer<void>();
  final _started = Completer<bool>();

  String get sessionId => scope.sessionId;
  String get pluginId => scope.pluginId;
  String get digest => scope.digest;
  bool get isCurrent => !_revoked.isCompleted;
  Future<void> get revoked => _revoked.future;
  bool _active = false;

  void _check() {
    if (!isCurrent) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  Future<T> _call<T>(Future<T> Function() operation) async {
    _check();
    final result = await operation();
    _check();
    return result;
  }

  void _revoke() {
    _active = false;
    if (!_started.isCompleted) _started.complete(false);
    if (isCurrent) _revoked.complete();
  }

  void _activate() {
    _active = true;
    if (!_started.isCompleted) _started.complete(true);
  }
}

/// 应用侧提供的会话适配器。只接收当前会话租约，由各功能所有者处理读写。
abstract interface class NyxPluginHostPorts {
  Future<Object?> readVariable(NyxPluginAccess access, String key);
  Future<void> writeVariable(NyxPluginAccess access, String key, Object? value);

  Future<List<NyxPluginMessage>> readMessages(
    NyxPluginAccess access, {
    required int limit,
  });
  Future<void> setDraft(NyxPluginAccess access, String text);

  Future<String?> readPrompt(NyxPluginAccess access, String key);

  /// 以会话与插件为命名空间；null 删除片段，租约撤销时移除其运行态片段。
  Future<void> setPrompt(NyxPluginAccess access, String key, String? text);

  Future<List<Map<String, Object?>>> readTable(
    NyxPluginAccess access,
    String table,
  );
  Future<void> replaceTable(
    NyxPluginAccess access,
    String table,
    List<Map<String, Object?>> rows,
  );

  /// 走宿主的生成入口和确认策略，并将会话切换纳入取消检查。
  Future<String?> generate(NyxPluginAccess access, String prompt);

  /// 只返回 access.digest 对应已校验包的资产，升级后仍能读取保留的上一版。
  Future<List<int>> readAsset(NyxPluginAccess access, String relativePath);

  /// 只发送到指定 HTTPS 地址，不跟随重定向，不附带应用凭据。
  Future<NyxPluginNetworkResponse> sendNetwork(
    NyxPluginAccess access,
    NyxPluginNetworkRequest request,
  );
}

/// 原生表格能力的可选扩展；宿主负责呈现审阅，并在批准后按原修订号提交。
abstract interface class NyxPluginTableReviewPorts {
  Future<TableDocument?> tableSnapshot(NyxPluginAccess access, String table);
  Future<void> openTables(NyxPluginAccess access);
  Future<TableDocument?> reviewTableDraft(
    NyxPluginAccess access,
    TableExtractionDraft draft,
  );
}

final class NyxPluginMessage {
  const NyxPluginMessage({
    required this.id,
    required this.role,
    required this.text,
    this.swipeIndex = 0,
  });

  final String id;
  final String role;
  final String text;
  final int swipeIndex;
}

enum NyxPluginHttpMethod { get, post }

final class NyxPluginNetworkRequest {
  const NyxPluginNetworkRequest({
    required this.uri,
    this.method = NyxPluginHttpMethod.get,
    this.body,
  });

  final Uri uri;
  final NyxPluginHttpMethod method;
  final String? body;
}

final class NyxPluginNetworkResponse {
  const NyxPluginNetworkResponse({
    required this.statusCode,
    required this.body,
  });

  final int statusCode;
  final String body;
}

Uri _httpsOrigin(Uri uri) {
  if (uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw const PluginPackageException('network', '插件请求需要合法的 HTTPS 地址');
  }
  return Uri(scheme: 'https', host: uri.host, port: uri.port);
}

Uri _grantOrigin(Uri uri) {
  if ((uri.path.isNotEmpty && uri.path != '/') || uri.hasQuery) {
    throw const PluginPackageException('network', '网络授权必须使用 HTTPS 源');
  }
  return _httpsOrigin(uri);
}

/// 初始化期间可读取、订阅及注册槽位；写入和请求应由启动后的事件或用户动作触发。
typedef NyxPluginEntrypoint = FutureOr<void> Function(
  NyxPluginRelease release,
  NyxPluginHostContext context,
);

/// 提供 nyx.* API。宿主暂停、替换插件或关闭会话后，旧上下文不能继续使用。
final class NyxPluginHostContext {
  NyxPluginHostContext._({
    required this.release,
    required NyxPluginAccess access,
    required NyxPluginRuntimeRegistry runtime,
    required _RuntimePlugin entry,
  }) : _access = access {
    final ports = runtime._ports;
    final _GuardedHost call = _call;
    events = NyxPluginEvents._(this, runtime._eventBus);
    variables = NyxPluginVariables._(
      (key) => call('variables.read', () async {
        VariableValues.checkKey(key);
        return _copyValue(await ports.readVariable(access, key));
      }),
      (key, value) => _write('variables.write', () {
        VariableValues.checkKey(key);
        return ports.writeVariable(access, key, _copyValue(value));
      }),
    );
    chat = NyxPluginChat._(
      (limit) => call(
        'chat.read',
        () async =>
            List.unmodifiable(await ports.readMessages(access, limit: limit)),
      ),
      (text) => _write('chat.write', () => ports.setDraft(access, text)),
    );
    prompt = NyxPluginPrompt._(
      (key) => call('prompt.read', () => ports.readPrompt(access, key)),
      (key, text) =>
          _write('prompt.write', () => ports.setPrompt(access, key, text)),
    );
    tables = NyxPluginTables._(
      (table) => call(
        'tables.read',
        () async => _copyRows(await ports.readTable(access, table)),
      ),
      (table, rows) => _write(
        'tables.write',
        () => ports.replaceTable(access, table, _copyRows(rows)),
      ),
      (table) => call('tables.read', () {
        final reviewPorts = ports;
        if (reviewPorts is! NyxPluginTableReviewPorts) {
          throw UnsupportedError('宿主尚未提供表格审阅能力');
        }
        return (reviewPorts as NyxPluginTableReviewPorts).tableSnapshot(access, table);
      }),
      () => call('tables.read', () {
        final reviewPorts = ports;
        if (reviewPorts is! NyxPluginTableReviewPorts) {
          throw UnsupportedError('宿主尚未提供表格管理入口');
        }
        return (reviewPorts as NyxPluginTableReviewPorts).openTables(access);
      }),
      (draft) => _write('tables.write', () {
        final reviewPorts = ports;
        if (reviewPorts is! NyxPluginTableReviewPorts || draft.sessionId != sessionId) {
          throw StateError('表格审阅宿主或会话无效');
        }
        return (reviewPorts as NyxPluginTableReviewPorts).reviewTableDraft(access, draft);
      }),
    );
    storage = NyxPluginStorage._(this, runtime._stateRepository);
    generation = NyxPluginGeneration._(
      (text) => _write('chat.generate', () => ports.generate(access, text)),
    );
    files = NyxPluginFiles._(
      (path) => call(
        'files.read',
        () async => List.unmodifiable(await ports.readAsset(access, path)),
      ),
    );
    network = NyxPluginNetwork._(
      (request) => _write('network.request', () {
        if (!release.networkOrigins.contains(_httpsOrigin(request.uri))) {
          throw const PluginPackageException('network', '此地址未获宿主授权');
        }
        return ports.sendNetwork(access, request);
      }),
    );
    settings = NyxPluginSettings._(this, runtime._stateRepository);
    ui = NyxPluginUi._(this, runtime, entry);
  }

  static const abiVersion = PluginManifestV2.currentAbiVersion;

  final NyxPluginRelease release;
  final NyxPluginAccess _access;
  String get pluginId => _access.pluginId;
  String get sessionId => _access.sessionId;
  Future<void> get revoked => _access.revoked;

  late final NyxPluginEvents events;
  late final NyxPluginVariables variables;
  late final NyxPluginChat chat;
  late final NyxPluginPrompt prompt;
  late final NyxPluginTables tables;
  late final NyxPluginStorage storage;
  late final NyxPluginGeneration generation;
  late final NyxPluginFiles files;
  late final NyxPluginNetwork network;
  late final NyxPluginSettings settings;
  late final NyxPluginUi ui;

  void _require(String permission) {
    _access._check();
    if (!release.grantedPermissions.contains(permission)) {
      throw PluginPackageException('permission', '插件未获授权：$permission');
    }
  }

  void _requireActive() {
    _access._check();
    if (!_access._active) throw StateError('插件尚未激活');
  }

  Future<T> _call<T>(String permission, Future<T> Function() operation) async {
    _require(permission);
    return _access._call(operation);
  }

  Future<T> _write<T>(String permission, Future<T> Function() operation) async {
    _requireActive();
    return _call(permission, operation);
  }
}

typedef _GuardedHost = Future<T> Function<T>(
  String permission,
  Future<T> Function() operation,
);

List<Map<String, Object?>> _copyRows(List<Map<String, Object?>> rows) =>
    List.unmodifiable(rows.map((row) => VariableValues(row).entries));

Object? _copyValue(Object? value) =>
    VariableValues({'value': value}).entries['value'];

final class NyxPluginEvents {
  NyxPluginEvents._(this._host, this._bus);

  final NyxPluginHostContext _host;
  final NyxEventBus _bus;
  final _subscriptions = <void Function()>{};

  Stream<NyxEventRecord> subscribe(String topic, {int? fromCursor}) {
    _host._require('events.subscribe');
    late final StreamController<NyxEventRecord> controller;
    StreamSubscription<NyxEventRecord>? subscription;

    void stop() {
      _subscriptions.remove(stop);
      final current = subscription;
      subscription = null;
      if (current != null) unawaited(current.cancel());
      if (!controller.isClosed) unawaited(controller.close());
    }

    controller = StreamController<NyxEventRecord>(
      onListen: () {
        _subscriptions.add(stop);
        void connect() {
          if (controller.isClosed || !_host._access.isCurrent) {
            stop();
            return;
          }
          subscription = _bus
              .subscribe(
                topic,
                fromCursor: fromCursor,
                sessionId: _host.sessionId,
              )
              .listen(
                controller.add,
                onError: controller.addError,
                onDone: stop,
              );
          if (controller.isPaused) subscription!.pause();
        }

        if (_host._access._active) {
          connect();
        } else {
          unawaited(
            _host._access._started.future.then((started) {
              if (started) {
                connect();
              } else {
                stop();
              }
            }),
          );
        }
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: stop,
    );
    return controller.stream.where((_) => _host._access.isCurrent);
  }

  NyxEventRecord publish(
    String topic, [
    Map<String, Object?> payload = const {},
  ]) {
    _host._requireActive();
    _host._require('events.publish');
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,128}$').hasMatch(topic)) {
      throw ArgumentError.value(topic, 'topic');
    }
    return _bus.publish(
      'plugin.${_host.pluginId}.$topic',
      _host.sessionId,
      VariableValues(payload).entries,
    );
  }

  void _revoke() {
    for (final stop in _subscriptions.toList()) {
      stop();
    }
  }
}

final class NyxPluginVariables {
  const NyxPluginVariables._(this.read, this.write);

  final Future<Object?> Function(String key) read;
  final Future<void> Function(String key, Object? value) write;
}

final class NyxPluginChat {
  const NyxPluginChat._(this._read, this.setDraft);

  final Future<List<NyxPluginMessage>> Function(int limit) _read;
  final Future<void> Function(String text) setDraft;

  Future<List<NyxPluginMessage>> readMessages({int limit = 100}) =>
      _read(RangeError.checkValueInInterval(limit, 1, 1024, 'limit'));
}

final class NyxPluginPrompt {
  const NyxPluginPrompt._(this.read, this.set);

  final Future<String?> Function(String key) read;
  final Future<void> Function(String key, String? text) set;
}

final class NyxPluginTables {
  const NyxPluginTables._(
    this.read,
    this.replace,
    this.snapshot,
    this.openManager,
    this.review,
  );

  final Future<List<Map<String, Object?>>> Function(String table) read;
  final Future<void> Function(String table, List<Map<String, Object?>> rows)
  replace;

  final Future<TableDocument?> Function(String table) snapshot;

  /// 打开当前会话表格管理页，以便创建或选择明确的目标表。
  final Future<void> Function() openManager;

  /// 返回 null 表示未批准；只返回经过用户批准并成功持久化的表格。
  final Future<TableDocument?> Function(TableExtractionDraft draft) review;
}

final class NyxPluginGeneration {
  const NyxPluginGeneration._(this.request);

  final Future<String?> Function(String prompt) request;
}

final class NyxPluginFiles {
  const NyxPluginFiles._(this._read);

  final Future<List<int>> Function(String path) _read;

  /// 只读当前包资产，拒绝绝对路径、跳级、路径编码和平台路径分隔符。
  Future<List<int>> readAsset(String relativePath) {
    if (relativePath.length > 512 ||
        relativePath
            .split('/')
            .any(
              (part) =>
                  part == '.' ||
                  part == '..' ||
                  !RegExp(r'^[A-Za-z0-9_. -]+$').hasMatch(part) ||
                  part.endsWith('.') ||
                  part.endsWith(' '),
            )) {
      throw const PluginPackageException('files', '插件资源路径无效');
    }
    return _read(relativePath);
  }
}

final class NyxPluginNetwork {
  const NyxPluginNetwork._(this.request);

  final Future<NyxPluginNetworkResponse> Function(
    NyxPluginNetworkRequest request,
  )
  request;
}

final class NyxPluginStorage {
  const NyxPluginStorage._(this._host, this._repository);

  final NyxPluginHostContext _host;
  final PluginSessionStateRepository _repository;
  static const _prefix = 'nyx.kv.';

  Future<String?> get(String key) => _host._call(
    'storage.local',
    () => _repository.get(_host._access.scope, _storageKey(key)),
  );

  Future<Map<String, String>> read() => _host._call(
    'storage.local',
    () async => Map.unmodifiable({
      for (final entry in (await _repository.read(_host._access.scope)).entries)
        if (entry.key.startsWith(_prefix))
          entry.key.substring(_prefix.length): entry.value,
    }),
  );

  Future<void> set(String key, String value) => _host._write(
    'storage.local',
    () => _repository.set(
      _host._access.scope,
      _storageKey(key),
      value,
      isCurrent: () => _host._access.isCurrent,
    ),
  );

  static String _storageKey(String key) {
    if (!RegExp(r'^[A-Za-z0-9_.-]{1,121}$').hasMatch(key)) {
      throw ArgumentError.value(key, 'key');
    }
    return '$_prefix$key';
  }
}

/// 声明式设置仅能访问该清单中的键；未保存时使用字段默认值。
final class NyxPluginSettings {
  NyxPluginSettings._(this._host, this._repository) {
    unawaited(_host.revoked.then((_) => _changes.close()));
  }

  final NyxPluginHostContext _host;
  final PluginSessionStateRepository _repository;
  final _changes = StreamController<String>.broadcast();
  Stream<String> get changes => _changes.stream;
  List<PluginSettingField> get fields =>
      _host.release.manifest.contributions.settingsSchema;

  Future<Map<String, Object?>> read() => _host._access._call(() async {
    final stored = await _repository.read(_host._access.scope);
    return Map.unmodifiable({
      for (final field in fields)
        field.key: _decode(field, stored[_settingKey(field.key)]),
    });
  });

  Future<T?> get<T>(String key) => _host._access._call<T?>(() async {
    final field = _field(key);
    final raw = await _repository.get(_host._access.scope, _settingKey(key));
    final value = _decode(field, raw);
    if (value == null) return null;
    if (value is! T) throw ArgumentError('设置 $key 的读取类型不匹配');
    return value as T;
  });

  /// null 清除该值的覆盖，后续读取回到字段默认值。
  Future<void> set<T>(String key, T? value) => _host._access._call(() async {
    _host._requireActive();
    if (!_field(key).isValidValue(value)) {
      throw ArgumentError.value(value, key, '设置值与声明不符');
    }
    await _repository.set(
      _host._access.scope,
      _settingKey(key),
      jsonEncode(value),
      isCurrent: () => _host._access.isCurrent,
    );
    if (_host._access.isCurrent && !_changes.isClosed) _changes.add(key);
  });

  PluginSettingField _field(String key) {
    for (final field in fields) {
      if (field.key == key) return field;
    }
    throw ArgumentError.value(key, 'key', '未声明的插件设置');
  }

  // 将清单允许的任意键映射到旧仓库的有界 ASCII 键空间。
  static String _settingKey(String key) =>
      'nyx.settings.${_settingsKeyEncoder(key)}';

  static Object? _decode(PluginSettingField field, String? raw) {
    final Object? value;
    try {
      value = (raw == null ? null : jsonDecode(raw)) ?? field.defaultValue;
    } on FormatException {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
    if (!field.isValidValue(value)) {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
    return field.type == PluginSettingFieldType.slider && value is num
        ? value.toDouble()
        : value;
  }
}

String _settingsKeyEncoder(String input) =>
    sha256.convert(utf8.encode(input)).toString();

enum NyxPluginOverlayKind {
  dialog,
  bottomSheet,
  floatingButton;

  static NyxPluginOverlayKind of(PluginSlotContribution contribution) =>
      switch (contribution.metadata['presentation']) {
        'bottomSheet' => bottomSheet,
        'floatingButton' => floatingButton,
        _ => dialog,
      };
}

final class NyxPluginOverlay {
  const NyxPluginOverlay._(this.contribution, this.kind);

  final PluginSlotContribution contribution;
  final NyxPluginOverlayKind kind;
}

final class NyxPluginUi {
  const NyxPluginUi._(this._host, this._runtime, this._entry);

  final NyxPluginHostContext _host;
  final NyxPluginRuntimeRegistry _runtime;
  final _RuntimePlugin _entry;

  /// 同一 ID 再注册会更新贡献；旧按钮和旧浮层失效。
  void register(PluginSlotContribution contribution) {
    _host._require('ui.render');
    if (contribution.pluginId != _host.pluginId ||
        contribution.contributionId.trim().isEmpty ||
        !_host.release.manifest.contributions.slots.contains(
          contribution.slot,
        )) {
      throw const PluginPackageException('slot', '插件贡献不属于其声明的槽位');
    }
    _entry.slots[contribution.contributionId] = contribution;
    _runtime._slotsChanged(_entry);
  }

  void unregister(String contributionId) {
    _host._require('ui.render');
    if (_entry.slots.remove(contributionId) != null) {
      _runtime._slotsChanged(_entry);
    }
  }

  bool showOverlay(String contributionId) {
    _host._require('ui.render');
    final item = _entry.slots[contributionId];
    return item != null && _runtime.showOverlay(item);
  }

  bool dismissOverlay([String? contributionId]) {
    _host._require('ui.render');
    final open = _runtime.overlay;
    if (open == null ||
        !_runtime._isActive(_entry) ||
        open.contribution.pluginId != _host.pluginId ||
        (contributionId != null &&
            open.contribution.contributionId != contributionId)) {
      return false;
    }
    _runtime.dismissOverlay(open);
    return true;
  }
}

final class _RuntimePlugin {
  _RuntimePlugin(this.release, this.access);

  final NyxPluginRelease release;
  final NyxPluginAccess access;
  final slots = <String, PluginSlotContribution>{};
  late final NyxPluginHostContext host;

  void revoke() {
    access._revoke();
    host.events._revoke();
    slots.clear();
  }
}

/// 一个注册表只承载一个会话。启动失败时保留既有运行实例和槽位。
final class NyxPluginRuntimeRegistry {
  NyxPluginRuntimeRegistry({
    required this.sessionId,
    required NyxEventBus eventBus,
    required PluginSessionStateRepository stateRepository,
    required NyxPluginHostPorts ports,
    required NyxPluginEntrypoint startPlugin,
  }) : _eventBus = eventBus,
       _stateRepository = stateRepository,
       _ports = ports,
       _startPlugin = startPlugin {
    PluginStateScope(sessionId: sessionId, pluginId: 'nyx', digest: '0' * 64);
  }

  final String sessionId;
  final NyxEventBus _eventBus;
  final PluginSessionStateRepository _stateRepository;
  final NyxPluginHostPorts _ports;
  final NyxPluginEntrypoint _startPlugin;
  final _changes = StreamController<int>.broadcast();
  final _starting = <_RuntimePlugin>{};
  Map<String, _RuntimePlugin> _active = {};
  bool _changing = false;
  bool _disposed = false;
  int _revision = 0;
  NyxPluginOverlay? _overlay;

  Stream<int> get changes => _changes.stream;
  int get revision => _revision;
  Set<String> get activePluginIds => Set.unmodifiable(_active.keys);
  NyxPluginOverlay? get overlay => _overlay;

  Future<void> activate(NyxPluginRelease release) => reconcile([
    for (final entry in _active.values)
      if (entry.release.manifest.id != release.manifest.id) entry.release,
    release,
  ]);

  Future<void> pause(String pluginId) => reconcile([
    for (final entry in _active.values)
      if (entry.release.manifest.id != pluginId) entry.release,
  ]);

  Future<void> resume(NyxPluginRelease release) => activate(release);

  /// 更新依赖时一并重建受影响的运行实例。
  Future<void> reconcile(Iterable<NyxPluginRelease> releases) async {
    if (_disposed || _changing) {
      throw StateError('插件运行时已关闭或正在变更');
    }
    _changing = true;
    final next = <String, _RuntimePlugin>{};
    try {
      final ordered = _dependencyOrder(releases);
      if (_disposed) throw StateError('插件运行时已关闭');
      for (final release in ordered) {
        final id = release.manifest.id;
        final existing = _active[id];
        final changedDependency = release
            .manifest
            .contributions
            .dependencies
            .keys
            .any((id) => !identical(next[id], _active[id]));
        if (existing != null &&
            identical(existing.release, release) &&
            !changedDependency) {
          next[id] = existing;
          continue;
        }
        final access = NyxPluginAccess._(
          PluginStateScope(
            sessionId: sessionId,
            pluginId: id,
            digest: release.digest,
          ),
        );
        final entry = _RuntimePlugin(release, access);
        entry.host = NyxPluginHostContext._(
          release: release,
          access: access,
          runtime: this,
          entry: entry,
        );
        _starting.add(entry);
        await _startPlugin(release, entry.host);
        access._check();
        if (_disposed) throw StateError('插件运行时已关闭');
        next[id] = entry;
      }
      if (next.length != _active.length ||
          next.entries.any(
            (item) => !identical(item.value, _active[item.key]),
          )) {
        final previous = _active;
        _active = next;
        for (final entry in previous.entries.toList().reversed) {
          if (!identical(next[entry.key], entry.value)) entry.value.revoke();
        }
        for (final entry in next.values) {
          entry.access._activate();
        }
        _clearStaleOverlay();
        _notify();
      }
    } finally {
      for (final entry in _starting) {
        if (!_isActive(entry)) entry.revoke();
      }
      _starting.clear();
      _changing = false;
    }
  }

  static List<NyxPluginRelease> _dependencyOrder(
    Iterable<NyxPluginRelease> releases,
  ) {
    final byId = <String, NyxPluginRelease>{};
    for (final release in releases) {
      final id = release.manifest.id;
      if (byId.containsKey(id)) {
        throw ArgumentError.value(id, 'releases', '运行列表含重复插件');
      }
      byId[id] = release;
    }
    final ordered = <NyxPluginRelease>[];
    final visiting = <String>{};
    final visited = <String>{};
    void visit(String id) {
      if (visited.contains(id)) return;
      if (!visiting.add(id)) {
        throw PluginPackageException('dependency', '插件运行依赖存在循环：$id');
      }
      final release = byId[id];
      if (release == null) {
        throw PluginPackageException('dependency', '运行列表缺少插件依赖：$id');
      }
      for (final dependency
          in release.manifest.contributions.dependencies.keys) {
        visit(dependency);
      }
      visiting.remove(id);
      visited.add(id);
      ordered.add(release);
    }

    for (final id in byId.keys) {
      visit(id);
    }
    return ordered;
  }

  List<PluginSlotContribution> contributionsFor(PluginSlotId slot) {
    final result =
        [
          for (final entry in _active.values)
            for (final item in entry.slots.values)
              if (item.visible && item.slot == slot) item,
        ]..sort((a, b) {
          final priority = b.priority.compareTo(a.priority);
          if (priority != 0) return priority;
          final plugin = a.pluginId.compareTo(b.pluginId);
          return plugin == 0
              ? a.contributionId.compareTo(b.contributionId)
              : plugin;
        });
    return List.unmodifiable(result);
  }

  NyxPluginSettings? settingsFor(PluginSlotContribution item) =>
      item.slot == PluginSlotId.pluginSettings && isCurrent(item)
      ? _active[item.pluginId]!.host.settings
      : null;

  bool isCurrent(PluginSlotContribution item) =>
      item.visible &&
      item.enabled &&
      identical(_active[item.pluginId]?.slots[item.contributionId], item);

  Future<void> runAction(
    PluginSlotContribution item,
    Map<String, Object?> contextData,
  ) async {
    if (!isCurrent(item)) return;
    await item.onAction?.call(
      Map.unmodifiable({...contextData, 'sessionId': sessionId}),
    );
  }

  bool showOverlay(PluginSlotContribution item) {
    if (!isCurrent(item) || item.slot != PluginSlotId.chatOverlay) return false;
    final kind = NyxPluginOverlayKind.of(item);
    if (kind == NyxPluginOverlayKind.floatingButton) return false;
    if (identical(_overlay?.contribution, item)) return true;
    _overlay = NyxPluginOverlay._(item, kind);
    _notify();
    return true;
  }

  void dismissOverlay(NyxPluginOverlay overlay) {
    if (!identical(_overlay, overlay)) return;
    _overlay = null;
    _notify();
  }

  bool _isActive(_RuntimePlugin entry) =>
      identical(_active[entry.release.manifest.id], entry);

  void _slotsChanged(_RuntimePlugin entry) {
    if (!_isActive(entry)) return;
    _clearStaleOverlay();
    _notify();
  }

  void _clearStaleOverlay() {
    final open = _overlay;
    if (open != null && !isCurrent(open.contribution)) _overlay = null;
  }

  void _notify() {
    if (!_disposed) _changes.add(++_revision);
  }

  void dispose() {
    if (_disposed) return;
    for (final entry in {..._active.values, ..._starting}) {
      entry.revoke();
    }
    _active.clear();
    _overlay = null;
    _notify();
    _disposed = true;
    unawaited(_changes.close());
  }
}
