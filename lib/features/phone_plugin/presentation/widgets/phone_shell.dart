// 小手机原生外壳：模拟状态栏（时间、信号、关闭）、四个应用页与底部 Tab 导航，浮动与全屏两种尺寸共用。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../view_models/phone_view_model.dart';
import 'phone_contacts_tab.dart';
import 'phone_messages_tab.dart';
import 'phone_moments_tab.dart';
import 'phone_notes_tab.dart';
import 'phone_style.dart';

class PhoneShell extends StatelessWidget {
  const PhoneShell({super.key, required this.model, this.onClose, this.closeLabel = '关闭小手机'});

  final PhoneViewModel model;
  final VoidCallback? onClose;
  final String closeLabel;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final palette = PhonePalette.of(context, model.config);
      final tokens = palette.tokens;
      return Semantics(
        container: true,
        label: model.config.title,
        explicitChildNodes: true,
        child: Material(
          color: tokens.bg,
          child: Column(
            children: [
              _StatusBar(title: model.config.title, palette: palette, onClose: onClose, closeLabel: closeLabel),
              if (model.error case final message?)
                Container(
                  width: double.infinity,
                  color: Theme.of(context).colorScheme.errorContainer,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text(
                    message,
                    style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer, fontSize: 12),
                  ),
                ),
              Expanded(child: _body(palette)),
              NavigationBar(
                height: 64,
                backgroundColor: tokens.surface,
                indicatorColor: palette.accent.withValues(alpha: 0.18),
                labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                selectedIndex: model.tab.index,
                onDestinationSelected: (index) {
                  model.closeThread();
                  model.selectTab(PhoneTab.values[index]);
                },
                destinations: [
                  NavigationDestination(
                    icon: Badge(
                      isLabelVisible: model.unread > 0,
                      label: Text(model.unread > 99 ? '99+' : '${model.unread}'),
                      child: const Icon(Icons.chat_bubble_outline),
                    ),
                    selectedIcon: const Icon(Icons.chat_bubble),
                    label: '消息',
                    tooltip: model.unread > 0 ? '消息，${model.unread} 条未读' : '消息',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.contacts_outlined),
                    selectedIcon: Icon(Icons.contacts),
                    label: '联系人',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.camera_outlined),
                    selectedIcon: Icon(Icons.camera),
                    label: '动态',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.photo_library_outlined),
                    selectedIcon: Icon(Icons.photo_library),
                    label: '备忘',
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _body(PhonePalette palette) => switch (model.tab) {
    PhoneTab.messages => PhoneMessagesTab(model: model, palette: palette),
    PhoneTab.contacts => PhoneContactsTab(
      model: model,
      palette: palette,
      onMessage: (id) {
        model.selectTab(PhoneTab.messages);
        model.openThread(id);
      },
    ),
    PhoneTab.moments => PhoneMomentsTab(model: model, palette: palette),
    PhoneTab.notes => PhoneNotesTab(model: model, palette: palette),
  };
}

class _StatusBar extends StatefulWidget {
  const _StatusBar({required this.title, required this.palette, required this.onClose, required this.closeLabel});

  final String title;
  final PhonePalette palette;
  final VoidCallback? onClose;
  final String closeLabel;

  @override
  State<_StatusBar> createState() => _StatusBarState();
}

class _StatusBarState extends State<_StatusBar> {
  Timer? _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  /// 在下一个整分钟刷新时钟。
  void _schedule() {
    final now = DateTime.now();
    _timer = Timer(Duration(seconds: 60 - now.second), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.palette.tokens;
    final style = TextStyle(color: tokens.text, fontSize: 13, fontWeight: FontWeight.w600);
    return Container(
      color: tokens.surface,
      padding: const EdgeInsetsDirectional.only(start: 16),
      child: Row(
        children: [
          ExcludeSemantics(child: Text(phoneClock(_now), style: style)),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(widget.title, textAlign: TextAlign.center, style: style),
            ),
          ),
          ExcludeSemantics(
            child: Row(
              spacing: 4,
              children: [
                Icon(Icons.signal_cellular_alt, size: 16, color: tokens.text),
                Icon(Icons.wifi, size: 16, color: tokens.text),
                Icon(Icons.battery_5_bar, size: 16, color: tokens.text),
              ],
            ),
          ),
          if (widget.onClose case final close?)
            IconButton(tooltip: widget.closeLabel, icon: const Icon(Icons.close), onPressed: close)
          else
            const SizedBox(width: 16, height: 48),
        ],
      ),
    );
  }
}
