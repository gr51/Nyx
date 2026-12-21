// 提供原生主题令牌导出与导入弹窗，隔离会话数据并校验配置格式。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import '../../domain/models/appearance_defaults.dart';
import '../../domain/services/theme_token_exchange.dart';

class ThemeTokenExchangeSheet extends StatefulWidget {
  const ThemeTokenExchangeSheet({
    super.key,
    required this.currentDefaults,
    required this.onApplyTokens,
    this.composer = defaultComposerAppearance,
  });

  final AppearanceDefaults currentDefaults;
  final ValueChanged<NyxThemeTokens> onApplyTokens;
  final ComposerAppearance composer;

  @override
  State<ThemeTokenExchangeSheet> createState() =>
      _ThemeTokenExchangeSheetState();
}

class _ThemeTokenExchangeSheetState extends State<ThemeTokenExchangeSheet> {
  final _inputController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  String _exportJson() {
    final tokens = NyxThemeTokens.fromAppearanceSettings((
      defaults: widget.currentDefaults,
      composer: widget.composer,
      sendKey: defaultChatSendKey,
      immersiveMode: defaultImmersiveMode,
      confirmations: defaultChatConfirmations,
      smoothPriority: defaultSmoothPriority,
      characterExpressions: defaultCharacterExpressions,
    ));
    return ThemeTokenExchange.encode(tokens);
  }

  Future<void> _copyExport() async {
    await Clipboard.setData(ClipboardData(text: _exportJson()));
    if (!mounted) return;
    showNyxNotice(
      context,
      NyxStrings.tr(context, '已复制外观配置', 'Theme settings copied'),
    );
  }

  void _importTokens() {
    final raw = _inputController.text.trim();
    if (raw.isEmpty) {
      setState(
        () => _error = NyxStrings.tr(
          context,
          '请先粘贴外观配置',
          'Paste theme settings first',
        ),
      );
      return;
    }
    try {
      final tokens = ThemeTokenExchange.decode(raw);
      widget.onApplyTokens(tokens);
      Navigator.of(context).pop();
    } catch (_) {
      // 解析错误含内部字段名，统一给出可操作的原因。
      setState(
        () => _error = NyxStrings.tr(
          context,
          '无法识别这段配置，请粘贴完整的导出内容',
          'Unrecognized config. Please paste the full exported JSON',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          8,
          20,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text(
                s.text('外观备份', 'Theme Backup'),
                style: theme.textTheme.titleLarge,
              ),
              Text(
                s.text(
                  '只包含配色、字体、排版和输入区样式，不包含对话或角色数据。',
                  'Includes colors, fonts, layout, and composer style only. Excludes chats and character data.',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              OutlinedButton.icon(
                onPressed: _copyExport,
                icon: const Icon(Icons.copy_all_rounded, size: 18),
                label: Text(s.text('复制当前配置', 'Copy Current Config')),
              ),
              TextField(
                controller: _inputController,
                maxLines: 5,
                minLines: 3,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: InputDecoration(
                  labelText: s.text('粘贴外观配置', 'Paste Theme Config'),
                  hintText: '{"schema":"nyx.theme.tokens","version":1,...}',
                  errorText: _error,
                  errorMaxLines: 3,
                ),
              ),
              FilledButton(
                onPressed: _importTokens,
                child: Text(s.text('导入并应用', 'Import & Apply')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
