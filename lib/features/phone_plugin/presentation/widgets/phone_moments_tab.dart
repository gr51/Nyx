// 小手机“动态”应用：朋友圈流，支持发布动态、点赞与发表评论。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';

import '../../domain/models/phone_state.dart';
import '../view_models/phone_view_model.dart';
import 'phone_style.dart';
import 'phone_text_prompt.dart';

class PhoneMomentsTab extends StatelessWidget {
  const PhoneMomentsTab({super.key, required this.model, required this.palette});

  final PhoneViewModel model;
  final PhonePalette palette;

  @override
  Widget build(BuildContext context) {
    final moments = model.state.moments;
    return Stack(
      children: [
        if (moments.isEmpty)
          const NyxEmptyNote('还没有动态')
        else
          ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
            itemCount: moments.length,
            itemBuilder: (context, index) =>
                _MomentCard(moment: moments[index], model: model, palette: palette),
          ),
        PositionedDirectional(
          end: 12,
          bottom: 12,
          child: FloatingActionButton.small(
            heroTag: null,
            tooltip: '发布动态',
            backgroundColor: palette.accent,
            foregroundColor: palette.onAccent,
            onPressed: () async {
              final text = await showPhoneTextPrompt(context, title: '发布动态', hint: '此刻的想法');
              if (text != null) model.postMoment(text);
            },
            child: const Icon(Icons.edit_outlined),
          ),
        ),
      ],
    );
  }
}

class _MomentCard extends StatelessWidget {
  const _MomentCard({required this.moment, required this.model, required this.palette});

  final PhoneMoment moment;
  final PhoneViewModel model;
  final PhonePalette palette;

  @override
  Widget build(BuildContext context) {
    final tokens = palette.tokens;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: tokens.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Row(
              spacing: 10,
              children: [
                PhoneAvatar(name: moment.author, palette: palette, size: 32),
                Expanded(
                  child: Text(moment.author, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: tokens.text)),
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: Text(phoneTime(moment.at), style: TextStyle(color: tokens.muted, fontSize: 11)),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Text(moment.text, style: TextStyle(color: tokens.text)),
            ),
            if (moment.comments.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsetsDirectional.only(end: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: tokens.surfaceAlt,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    for (final comment in moment.comments)
                      Text.rich(
                        TextSpan(children: [
                          TextSpan(
                            text: '${comment.author}：',
                            style: TextStyle(color: palette.accent, fontWeight: FontWeight.w600),
                          ),
                          TextSpan(text: comment.text, style: TextStyle(color: tokens.text)),
                        ]),
                        style: const TextStyle(fontSize: 13),
                      ),
                  ],
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: moment.liked ? '取消点赞' : '点赞',
                  isSelected: moment.liked,
                  icon: const Icon(Icons.favorite_border),
                  selectedIcon: Icon(Icons.favorite, color: palette.accent),
                  onPressed: () => model.toggleLike(moment.id),
                ),
                IconButton(
                  tooltip: '评论',
                  icon: const Icon(Icons.mode_comment_outlined),
                  onPressed: () async {
                    final text = await showPhoneTextPrompt(
                      context,
                      title: '评论 ${moment.author} 的动态',
                      hint: '写评论',
                    );
                    if (text != null) model.comment(moment.id, text);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
