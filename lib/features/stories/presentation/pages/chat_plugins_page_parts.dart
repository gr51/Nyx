// 会话插件页的分区标题、头像、卡片与设置弹窗。
part of 'chat_plugins_page.dart';

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: nyx.muted,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: style),
            ),
          ),
          if (trailing != null)
            Text(
              trailing!,
              style: style?.copyWith(
                color: nyx.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}

class _SurfaceCard extends StatelessWidget {
  const _SurfaceCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: nyx.border.withValues(alpha: 0.72),
          width: 0.75,
        ),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

class _RowDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    thickness: 0.5,
    indent: 66,
    color: context.nyx.border.withValues(alpha: 0.5),
  );
}

class _SessionPluginAvatar extends StatelessWidget {
  const _SessionPluginAvatar({required this.glyph, required this.active});

  final IconData glyph;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final bg = active
        ? nyx.accent.withValues(alpha: 0.12)
        : nyx.border.withValues(alpha: 0.32);
    final fg = active ? nyx.accent : nyx.muted;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
      ),
      alignment: Alignment.center,
      child: Icon(glyph, size: 20, color: fg),
    );
  }
}

class _ChatPluginSettingsSheet extends StatefulWidget {
  const _ChatPluginSettingsSheet({
    required this.glyph,
    required this.title,
    required this.settings,
    required this.enabled,
  });

  final IconData glyph;
  final String title;
  final NyxPluginSettings settings;
  final bool enabled;

  @override
  State<_ChatPluginSettingsSheet> createState() =>
      _ChatPluginSettingsSheetState();
}

class _ChatPluginSettingsSheetState extends State<_ChatPluginSettingsSheet> {
  late Future<Map<String, Object?>> _values;
  StreamSubscription<String>? _subscription;

  @override
  void initState() {
    super.initState();
    _values = widget.settings.read();
    _subscription = widget.settings.changes.listen((_) => _reload());
  }

  void _reload() {
    if (mounted) setState(() => _values = widget.settings.read());
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  Future<void> _save(String key, Object? value) {
    if (!mounted || !widget.enabled) {
      throw StateError('当前无法更改插件设置');
    }
    return widget.settings.set(key, value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _SessionPluginAvatar(glyph: widget.glyph, active: true),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          NyxStrings.tr(context, '插件选项', 'Plugin options'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: context.nyx.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              FutureBuilder<Map<String, Object?>>(
                future: _values,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return NyxNoticeBanner(
                      message: NyxStrings.tr(
                        context,
                        '未能读取插件设置',
                        'Could not load plugin settings',
                      ),
                      actions: [
                        TextButton(
                          onPressed: _reload,
                          child: Text(NyxStrings.of(context).retry),
                        ),
                      ],
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: NyxListSkeleton(itemCount: 2),
                    );
                  }
                  return ExcludeFocus(
                    excluding: !widget.enabled,
                    child: AbsorbPointer(
                      absorbing: !widget.enabled,
                      child: PluginSettingsView(
                        fields: widget.settings.fields,
                        values: snapshot.requireData,
                        onChanged: _save,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
