// 工坊与会话共用的受控气泡设置，只回传用户明确选择。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
    final s = NyxStrings.of(context);
    final value = context.nyx;
    String pixels(double v) => s.text('${v.round()} 像素', '${v.round()} px');
    String maxWidthLabel(double v) => v >= maxBubbleMaxWidth
        ? s.text('自适应屏宽', 'Auto fit')
        : pixels(v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        AppearanceSectionHeading(s.text('气泡对齐', 'Bubble Alignment')),
        NyxSegmentedControl<BubbleAlignment>(
          segments: [
            for (final alignment in BubbleAlignment.values)
              NyxSegment(
                value: alignment,
                label: switch (alignment) {
                  BubbleAlignment.bySpeaker => s.text('按发言方', 'By Speaker'),
                  BubbleAlignment.start => s.text('靠左对齐', 'Left'),
                  BubbleAlignment.end => s.text('靠右对齐', 'Right'),
                },
              ),
          ],
          selected: value.bubbleAlignment,
          onChanged: onAlignmentChanged,
        ),
        AppearanceSlider(
          label: s.text('气泡圆角', 'Bubble Radius'),
          value: value.bubbleRadius,
          min: 4,
          max: 26,
          divisions: 22,
          formatValue: pixels,
          onChanged: onRadiusChanged,
        ),
        AppearanceSlider(
          label: s.text('毛玻璃模糊度', 'Glass Blur'),
          value: value.bubbleBlur,
          min: 0,
          max: 24,
          divisions: 24,
          formatValue: pixels,
          onChanged: onBlurChanged,
        ),
        AppearanceSlider(
          label: s.text('气泡最大宽度', 'Max Bubble Width'),
          value: value.bubbleMaxWidth.clamp(
            minBubbleMaxWidth,
            maxBubbleMaxWidth,
          ),
          min: minBubbleMaxWidth,
          max: maxBubbleMaxWidth,
          divisions: 52,
          formatValue: maxWidthLabel,
          onChanged: onMaxWidthChanged,
        ),
        AppearanceSlider(
          label: s.text('消息间距', 'Message Spacing'),
          value: value.messageSpacing,
          min: 0,
          max: 32,
          divisions: 32,
          formatValue: pixels,
          onChanged: onSpacingChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.text('显示头像', 'Show Avatar')),
          value: value.showAvatar,
          onChanged: onShowAvatarChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.text('显示名字', 'Show Name')),
          value: value.showName,
          onChanged: onShowNameChanged,
        ),
      ],
    );
  }
}
