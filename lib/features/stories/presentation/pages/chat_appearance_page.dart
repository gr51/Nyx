// 用吸顶预览与四分组标签编辑当前会话外观，“仅此会话”切换会话覆盖与继承全局；由调用方保存覆盖值。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_page_body.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_preview.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_theme_grid.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/bubble_layout_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/bubble_style_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/canvas_settings_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/reading_font_selector.dart';
import 'package:nyx/features/appearance/presentation/widgets/reading_layout_selector.dart';

import '../../domain/models/chat_appearance_overrides.dart';
import '../widgets/chat_appearance_scope.dart';

enum _ChatAppearanceTab { theme, canvas, bubble, typography }

class ChatAppearancePage extends StatefulWidget {
  const ChatAppearancePage({
    super.key,
    required this.overrides,
    required this.defaults,
    required this.onChanged,
    this.enabled = true,
    this.galgameDisabledReason,
    this.onBackgroundChanged,
    this.saveStatus,
  });

  final ChatAppearanceOverrides? overrides;
  final NyxAppearance defaults;
  final ValueChanged<ChatAppearanceOverrides?> onChanged;
  final bool enabled;
  final String? galgameDisabledReason;
  final Future<bool> Function(BackgroundImageSelection?)? onBackgroundChanged;
  final Widget? saveStatus;

  @override
  State<ChatAppearancePage> createState() => _ChatAppearancePageState();
}

class _ChatAppearancePageState extends State<ChatAppearancePage> {
  var _tab = _ChatAppearanceTab.theme;

  ChatAppearanceOverrides get _base =>
      widget.overrides ?? const ChatAppearanceOverrides.empty();

  NyxLayoutMode? get _layoutOverride {
    final reason = widget.galgameDisabledReason?.trim();
    if (reason == null || reason.isEmpty) return null;
    final resolved = ChatAppearanceAdapter.resolve(
      widget.overrides,
      widget.defaults,
    ).layout;
    return resolved == NyxLayoutMode.galgame ? NyxLayoutMode.bubble : null;
  }

  void _update(ChatAppearanceOverrides? next) {
    if (widget.enabled) widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) => ChatAppearanceScope(
    overrides: widget.overrides,
    defaults: widget.defaults,
    layoutOverride: _layoutOverride,
    child: Builder(builder: _buildPage),
  );

  Widget _buildPage(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final enabled = widget.enabled;
    final overrides = widget.overrides;
    final tabContent = switch (_tab) {
      _ChatAppearanceTab.theme => _buildThemeTab(context),
      _ChatAppearanceTab.canvas => _buildCanvasTab(),
      _ChatAppearanceTab.bubble => _buildBubbleTab(context),
      _ChatAppearanceTab.typography => _buildTypographyTab(context),
    };
    final bodyItems = enabled
        ? tabContent
        : [
            Semantics(
              enabled: false,
              child: ExcludeFocus(
                child: IgnorePointer(
                  child: Opacity(
                    opacity: 0.5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 14,
                      children: tabContent,
                    ),
                  ),
                ),
              ),
            ),
          ];

    final s = NyxStrings.of(context);
    return NyxPageScaffold(
      title: s.text('会话外观', 'Session appearance'),
      actions: [
        NyxAppBarTextAction(
          label: s.text('恢复全局', 'Use global'),
          endPadding: 8,
          onPressed: enabled && overrides != null
              ? () => widget.onChanged(null)
              : null,
        ),
      ],
      body: AppearanceStickyPreviewLayout(
        preview: const AppearancePreview(),
        headerExtra: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                boxShadow: theme.brightness == Brightness.dark
                    ? null
                    : [
                        BoxShadow(
                          color: nyx.text.withValues(alpha: 0.03),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
              ),
              child: Material(
                color: nyx.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: nyx.border.withValues(
                      alpha: theme.brightness == Brightness.dark ? 0.65 : 0.6,
                    ),
                    width: 0.75,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  child: SwitchListTile(
                    key: const Key('chat-appearance-session-only'),
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      s.text('仅此会话', 'This session only'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    value: overrides != null,
                    // 打开写入空覆盖，关闭交还全局；两者都不改工坊默认值。
                    onChanged: enabled
                        ? (value) => widget.onChanged(
                            value
                                ? const ChatAppearanceOverrides.empty()
                                : null,
                          )
                        : null,
                  ),
                ),
              ),
            ),
            NyxSegmentedControl<_ChatAppearanceTab>(
              compact: true,
              segments: [
                NyxSegment(
                  value: _ChatAppearanceTab.theme,
                  label: s.text('主题', 'Theme'),
                ),
                NyxSegment(
                  value: _ChatAppearanceTab.canvas,
                  label: s.text('画布', 'Canvas'),
                ),
                NyxSegment(
                  value: _ChatAppearanceTab.bubble,
                  label: s.text('气泡', 'Bubble'),
                ),
                NyxSegment(
                  value: _ChatAppearanceTab.typography,
                  label: s.text('字体', 'Typography'),
                ),
              ],
              selected: _tab,
              onChanged: (next) => setState(() => _tab = next),
            ),
          ],
        ),
        children: [...bodyItems, ?widget.saveStatus],
      ),
    );
  }

  List<Widget> _buildThemeTab(BuildContext context) {
    final s = NyxStrings.of(context);
    return [
      AppearanceControlPanel(
        children: [
          AppearanceSectionHeading(s.text('主题', 'Theme')),
          AppearanceThemeGrid(
            onSelect: widget.enabled
                ? (theme) => _update(
                    ChatAppearanceAdapter.selectPreset(
                      widget.overrides,
                      widget.defaults,
                      theme,
                      MediaQuery.platformBrightnessOf(context),
                    ),
                  )
                : null,
          ),
        ],
      ),
      AppearanceControlPanel(
        children: [
          AppearanceSectionHeading(
            s.text('阅读排版', 'Reading layout'),
            trailing: AppearanceResetButton(
              tooltip: s.text('恢复全局排版', 'Reset to global layout'),
              onPressed: widget.enabled && widget.overrides?.layout != null
                  ? () => widget.onChanged(
                      widget.overrides!.reset(ChatAppearanceField.layout),
                    )
                  : null,
            ),
          ),
          ReadingLayoutSelector(
            compact: false,
            galgameDisabledReason: widget.galgameDisabledReason,
            onChanged: widget.enabled
                ? (layout) {
                    if (layout == NyxLayoutMode.galgame &&
                        widget.galgameDisabledReason?.trim().isNotEmpty ==
                            true) {
                      return;
                    }
                    _update(
                      ChatAppearanceAdapter.setLayout(widget.overrides, layout),
                    );
                  }
                : null,
          ),
        ],
      ),
    ];
  }

  List<Widget> _buildCanvasTab() => [
    BackgroundImageControls(
      session: true,
      selection: widget.overrides?.backgroundImage,
      onChanged: widget.onBackgroundChanged,
      enabled: widget.enabled,
    ),
    CanvasControlPanel(
      onBackgroundChanged: (value) => _update(_base.copyWith(background: value)),
      onDimChanged: (value) => _update(_base.copyWith(backgroundDim: value)),
      onBlurChanged: (value) => _update(_base.copyWith(backgroundBlur: value)),
    ),
  ];

  List<Widget> _buildBubbleTab(BuildContext context) {
    final s = NyxStrings.of(context);
    final overrides = widget.overrides;
    final enabled = widget.enabled;
    final hasCustomBubble =
        overrides != null &&
        (overrides.bubbleRadius != null ||
            overrides.bubbleBlur != null ||
            overrides.bubbleMaxWidth != null ||
            overrides.messageSpacing != null ||
            overrides.bubbleAlignment != null ||
            overrides.showAvatar != null ||
            overrides.showName != null);
    return [
      AppearanceControlPanel(
        children: [
          AppearanceSectionHeading(
            s.text('气泡排版', 'Bubble layout'),
            trailing: AppearanceResetButton(
              tooltip: s.text('恢复全局气泡设置', 'Reset to global bubble settings'),
              onPressed: enabled && hasCustomBubble
                  ? () {
                      var next = overrides;
                      for (final field in const [
                        ChatAppearanceField.bubbleRadius,
                        ChatAppearanceField.bubbleBlur,
                        ChatAppearanceField.bubbleMaxWidth,
                        ChatAppearanceField.messageSpacing,
                        ChatAppearanceField.bubbleAlignment,
                        ChatAppearanceField.showAvatar,
                        ChatAppearanceField.showName,
                      ]) {
                        next = next.reset(field);
                      }
                      widget.onChanged(next);
                    }
                  : null,
            ),
          ),
          BubbleStyleControls(
            onRadiusChanged: (v) => _update(_base.copyWith(bubbleRadius: v)),
            onBlurChanged: (v) => _update(_base.copyWith(bubbleBlur: v)),
            onMaxWidthChanged: (v) =>
                _update(_base.copyWith(bubbleMaxWidth: v)),
            onSpacingChanged: (v) => _update(_base.copyWith(messageSpacing: v)),
            onAlignmentChanged: (v) =>
                _update(_base.copyWith(bubbleAlignment: v)),
            onShowAvatarChanged: (v) => _update(_base.copyWith(showAvatar: v)),
            onShowNameChanged: (v) => _update(_base.copyWith(showName: v)),
          ),
        ],
      ),
      AppearanceControlPanel(
        children: [
          ComposerAppearanceControls(
            composerStyle: context.nyx.composerStyle,
            glassDegradeOnLowPerf: context.nyx.glassDegradeOnLowPerf,
            onComposerStyleChanged: enabled
                ? (value) => _update(_base.copyWith(composerStyle: value))
                : null,
            onGlassDegradeChanged: enabled
                ? (value) =>
                      _update(_base.copyWith(glassDegradeOnLowPerf: value))
                : null,
          ),
          if (overrides?.composerStyle != null ||
              overrides?.glassDegradeOnLowPerf != null)
            Wrap(
              spacing: 8,
              children: [
                if (overrides?.composerStyle != null)
                  TextButton(
                    onPressed: enabled
                        ? () => widget.onChanged(
                            overrides!.reset(ChatAppearanceField.composerStyle),
                          )
                        : null,
                    child: Text(
                      s.text('恢复全局输入区样式', 'Reset composer style'),
                    ),
                  ),
                if (overrides?.glassDegradeOnLowPerf != null)
                  TextButton(
                    onPressed: enabled
                        ? () => widget.onChanged(
                            overrides!.reset(
                              ChatAppearanceField.glassDegradeOnLowPerf,
                            ),
                          )
                        : null,
                    child: Text(
                      s.text('恢复全局材质降级设置', 'Reset glass fallback'),
                    ),
                  ),
              ],
            ),
        ],
      ),
    ];
  }

  List<Widget> _buildTypographyTab(BuildContext context) {
    final s = NyxStrings.of(context);
    final overrides = widget.overrides;
    final enabled = widget.enabled;
    return [
      AppearanceControlPanel(
        children: [
          ReadingFontSelector(
            selected: context.nyx.readingFont,
            onChanged: enabled
                ? (v) => _update(_base.copyWith(readingFont: v))
                : null,
          ),
          AppearanceSlider(
            label: s.text('正文字号', 'Font size'),
            value: context.nyx.readingSize.clamp(
              nyxMinReadingSize,
              nyxMaxReadingSize,
            ),
            min: nyxMinReadingSize,
            max: nyxMaxReadingSize,
            divisions:
                ((nyxMaxReadingSize - nyxMinReadingSize) / nyxReadingSizeStep)
                    .round(),
            formatValue: (value) => s.text(
              '${value.toStringAsFixed(1)} 像素',
              '${value.toStringAsFixed(1)} px',
            ),
            onChanged: (value) =>
                _update(ChatAppearanceAdapter.setReadingSize(overrides, value)),
          ),
          AppearanceSlider(
            label: s.text('正文行高', 'Line height'),
            value: context.nyx.lineHeight ?? 1.68,
            min: 1.35,
            max: 2.1,
            formatValue: (v) => v.toStringAsFixed(2),
            onChanged: (v) => _update(_base.copyWith(lineHeight: v)),
          ),
          if (overrides?.lineHeight != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: enabled
                    ? () => widget.onChanged(
                        overrides!.reset(ChatAppearanceField.lineHeight),
                      )
                    : null,
                child: Text(s.text('恢复全局行高', 'Reset line height')),
              ),
            ),
        ],
      ),
    ];
  }
}
