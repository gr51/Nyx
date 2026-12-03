// 用现有外观控件编辑当前会话的已生效选项，“仅此会话”开关切换会话覆盖与继承全局；由调用方接收并保存覆盖值。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_page_body.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_theme_grid.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/bubble_layout_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/bubble_style_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/canvas_settings_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/reading_font_selector.dart';
import 'package:nyx/features/appearance/presentation/widgets/reading_layout_selector.dart';

import '../../domain/models/chat_appearance_overrides.dart';
import '../widgets/chat_appearance_scope.dart';

class ChatAppearancePage extends StatelessWidget {
  const ChatAppearancePage({
    super.key,
    required this.overrides,
    required this.defaults,
    required this.onChanged,
    this.enabled = true,
    this.onBackgroundChanged,
    this.saveStatus,
  });

  final ChatAppearanceOverrides? overrides;
  final NyxAppearance defaults;
  final ValueChanged<ChatAppearanceOverrides?> onChanged;
  final bool enabled;
  final Future<bool> Function(BackgroundImageSelection?)? onBackgroundChanged;
  final Widget? saveStatus;

  @override
  Widget build(BuildContext context) => ChatAppearanceScope(
    overrides: overrides,
    defaults: defaults,
    child: Builder(builder: _buildPage),
  );

  Widget _buildPage(BuildContext context) {
    final themeControls = AppearanceControlPanel(
      children: [
        const AppearanceSectionHeading('主题'),
        AppearanceThemeGrid(
          onSelect: enabled
              ? (theme) => onChanged(
                  ChatAppearanceAdapter.selectPreset(
                    overrides,
                    defaults,
                    theme,
                    MediaQuery.platformBrightnessOf(context),
                  ),
                )
              : null,
        ),
        const AppearanceSectionHeading('阅读排版'),
        ReadingLayoutSelector(
          compact: false,
          onChanged: enabled
              ? (layout) => onChanged(
                  ChatAppearanceAdapter.setLayout(overrides, layout),
                )
              : null,
        ),
        ReadingFontSelector(
          selected: context.nyx.readingFont,
          onChanged: enabled
              ? (v) => onChanged(
                  (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
                    readingFont: v,
                  ),
                )
              : null,
        ),
        AppearanceSlider(
          label: '正文行高',
          value: context.nyx.lineHeight ?? 1.68,
          min: 1.35,
          max: 2.1,
          formatValue: (v) => v.toStringAsFixed(2),
          onChanged: (v) {
            if (enabled) {
              onChanged(
                (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
                  lineHeight: v,
                ),
              );
            }
          },
        ),
        if (overrides?.lineHeight != null)
          TextButton(
            onPressed: enabled
                ? () => onChanged(
                    overrides!.reset(ChatAppearanceField.lineHeight),
                  )
                : null,
            child: const Text('恢复全局行高'),
          ),
        AppearanceSlider(
          label: '正文字号',
          value: context.nyx.readingSize.clamp(
            nyxMinReadingSize,
            nyxMaxReadingSize,
          ),
          min: nyxMinReadingSize,
          max: nyxMaxReadingSize,
          divisions:
              ((nyxMaxReadingSize - nyxMinReadingSize) / nyxReadingSizeStep)
                  .round(),
          formatValue: (value) => '${value.toStringAsFixed(1)} 像素',
          onChanged: (value) {
            if (enabled) {
              onChanged(ChatAppearanceAdapter.setReadingSize(overrides, value));
            }
          },
        ),
      ],
    );
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        AppearanceControlPanel(
          children: [
            SwitchListTile(
              key: const Key('chat-appearance-session-only'),
              contentPadding: EdgeInsets.zero,
              title: const Text('仅此会话'),
              value: overrides != null,
              // 打开写入空覆盖，关闭交还全局；两者都不改工坊默认值。
              onChanged: enabled
                  ? (value) => onChanged(
                      value ? const ChatAppearanceOverrides.empty() : null,
                    )
                  : null,
            ),
          ],
        ),
        themeControls,
        BackgroundImageControls(
          session: true,
          selection: overrides?.backgroundImage,
          onChanged: onBackgroundChanged,
          enabled: enabled,
        ),
        AppearanceControlPanel(
          children: [
            BubbleStyleControls(
              onRadiusChanged: (v) => onChanged(
                (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
                  bubbleRadius: v,
                ),
              ),
              onBlurChanged: (v) => onChanged(
                (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
                  bubbleBlur: v,
                ),
              ),
              onMaxWidthChanged: (v) => onChanged(
                (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
                  bubbleMaxWidth: v,
                ),
              ),
              onSpacingChanged: (v) => onChanged(
                (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
                  messageSpacing: v,
                ),
              ),
              onAlignmentChanged: (v) => onChanged(
                (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
                  bubbleAlignment: v,
                ),
              ),
              onShowAvatarChanged: (v) => onChanged(
                (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
                  showAvatar: v,
                ),
              ),
              onShowNameChanged: (v) => onChanged(
                (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
                  showName: v,
                ),
              ),
            ),
          ],
        ),
        AppearanceControlPanel(
          children: [
            ComposerAppearanceControls(
              composerStyle: context.nyx.composerStyle,
              glassDegradeOnLowPerf: context.nyx.glassDegradeOnLowPerf,
              onComposerStyleChanged: enabled
                  ? (value) => onChanged(
                      (overrides ?? const ChatAppearanceOverrides.empty())
                          .copyWith(composerStyle: value),
                    )
                  : null,
              onGlassDegradeChanged: enabled
                  ? (value) => onChanged(
                      (overrides ?? const ChatAppearanceOverrides.empty())
                          .copyWith(glassDegradeOnLowPerf: value),
                    )
                  : null,
            ),
            if (overrides?.composerStyle != null)
              TextButton(
                onPressed: enabled
                    ? () => onChanged(
                        overrides!.reset(ChatAppearanceField.composerStyle),
                      )
                    : null,
                child: const Text('恢复全局输入区样式'),
              ),
            if (overrides?.glassDegradeOnLowPerf != null)
              TextButton(
                onPressed: enabled
                    ? () => onChanged(
                        overrides!.reset(
                          ChatAppearanceField.glassDegradeOnLowPerf,
                        ),
                      )
                    : null,
                child: const Text('恢复全局材质降级设置'),
              ),
          ],
        ),
        CanvasControlPanel(
          onBackgroundChanged: (value) => onChanged(
            (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
              background: value,
            ),
          ),
          onDimChanged: (value) => onChanged(
            (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
              backgroundDim: value,
            ),
          ),
          onBlurChanged: (value) => onChanged(
            (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
              backgroundBlur: value,
            ),
          ),
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(title: const Text('会话外观')),
      body: SafeArea(
        top: false,
        child: AppearancePageBody(
          children: [
            if (enabled)
              controls
            else
              Semantics(
                enabled: false,
                child: ExcludeFocus(
                  child: IgnorePointer(
                    child: Opacity(opacity: 0.5, child: controls),
                  ),
                ),
              ),
            ?saveStatus,
            OutlinedButton(
              onPressed: enabled && overrides != null
                  ? () => onChanged(null)
                  : null,
              child: const Text('恢复全局'),
            ),
          ],
        ),
      ),
    );
  }
}
