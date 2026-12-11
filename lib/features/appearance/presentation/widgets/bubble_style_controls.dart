// 工坊与会话共用的受控气泡设置，只回传用户明确选择。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

import '../../domain/models/appearance_defaults.dart';
import 'appearance_controls.dart';

class BubbleStyleControls extends StatelessWidget {
  const BubbleStyleControls({
    super.key,
    required this.onRadiusChanged,
    required this.onBlurChanged,
    required this.onMaxWidthChanged,
    required this.onSpacingChanged,
    required this.onAlignmentChanged,
    required this.onShowAvatarChanged,
    required this.onShowNameChanged,
  });
  final ValueChanged<double> onRadiusChanged;
  final ValueChanged<double> onBlurChanged;
  final ValueChanged<double> onMaxWidthChanged;
  final ValueChanged<double> onSpacingChanged;
  final ValueChanged<BubbleAlignment> onAlignmentChanged;
  final ValueChanged<bool> onShowAvatarChanged;
  final ValueChanged<bool> onShowNameChanged;
  @override
  Widget build(BuildContext context) {
    final value = context.nyx;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        const AppearanceSectionHeading('气泡对齐'),
        NyxSegmentedControl<BubbleAlignment>(
          segments: [
            for (final alignment in BubbleAlignment.values)
              NyxSegment(
                value: alignment,
                label: switch (alignment) {
                  BubbleAlignment.bySpeaker => '按发言方',
                  BubbleAlignment.start => '靠起始侧',
                  BubbleAlignment.end => '靠结束侧',
                },
              ),
          ],
          selected: value.bubbleAlignment,
          onChanged: onAlignmentChanged,
        ),
        AppearanceSlider(
          label: '气泡圆角',
          value: value.bubbleRadius,
          min: 4,
          max: 26,
          divisions: 22,
          formatValue: _pixels,
          onChanged: onRadiusChanged,
        ),
        AppearanceSlider(
          label: '毛玻璃模糊度',
          value: value.bubbleBlur,
          min: 0,
          max: 24,
          divisions: 24,
          formatValue: _pixels,
          onChanged: onBlurChanged,
        ),
        AppearanceSlider(
          label: '气泡最大宽度',
          value: value.bubbleMaxWidth.clamp(
            minBubbleMaxWidth,
            maxBubbleMaxWidth,
          ),
          min: minBubbleMaxWidth,
          max: maxBubbleMaxWidth,
          divisions: 52,
          formatValue: _maxWidthLabel,
          onChanged: onMaxWidthChanged,
        ),
        AppearanceSlider(
          label: '消息间距',
          value: value.messageSpacing,
          min: 0,
          max: 32,
          divisions: 32,
          formatValue: _pixels,
          onChanged: onSpacingChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('显示头像'),
          value: value.showAvatar,
          onChanged: onShowAvatarChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('显示名字'),
          value: value.showName,
          onChanged: onShowNameChanged,
        ),
      ],
    );
  }

  static String _pixels(double value) => '${value.round()} 像素';
  static String _maxWidthLabel(double value) =>
      value >= maxBubbleMaxWidth ? '自适应屏宽' : '${value.round()} 像素';
}
