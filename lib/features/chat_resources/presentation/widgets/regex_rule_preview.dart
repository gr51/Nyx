// 正则规则的试用区：在一段示例文本上随输入显示规则改写后的样子。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';
import 'package:nyx/domain/models/macro_context.dart';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/services/regex_matcher.dart';
import '../../domain/services/regex_rewriter.dart';
import 'option_field.dart';
import 'regex_labels.dart';
import 'regex_rule_draft.dart';

enum _RegexPreviewMode { normal, edit }

/// Tries the rule being written in the selected execution context.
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
  late final MacroContext _macros = _previewMacros(NyxStrings.of(context));

  MacroContext _previewMacros(NyxStrings strings) => MacroContext(
    charName: strings.text('角色', 'Character'),
    userName: strings.text('用户', 'User'),
  );

  final _sample = TextEditingController();
  final _depth = TextEditingController(text: '0');
  late final Listenable _inputs = Listenable.merge([
    widget.draft.changes,
    _sample,
    _depth,
  ]);
  Timer? _resting;
  var _attempt = 0;
  var _mode = _RegexPreviewMode.normal;
  late var _stage = switch (widget.draft.initial.scope) {
    RegexScope.message => RegexStage.message,
    RegexScope.display || RegexScope.displayAndPrompt => RegexStage.display,
    RegexScope.prompt => RegexStage.prompt,
  };
  late RegexPlacement _placement =
      widget.draft.initial.placements.firstOrNull ??
      RegexPlacement.aiOutput;

  /// What the last attempt came to; null while there is nothing to try.
  ({String text, bool failed})? _outcome;
  var _retryable = false;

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
    _depth.dispose();
    super.dispose();
  }

  void _schedule() {
    _attempt++;
    _resting?.cancel();
    setState(() {
      _outcome = null;
      _retryable = false;
    });
    _resting = Timer(RegexRulePreview.pause, _try);
  }

  void _retry() {
    _resting?.cancel();
    setState(() {
      _outcome = null;
      _retryable = false;
    });
    unawaited(_try());
  }

  void _chooseMode(_RegexPreviewMode value) {
    setState(() => _mode = value);
    _schedule();
  }

  Future<void> _try() async {
    final attempt = ++_attempt;
    final sample = _sample.text;
    final rule = widget.draft.value;
    final isEdit = _mode == _RegexPreviewMode.edit;
    final stage = isEdit ? RegexStage.message : _stage;
    final depth = isEdit ? null : int.tryParse(_depth.text);
    final s = mounted ? NyxStrings.of(context) : null;
    ({String text, bool failed})? outcome;
    var retryable = false;
    if (sample.isNotEmpty && rule.pattern.isNotEmpty) {
      if (!isEdit &&
          (depth == null ||
              depth < 0 ||
              depth > ResourceCatalogLimits.regexDepth)) {
        outcome = (
          text: s?.text('请填写有效的预览深度', 'Please enter a valid preview depth') ?? '请填写有效的预览深度',
          failed: true,
        );
      } else if (!regexRuleApplies(
        rule,
        stage: stage,
        placement: _placement,
        depth: depth,
        isEdit: isEdit,
      )) {
        outcome = (
          text: s?.text('此规则不适用于当前预览条件', 'Rule does not apply to current preview conditions') ??
              '此规则不适用于当前预览条件',
          failed: true,
        );
      } else {
        try {
          final result = await RegexRewriter(widget.matcher).rewriteOne(
            sample,
            [rule],
            stage: stage,
            placement: _placement,
            depth: depth,
            isEdit: isEdit,
            macros: _macros,
          );
          outcome = result == sample
              ? (
                  text: s?.text('文本未发生变化', 'No changes') ?? '文本未发生变化',
                  failed: true,
                )
              : (
                  text: result.isEmpty
                      ? (s?.text('（空文本）', '(empty)') ?? '（空文本）')
                      : result,
                  failed: false,
                );
        } on RegexFailure catch (failure) {
          outcome = (
            text: switch (failure.kind) {
              RegexFailureKind.invalid => switch (failure.patternProblem) {
                final problem? => regexPatternProblemMessage(problem, s),
                null => s?.text('不是有效的正则表达式', 'Invalid regular expression') ??
                    '不是有效的正则表达式',
              },
              RegexFailureKind.timeout =>
                s?.text('匹配超时或暂不可用，请重试或简化查找式', 'Match timed out or unavailable; retry or simplify the pattern') ??
                    '匹配超时或暂不可用，请重试或简化查找式',
              RegexFailureKind.tooLarge =>
                s?.text('结果过长，请缩短示例文本或替换内容', 'Result too long; shorten the sample text or replacement') ??
                    '结果过长，请缩短示例文本或替换内容',
            },
            failed: true,
          );
          retryable = failure.kind == RegexFailureKind.timeout;
        } catch (_) {
          outcome = (
            text: s?.text('预览执行失败，请重试', 'Preview failed, please retry') ?? '预览执行失败，请重试',
            failed: true,
          );
          retryable = true;
        }
      }
    }
    // 仅发布当前输入的最新结果，执行失败不沿用上一次的预览。
    if (!mounted || attempt != _attempt) return;
    setState(() {
      _outcome = outcome;
      _retryable = retryable;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final outcome = _outcome;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(s.text('试一试', 'Try It'), style: theme.textTheme.titleSmall),
        const SizedBox(height: 12),
        NyxSegmentedControl<_RegexPreviewMode>(
          key: const Key('regex-preview-mode'),
          segments: [
            NyxSegment(value: _RegexPreviewMode.normal, label: s.text('正常运行', 'Normal')),
            NyxSegment(value: _RegexPreviewMode.edit, label: s.text('手动编辑', 'On Edit')),
          ],
          selected: _mode,
          onChanged: (value) {
            if (value == _RegexPreviewMode.edit &&
                _placement == RegexPlacement.worldInfo) {
              setState(() => _placement = RegexPlacement.aiOutput);
            }
            _chooseMode(value);
          },
        ),
        if (_mode == _RegexPreviewMode.normal) ...[
          const SizedBox(height: 12),
          NyxSegmentedControl<RegexStage>(
            key: const Key('regex-preview-stage'),
            segments: [
              NyxSegment(value: RegexStage.message, label: s.text('消息', 'Message')),
              NyxSegment(value: RegexStage.display, label: s.text('显示', 'Display')),
              NyxSegment(value: RegexStage.prompt, label: s.text('发送', 'Prompt')),
            ],
            selected: _stage,
            onChanged: (value) {
              setState(() => _stage = value);
              _schedule();
            },
          ),
        ],
        const SizedBox(height: 12),
        OptionField<RegexPlacement>(
          key: const Key('regex-preview-placement'),
          label: s.text('消息身份', 'Message Role'),
          value: _placement,
          options: [
            for (final option in regexPlacementOptionsFor(s))
              if (_mode != _RegexPreviewMode.edit ||
                  option.$1 != RegexPlacement.worldInfo)
                option,
          ],
          onChanged: (value) {
            setState(() => _placement = value);
            _schedule();
          },
        ),
        if (_mode == _RegexPreviewMode.normal) ...[
          const SizedBox(height: 12),
          Form(
            child: PromptNumberField(
              key: const Key('regex-preview-depth'),
              controller: _depth,
              max: ResourceCatalogLimits.regexDepth,
              label: s.text('预览深度', 'Preview Depth'),
              helper: null,
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          key: const Key('regex-sample'),
          controller: _sample,
          minLines: 2,
          maxLines: 6,
          maxLength: ResourceCatalogLimits.sample,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(
            labelText: s.text('示例文本', 'Sample Text'),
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
                    label: outcome.failed ? null : s.text('改写结果', 'Rewritten Result'),
                    child: outcome.failed
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                outcome.text,
                                key: const Key('regex-preview-note'),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              if (_retryable)
                                TextButton(
                                  key: const Key('regex-preview-retry'),
                                  onPressed: _retry,
                                  child: Text(s.retry),
                                ),
                            ],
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
