// 统一展示引导步骤编号、配置摘要、完成状态与操作按钮。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

/// Two actual setup steps share geometry without becoming a grid of cards.
class OnboardingStep extends StatelessWidget {
  const OnboardingStep({
    super.key,
    required this.number,
    required this.title,
    required this.summary,
    required this.actions,
    this.configured = false,
  });

  final int number;
  final String title;
  final String summary;
  final List<Widget> actions;
  final bool configured;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Container(
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: const EdgeInsets.all(6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: nyx.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
            ),
            child: configured
                ? Icon(Icons.check_rounded, size: 18, color: nyx.text)
                : Text('$number', style: theme.textTheme.labelLarge),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: theme.textTheme.titleMedium),
              ),
              const SizedBox(height: 4),
              Text(summary, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ),
        ),
      ],
    );
  }
}
