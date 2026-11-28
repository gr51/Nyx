// 展示首次使用引导，提供选角、模型配置与进入应用的操作。
import 'package:material_ui/material_ui.dart';

import '../view_models/onboarding_view_model.dart';
import '../widgets/onboarding_intro.dart';
import '../widgets/onboarding_step.dart';

/// A scrollable first-use entry, not another splash or a model signup wall.
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({
    super.key,
    required this.viewModel,
    required this.onImport,
    required this.onBrowse,
    required this.onConfigureModel,
  });

  static const importKey = ValueKey('onboarding-import');
  static const browseKey = ValueKey('onboarding-browse');
  static const modelKey = ValueKey('onboarding-model');
  static const continueKey = ValueKey('onboarding-continue');
  static const skipKey = ValueKey('onboarding-skip');

  final OnboardingViewModel viewModel;
  final VoidCallback onImport;
  final VoidCallback onBrowse;
  final VoidCallback onConfigureModel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        if (viewModel.phase != OnboardingPhase.welcome) {
          return const SizedBox.expand();
        }
        final theme = Theme.of(context);
        final enabled = !viewModel.busy;
        final selected = viewModel.selectedCharacter;
        final model = viewModel.modelId;
        return SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 8, 12, 16),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Nyx', style: theme.textTheme.titleLarge),
                      ),
                      TextButton(
                        key: skipKey,
                        onPressed: enabled ? viewModel.complete : null,
                        child: const Text('跳过引导'),
                      ),
                    ],
                  ),
                ),
              ),
              const SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: 24),
                sliver: SliverToBoxAdapter(child: OnboardingIntro()),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
                sliver: SliverToBoxAdapter(
                  child: OnboardingStep(
                    number: 1,
                    title: '选择角色',
                    summary: selected == null
                        ? '导入自己的角色卡，或先浏览内置与已导入角色。'
                        : '已选择 ${selected.name}',
                    configured: selected != null,
                    actions: [
                      OutlinedButton(
                        key: importKey,
                        onPressed: enabled ? onImport : null,
                        child: const Text('导入角色卡'),
                      ),
                      TextButton(
                        key: browseKey,
                        onPressed: enabled ? onBrowse : null,
                        child: const Text('浏览角色'),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
                sliver: SliverToBoxAdapter(
                  child: OnboardingStep(
                    number: 2,
                    title: '连接模型',
                    summary: viewModel.modelLoading
                        ? '正在读取模型配置…'
                        : viewModel.modelLoadFailed
                        ? '无法读取模型配置，打开配置页重试。'
                        : model == null
                        ? '填写连接地址、API Key 和模型，也可以稍后设置。'
                        : '已配置 $model',
                    configured: model != null &&
                        !viewModel.modelLoading &&
                        !viewModel.modelLoadFailed,
                    actions: [
                      OutlinedButton(
                        key: modelKey,
                        onPressed: enabled ? onConfigureModel : null,
                        child: Text(model == null ? '配置模型' : '修改模型配置'),
                      ),
                    ],
                  ),
                ),
              ),
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (viewModel.error case final error?) ...[
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            error,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      FilledButton(
                        key: continueKey,
                        onPressed: enabled ? viewModel.complete : null,
                        child: Text(enabled ? '进入 Nyx' : '正在处理…'),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '配置模型并选择角色后即可对话。',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
