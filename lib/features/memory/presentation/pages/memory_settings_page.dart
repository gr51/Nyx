// 组装长期记忆设置预览，维护页面内开关与上下文预算而不启动记忆处理。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/memory/presentation/widgets/context_budget_section.dart';
import 'package:nyx/features/memory/presentation/widgets/long_term_memory_section.dart';

/// Local-only settings preview; no memory pipeline is started here.
class MemorySettingsPage extends StatefulWidget {
  const MemorySettingsPage({super.key});

  @override
  State<MemorySettingsPage> createState() => _MemorySettingsPageState();
}

class _MemorySettingsPageState extends State<MemorySettingsPage> {
  bool _ltmPreview = false;
  int _shortContextTokens = 8192;

  @override
  Widget build(BuildContext context) {
    return NyxPageScaffold(
      title: '长期记忆',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          LongTermMemorySection(
            enabled: _ltmPreview,
            onChanged: (value) => setState(() => _ltmPreview = value),
          ),
          const SizedBox(height: 16),
          ContextBudgetSection(
            tokens: _shortContextTokens,
            onChanged: (value) => setState(() => _shortContextTokens = value),
          ),
          const SizedBox(height: 16),
          Text(
            '本地预览：仅改变本页显示，不启动记忆管道，不保存，也不写入本地。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
