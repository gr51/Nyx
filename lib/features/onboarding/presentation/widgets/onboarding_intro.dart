// 展示首次引导的应用标识、欢迎标题与设置说明。
import 'package:material_ui/material_ui.dart';

class OnboardingIntro extends StatelessWidget {
  const OnboardingIntro({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Align(
          alignment: Alignment.center,
          child: ExcludeSemantics(
            child: ClipOval(
              child: Image(
                image: AssetImage('assets/brand/nyx_static_icon.png'),
                width: 124,
                height: 124,
                fit: BoxFit.cover,
              ),
            ),
          ),
        ),
        const SizedBox(height: 28),
        Semantics(
          header: true,
          child: Text('欢迎来到 Nyx', style: theme.textTheme.headlineMedium),
        ),
        const SizedBox(height: 8),
        Text(
          '选一位角色，连接你使用的模型。',
          style: theme.textTheme.bodyMedium,
        ),
      ],
    );
  }
}
