// 展示首次使用引导，提供选角、模型配置与进入应用的操作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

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
        final s = NyxStrings.of(context);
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
                        child: Text(s.text('跳过引导', 'Skip')),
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
                    title: s.text('选择角色', 'Choose a Character'),
                    summary: selected == null
                        ? s.text(
                            '导入角色卡，或从角色库中选择。',
                            'Import a character card or pick one from the library.',
                          )
                        : s.text('已选择 ${selected.name}', 'Selected ${selected.name}'),
                    configured: selected != null,
                    actions: [
                      OutlinedButton(
                        key: importKey,
                        onPressed: enabled ? onImport : null,
                        child: Text(s.text('导入角色', 'Import Character')),
                      ),
                      OutlinedButton(
                        key: browseKey,
                        onPressed: enabled ? onBrowse : null,
                        child: Text(s.text('浏览角色', 'Browse Characters')),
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
                    title: s.text('连接模型', 'Connect a Model'),
                    summary: viewModel.modelLoading
                        ? s.text('正在读取模型配置…', 'Loading model configuration...')
                        : viewModel.modelLoadFailed
                        ? s.text(
                            '无法读取模型配置，打开配置页重试。',
                            'Could not load model configuration. Open settings to retry.',
                          )
                        : model == null
                        ? s.text(
                            '填写连接地址、API Key 和模型，也可以稍后设置。',
                            'Enter the endpoint, API key, and model, or configure it later.',
                          )
                        : s.text('已配置 $model', 'Configured $model'),
                    configured: model != null &&
                        !viewModel.modelLoading &&
                        !viewModel.modelLoadFailed,
                    actions: [
                      OutlinedButton(
                        key: modelKey,
                        onPressed: enabled ? onConfigureModel : null,
                        child: Text(
                          model == null
                              ? s.text('配置模型', 'Configure Model')
                              : s.text('修改模型配置', 'Edit Model Setup'),
                        ),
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
                        NyxStatusBanner(message: _localizeError(s, error)),
                        const SizedBox(height: 12),
                      ],
                      FilledButton(
                        key: continueKey,
                        onPressed: enabled ? viewModel.complete : null,
                        child: Text(
                          enabled
                              ? s.text('进入 Nyx', 'Enter Nyx')
                              : s.text('正在处理…', 'Working...'),
                        ),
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

  String _localizeError(NyxStrings s, String error) => switch (error) {
    '无法读取引导状态。完成设置后可重新尝试进入 Nyx。' => s.text(
      error,
      'Could not read onboarding state. Finish setup and try entering Nyx again.',
    ),
    '角色已移除或不可用，请重新选择。' => s.text(
      error,
      'This character was removed or is unavailable. Please choose another.',
    ),
    '无法读取角色，请重新选择后重试。' => s.text(
      error,
      'Could not load the character. Please choose again and retry.',
    ),
    '无法打开设置。请重试，已有角色和模型配置不会被删除。' => s.text(
      error,
      'Could not open setup. Please retry; existing characters and model settings will not be deleted.',
    ),
    '无法保存引导状态。请重试，已有角色和模型配置不会被删除。' => s.text(
      error,
      'Could not save onboarding state. Please retry; existing characters and model settings will not be deleted.',
    ),
    _ => error,
  };
}
