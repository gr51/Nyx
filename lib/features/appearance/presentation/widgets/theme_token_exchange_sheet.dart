// 提供原生主题令牌导出与导入弹窗，隔离会话数据并校验配置格式。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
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
    ));
    return ThemeTokenExchange.encode(tokens);
  }

  Future<void> _copyExport() async {
    await Clipboard.setData(ClipboardData(text: _exportJson()));
    if (!mounted) return;
    showNyxNotice(context, '已复制主题令牌 JSON');
  }

  void _importTokens() {
    final raw = _inputController.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = '请先粘贴主题令牌 JSON');
      return;
    }
    try {
      final tokens = ThemeTokenExchange.decode(raw);
      widget.onApplyTokens(tokens);
      Navigator.of(context).pop();
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = '主题配置格式无效');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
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
              Text('主题令牌导入与导出', style: theme.textTheme.titleLarge),
              Text(
                '仅包含主题色彩、字体、排版、材质降级和输入区样式，不包含会话或角色数据。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              OutlinedButton.icon(
                onPressed: _copyExport,
                icon: const Icon(Icons.copy_all_rounded, size: 18),
                label: const Text('复制当前主题 JSON'),
              ),
              TextField(
                controller: _inputController,
                maxLines: 5,
                minLines: 3,
                decoration: InputDecoration(
                  labelText: '粘贴主题令牌 JSON',
                  hintText: '{"schema":"nyx.theme.tokens","version":1,...}',
                  errorText: _error,
                ),
              ),
              FilledButton(
                onPressed: _importTokens,
                child: const Text('导入并应用主题'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
