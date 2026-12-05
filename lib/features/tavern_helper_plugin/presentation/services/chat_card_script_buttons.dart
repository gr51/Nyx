// 承载卡片脚本按钮表与提示注入的读写：按钮事件名、可见按钮投影和一次性注入均按会话归属校验。
part of 'chat_card_script_host.dart';

/// 脚本按钮与提示注入的私有实现，挂在宿主类上共享会话租约与写入序列化。
extension ChatCardScriptButtons on ChatCardScriptHost {
  /// 当前会话按脚本保存的按钮表：`{scriptId: [{name, visible}]}`。
  /// 与 `scriptVariables` 同层存放于会话不透明元数据，缺失时即空表。
  Map<String, Object?> get _scriptButtons {
    final raw = _session?.messageStream.chatMetadata['scriptButtons'];
    if (raw is! Map<String, Object?>) return const {};
    final result = <String, Object?>{};
    for (final entry in raw.entries) {
      final buttons = entry.value;
      if (buttons is! List) continue;
      final parsed = <Object?>[];
      var valid = true;
      for (final button in buttons) {
        if (button is! Map) {
          valid = false;
          break;
        }
        final name = button['name'];
        final visible = button['visible'];
        if (name is! String || name.isEmpty || name.length > 128) {
          valid = false;
          break;
        }
        parsed.add(
          Map<String, Object?>.unmodifiable({
            'name': name,
            'visible': visible is bool ? visible : true,
          }),
        );
      }
      if (valid) result[entry.key] = List<Object?>.unmodifiable(parsed);
    }
    return result;
  }

  /// 供可信 UI 投影的可见按钮事件：只读取当前会话与仍在授权中的宿主。
  List<({String id, String label})> get visibleScriptButtons {
    if (!_current()) return const [];
    final result = <({String id, String label})>[];
    for (final entry in _scriptButtons.entries) {
      final scriptId = entry.key;
      final buttons = entry.value;
      if (buttons is! List) continue;
      for (final button in buttons) {
        if (button is! Map || button['visible'] != true) continue;
        final name = button['name'];
        if (name is! String || name.isEmpty) continue;
        result.add((id: _buttonEvent(scriptId, name), label: name));
      }
    }
    return List.unmodifiable(result);
  }

  /// UI 触发已保存按钮的事件；事件名必须属于当前会话保存的按钮，不能由调用方拼接。
  Future<void> triggerScriptButton(String event) async {
    _check();
    if (!_isSavedButtonEvent(event)) throw StateError('unavailable');
    await dispatchHostEvent(event, const []);
  }

  bool _isSavedButtonEvent(String event) {
    for (final entry in _scriptButtons.entries) {
      final scriptId = entry.key;
      final buttons = entry.value;
      if (buttons is! List) continue;
      for (final button in buttons) {
        if (button is! Map) continue;
        final name = button['name'];
        if (name is String && _buttonEvent(scriptId, name) == event) {
          return true;
        }
      }
    }
    return false;
  }

  /// 本轮生成可消费的注入项；只在宿主仍授权且会话未切换时返回。
  List<NyxPromptInjection> get promptInjections {
    if (!_current()) return const [];
    return List.unmodifiable(_injectedPrompts.values);
  }

  /// 生成成功后移除一次性注入；常驻注入保留到脚本撤回或宿主撤销。
  void consumePromptInjections(List<NyxPromptInjection> used) {
    if (used.isEmpty) return;
    final consumed = Set<NyxPromptInjection>.identity()
      ..addAll(used.where((item) => item.ephemeral));
    _injectedPrompts.removeWhere((_, item) => consumed.contains(item));
  }

  /// 保存当前脚本的按钮表；只替换该脚本条目，其他脚本保持不变。
  Future<Object?> _replaceScriptButtons(
    Map<String, Object?> params, {
    required int messageIndex,
    required bool Function() requestCurrent,
    required Future<void> revoked,
  }) async {
    ChatCardScriptHost._keys(params, const {'script_id', 'buttons'});
    final declared = params['script_id'];
    final raw = params['buttons'];
    if (declared is! String || raw is! List || raw.length > 64) {
      throw StateError('invalid');
    }
    final scriptId = _verifiedScriptId(declared, messageIndex);
    final buttons = <Object?>[];
    for (final item in raw) {
      if (item is! Map<String, Object?>) throw StateError('invalid');
      ChatCardScriptHost._keys(item, const {'name', 'visible'});
      final name = item['name'];
      final visible = item.containsKey('visible') ? item['visible'] : true;
      if (name is! String ||
          name.isEmpty ||
          name.length > 128 ||
          visible is! bool) {
        throw StateError('invalid');
      }
      buttons.add(
        Map<String, Object?>.unmodifiable({'name': name, 'visible': visible}),
      );
    }
    final session = _session!;
    final current = _scriptButtons;
    final next = Map<String, Object?>.of(current);
    if (buttons.isEmpty) {
      // 单脚本清空只移除自己的条目；整份清空仍由空表请求完成。
      if (!current.containsKey(scriptId)) return {'revision': session.revision};
      next.remove(scriptId);
    } else {
      next[scriptId] = List<Object?>.unmodifiable(buttons);
    }
    if (_sameButtonTable(current, next)) return {'revision': session.revision};
    final revision = await _serializeWrite<int>(
      session,
      (isCurrent) async {
        if (!isCurrent()) throw StateError('stale');
        final committed = await chat.commitCardScriptStream(
          session.messageStream,
          metadataPatch: {'scriptButtons': next},
          expectedRevision: session.revision,
          isCurrent: isCurrent,
        );
        if (session.revision != committed ||
            session.savedRevision != committed ||
            session.saveFailed) {
          throw StateError('stale');
        }
        return committed;
      },
      isCurrent: requestCurrent,
      revoked: revoked,
    );
    return {'revision': revision};
  }

  /// 注入只登记在内存中，由宿主生成管线在请求组装时读取。
  Object? _applyPromptInjection(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) {
    _check(requestCurrent);
    final action = params['action'];
    if (action == 'inject') {
      ChatCardScriptHost._keys(params, const {'action', 'once', 'prompts'});
      final once = params['once'] ?? false;
      final prompts = params['prompts'];
      if (once is! bool ||
          prompts is! List ||
          prompts.isEmpty ||
          prompts.length > 32) {
        throw StateError('invalid');
      }
      final parsed = <String, NyxPromptInjection>{};
      var bytes = 0;
      for (final entry in prompts) {
        if (entry is! Map<String, Object?>) throw StateError('invalid');
        ChatCardScriptHost._keys(entry, const {
          'id',
          'position',
          'depth',
          'role',
          'content',
        });
        final id = entry['id'];
        final content = entry['content'];
        final role = entry['role'];
        final position = entry['position'];
        final depth = entry['depth'] ?? 0;
        if (id is! String ||
            content is! String ||
            role is! String ||
            depth is! int ||
            depth < 0 ||
            depth > 1024 ||
            !const {'in_chat', 'none'}.contains(position)) {
          throw StateError('invalid');
        }
        bytes += utf8.encode(content).length;
        if (bytes > 262144) throw StateError('limit');
        // `none` 表示本轮不参与组装，只保留在桥内，不进入宿主注入表。
        if (position == 'none') continue;
        try {
          parsed[id] = NyxPromptInjection(
            key: id,
            content: content,
            role: role,
            position: NyxPromptPosition.inChat,
            depth: depth,
            ephemeral: once,
          );
        } on ArgumentError {
          throw StateError('invalid');
        }
      }
      final merged = {..._injectedPrompts, ...parsed};
      if (merged.length > 128) throw StateError('limit');
      _injectedPrompts
        ..clear()
        ..addAll(merged);
      return {'injected': parsed.length};
    }
    if (action == 'uninject') {
      ChatCardScriptHost._keys(params, const {'action', 'ids'});
      final ids = params['ids'];
      if (ids is! List || ids.length > 256) throw StateError('invalid');
      for (final id in ids) {
        if (id is! String) throw StateError('invalid');
        _injectedPrompts.remove(id);
      }
      return {'uninjected': ids.length};
    }
    throw StateError('invalid');
  }
}

/// 按钮事件名与桥内实现一致：`${script_id}_${cyrb53(name)}`。
String _buttonEvent(String scriptId, String name) =>
    '${scriptId}_${_cyrb53(name)}';

/// 与 JSR `getStringHash` 相同的 cyrb53，仅使用 32 位无符号运算。
int _cyrb53(String text, [int seed = 0]) {
  const mask = 0xffffffff;
  int imul(int a, int b) => (a * b) & mask;
  var h1 = 0xdeadbeef ^ seed;
  var h2 = 0x41c6ce57 ^ seed;
  for (final unit in text.codeUnits) {
    h1 = imul(h1 ^ unit, 2654435761);
    h2 = imul(h2 ^ unit, 1597334677);
  }
  h1 = imul(h1 ^ (h1 >> 16), 2246822507) ^ imul(h2 ^ (h2 >> 13), 3266489909);
  h2 = imul(h2 ^ (h2 >> 16), 2246822507) ^ imul(h1 ^ (h1 >> 13), 3266489909);
  return 4294967296 * (2097151 & h2) + (h1 & mask);
}

final _declaredScriptId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$');

/// 声明的脚本标识必须与文档楼层一致；卡片自身的 `nyx-card-<index>` 由宿主签发，
/// 脚本不能借声明改写其他楼层。子帧标识由已认证文档内的父桥分配，按格式与文档作用域校验。
String _verifiedScriptId(String declared, int messageIndex) {
  if (declared.startsWith('nyx-card-')) {
    if (declared != 'nyx-card-$messageIndex') throw StateError('unavailable');
    return declared;
  }
  if (!_declaredScriptId.hasMatch(declared) ||
      const {'__proto__', 'constructor', 'prototype'}.contains(declared)) {
    throw StateError('invalid');
  }
  return declared;
}

bool _sameButtonTable(Map<String, Object?> a, Map<String, Object?> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key)) return false;
    if (jsonEncode(entry.value) != jsonEncode(b[entry.key])) return false;
  }
  return true;
}
