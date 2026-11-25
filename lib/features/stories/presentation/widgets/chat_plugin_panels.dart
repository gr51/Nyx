// 按本会话已持久化的精确摘要授权加载插件，只向其投递有界聊天事件。
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_runtime_panel.dart';

import '../../domain/models/chat_plugin_grant.dart';
import '../../domain/models/chat_turn.dart';
import '../view_models/chat_session_settings_token.dart';
import '../view_models/chat_view_model.dart';

class ChatPluginPanels extends StatefulWidget {
  const ChatPluginPanels({
    super.key,
    required this.model,
    required this.packages,
    required this.states,
    required this.draft,
    required this.onOpenSettings,
  });

  final ChatViewModel model;
  final PluginPackageRepository packages;
  final PluginSessionStateRepository states;
  final TextEditingController draft;
  final VoidCallback onOpenSettings;

  @override
  State<ChatPluginPanels> createState() => _ChatPluginPanelsState();
}

class _PluginEntry {
  const _PluginEntry(this.grant, this.name, this.runtime);
  final ChatPluginGrant grant;
  final String name;
  final LocalPluginRuntime? runtime;
}

class _ChatPluginPanelsState extends State<ChatPluginPanels>
    with WidgetsBindingObserver {
  static const _maxText = 2000;
  static const _maxDraft = 100000;

  ChatSessionSettingsToken? _token;
  List<ChatPluginGrant> _grants = const [];
  List<_PluginEntry> _entries = const [];
  ModalRoute<dynamic>? _route;
  int _generation = 0;
  int _selected = 0;
  int _acceptedSerial = 0;
  String? _busySession;
  String? _completedTurnId;
  bool _foreground = true;
  bool _routeCurrent = true;
  bool _dark = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    widget.model.addListener(_onModel);
    widget.draft.addListener(_onDraft);
    _acceptedSerial = widget.model.acceptedTurnSerial;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextRoute = ModalRoute.of(context);
    if (_route != nextRoute) {
      _route?.animation?.removeStatusListener(_onRouteAnimation);
      _route = nextRoute;
      _route?.animation?.addStatusListener(_onRouteAnimation);
    }
    _routeCurrent = nextRoute?.isCurrent ?? true;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final themeChanged = dark != _dark;
    _dark = dark;
    _sync(force: themeChanged, notify: false);
  }

  void _onRouteAnimation(AnimationStatus _) {
    if (!mounted) return;
    final current = _route?.isCurrent ?? true;
    if (_routeCurrent == current) return;
    _routeCurrent = current;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _route?.animation?.removeStatusListener(_onRouteAnimation);
    widget.model.removeListener(_onModel);
    widget.draft.removeListener(_onDraft);
    _generation++;
    _release(_entries);
    super.dispose();
  }

  bool _valid(int generation) => mounted && generation == _generation;

  void _release(Iterable<_PluginEntry> entries) {
    for (final entry in entries) {
      entry.runtime?.dispose();
    }
  }

  /// 只运行本会话已保存且摘要精确匹配的授权，切会话时立即撤销旧实例。
  void _sync({bool force = false, bool notify = true}) {
    final model = widget.model;
    final token = _foreground && _routeCurrent ? model.captureSettings() : null;
    final grants = token == null
        ? const <ChatPluginGrant>[]
        : [
            for (final grant in model.currentSession!.pluginGrants)
              if (grant.capabilities.contains('ui.render') &&
                  model.isPluginGrantActive(token, grant))
                grant,
          ];
    if (!force &&
        token?.sessionId == _token?.sessionId &&
        token?.epoch == _token?.epoch &&
        listEquals(grants, _grants)) {
      return;
    }
    _release(_entries);
    _token = token;
    _grants = grants;
    _entries = const [];
    _selected = 0;
    final generation = ++_generation;
    if (grants.isNotEmpty) {
      _loading = true;
      unawaited(_load(generation, token!, grants));
    } else {
      _loading = false;
    }
    if (notify && mounted) setState(() {});
  }

  Future<void> _load(
    int generation,
    ChatSessionSettingsToken token,
    List<ChatPluginGrant> grants,
  ) async {
    final entries = <_PluginEntry>[];
    try {
      List<PluginInstallation>? installed;
      try {
        installed = await widget.packages.listInstalled();
      } catch (_) {}
      for (final grant in grants) {
        if (!_valid(generation)) break;
        var name = grant.id;
        LocalPluginRuntime? runtime;
        try {
          if (installed == null) throw StateError('plugin registry unavailable');
          final matches = installed.where(
            (value) =>
                value.manifest.id == grant.id && value.digest == grant.digest,
          );
          if (matches.isEmpty) continue;
          final manifest = matches.first.manifest;
          name = manifest.name;
          final files = await widget.packages.readRuntimeFiles(
            grant.id,
            grant.digest,
          );
          final scope = PluginStateScope(
            sessionId: token.sessionId,
            pluginId: grant.id,
            digest: grant.digest,
          );
          final state = grant.capabilities.contains('storage.local')
              ? await widget.states.read(scope)
              : const <String, String>{};
          if (!_valid(generation)) break;
          final created = LocalPluginRuntime(
            configuration: PluginRuntimeConfiguration(
              sessionId: token.sessionId,
              instanceId: '${grant.id}:$generation',
              epoch: token.epoch,
              entry: manifest.entry,
              css: manifest.css,
              files: {
                for (final file in files.entries)
                  if (file.key != 'manifest.json')
                    file.key: Uint8List.fromList(file.value),
              },
              capabilities: grant.capabilities,
              contextSnapshot: _context(),
              initialState: state,
            ),
            isCurrent: () =>
                _valid(generation) &&
                widget.model.isPluginGrantActive(token, grant),
            onStorage: (request) => _storage(scope, request),
          );
          created.state.addListener(() {
            if (created.state.value == PluginRuntimeState.ready) {
              _send(created, 'draft.changed', {'text': widget.draft.text});
            }
          });
          runtime = created;
        } catch (_) {
          runtime = null;
        }
        entries.add(_PluginEntry(grant, name, runtime));
      }
      if (!_valid(generation)) {
        _release(entries);
        return;
      }
      setState(() => _entries = entries);
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  Future<String?> _storage(
    PluginStateScope scope,
    PluginStorageRequest request,
  ) async {
    if (request.operation == 'get') return widget.states.get(scope, request.key);
    await widget.states.set(
      scope,
      request.key,
      request.value!,
      isCurrent: request.isCurrent,
    );
    return null;
  }

  String _clip(String text) =>
      text.length <= _maxText ? text : text.substring(0, _maxText);

  Map<String, Object?> _context() {
    final model = widget.model;
    final turns = model.turns;
    return {
      'theme': _dark ? 'dark' : 'light',
      'characterName': model.character?.name ?? '',
      'turns': [
        for (final turn in turns.skip(max(0, turns.length - 20)))
          {
            'id': turn.id,
            'userText': _clip(turn.userText),
            'assistantText': _clip(turn.assistantText),
            'status': turn.status.name,
          },
      ],
    };
  }

  void _send(
    LocalPluginRuntime runtime,
    String name,
    Map<String, Object?> payload,
  ) {
    if (runtime.state.value != PluginRuntimeState.ready) return;
    if (name == 'draft.changed' &&
        (payload['text'] as String).length > _maxDraft) {
      return;
    }
    unawaited(runtime.publish(name, payload).catchError((Object _) => false));
  }

  void _publish(String name, Map<String, Object?> payload) {
    for (final entry in _entries) {
      final runtime = entry.runtime;
      if (runtime != null) _send(runtime, name, payload);
    }
  }

  void _onDraft() => _publish('draft.changed', {'text': widget.draft.text});

  void _onModel() {
    _sync();
    final model = widget.model;
    final serial = model.acceptedTurnSerial;
    if (serial != _acceptedSerial) {
      _acceptedSerial = serial;
      final acceptedId = model.acceptedTurnId;
      for (final turn in model.turns) {
        if (turn.id == acceptedId) {
          _publish('turn.saved', {
            'turnId': turn.id,
            'userText': _clip(turn.userText),
          });
          break;
        }
      }
    }
    final completedSession = _busySession;
    final turns = model.turns;
    final last = turns.isEmpty ? null : turns.last;
    if (completedSession != null &&
        !model.busy &&
        completedSession == model.sessionId &&
        last != null &&
        last.status == ChatTurnStatus.complete &&
        last.id != _completedTurnId) {
      _completedTurnId = last.id;
      _publish('reply.completed', {
        'turnId': last.id,
        'text': _clip(last.assistantText),
      });
    }
    _busySession = model.busy ? model.sessionId : null;
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    if (entries.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final index = _selected.clamp(0, entries.length - 1);
    final entry = entries[index];
    final runtime = entry.runtime;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entries.length > 1)
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: entries.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) => Center(
                  child: ChoiceChip(
                    label: Text(entries[i].name),
                    selected: i == index,
                    onSelected: (_) => setState(() => _selected = i),
                  ),
                ),
              ),
            ),
          if (runtime == null)
            SizedBox(
              height: 48,
              child: Center(
                child: TextButton(
                  onPressed: widget.onOpenSettings,
                  child: Text('${entry.name}未能载入，检查授权'),
                ),
              ),
            )
          else
            PluginRuntimePanel(
              key: ValueKey(entry.grant.id),
              runtime: runtime,
              height: 96,
            ),
        ],
      ),
    );
  }
}
