// 正则规则的试用区：在一段示例文本上随输入显示规则改写后的样子。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/domain/models/macro_context.dart';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/services/regex_matcher.dart';
import '../../domain/services/regex_rewriter.dart';
import 'regex_rule_draft.dart';

/// Tries the rule being written on a sample, whatever it is set to act on.
class RegexRulePreview extends StatefulWidget {
  const RegexRulePreview({
    super.key,
    required this.draft,
    required this.matcher,
  });

  final RegexRuleDraft draft;
  final RegexMatcher matcher;

  /// How long typing rests before the sample is tried again.
  static const pause = Duration(milliseconds: 300);

  @override
  State<RegexRulePreview> createState() => _RegexRulePreviewState();
}

class _RegexRulePreviewState extends State<RegexRulePreview> {
  /// Stand-ins for the names a conversation would supply.
  static final _macros = MacroContext(charName: '角色', userName: '用户');

  final _sample = TextEditingController();
  late final Listenable _inputs = Listenable.merge([
    widget.draft.changes,
    _sample,
  ]);
  Timer? _resting;
  var _attempt = 0;

  /// What the last attempt came to; null while there is nothing to try.
  ({String text, bool failed})? _outcome;

  @override
  void initState() {
    super.initState();
    _inputs.addListener(_schedule);
  }

  @override
  void dispose() {
    _inputs.removeListener(_schedule);
    _resting?.cancel();
    _sample.dispose();
    super.dispose();
  }

  void _schedule() {
    _resting?.cancel();
    _resting = Timer(RegexRulePreview.pause, _try);
  }

  Future<void> _try() async {
    final attempt = ++_attempt;
    final sample = _sample.text;
    final rule = widget.draft.value;
    ({String text, bool failed})? outcome;
    if (sample.isNotEmpty && rule.pattern.isNotEmpty) {
      try {
        final result = await RegexRewriter(widget.matcher).rewriteOne(
          sample,
          [
            rule.copyWith(
              enabled: true,
              placements: const [RegexPlacement.aiOutput],
              scope: RegexScope.message,
            ),
          ],
          stage: RegexStage.message,
          placement: RegexPlacement.aiOutput,
          macros: _macros,
        );
        outcome = result == sample
            ? (text: '示例中没有匹配', failed: true)
            : (text: result.isEmpty ? '（空文本）' : result, failed: false);
      } on RegexFailure catch (failure) {
        outcome = (
          text: switch (failure.kind) {
            RegexFailureKind.invalid => '不是有效的正则表达式',
            RegexFailureKind.timeout => '匹配超时，查找式可能过于复杂',
            RegexFailureKind.tooLarge => '结果过长',
          },
          failed: true,
        );
      }
    }
    // Only the latest attempt speaks for what is typed now.
    if (!mounted || attempt != _attempt) return;
    setState(() => _outcome = outcome);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final outcome = _outcome;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('试一试', style: theme.textTheme.titleSmall),
        const SizedBox(height: 12),
        TextField(
          key: const Key('regex-sample'),
          controller: _sample,
          minLines: 2,
          maxLines: 6,
          maxLength: ResourceCatalogLimits.sample,
          keyboardType: TextInputType.multiline,
          decoration: const InputDecoration(
            labelText: '示例文本',
            alignLabelWithHint: true,
            counterText: '',
          ),
        ),
        AnimatedSize(
          duration: NyxMotion.duration(context, NyxMotion.medium),
          curve: NyxMotion.curve,
          alignment: Alignment.topCenter,
          child: outcome == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    label: outcome.failed ? null : '改写结果',
                    child: outcome.failed
                        ? Text(
                            outcome.text,
                            key: const Key('regex-preview-note'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          )
                        : DecoratedBox(
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: SelectableText(
                                outcome.text,
                                key: const Key('regex-preview-result'),
                              ),
                            ),
                          ),
                  ),
                ),
        ),
      ],
    );
  }
}
