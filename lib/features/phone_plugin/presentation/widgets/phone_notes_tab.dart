// 小手机“备忘”应用：相册文字卡片与备忘录条目的双列网格，支持新建与删除。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';

import '../../domain/models/phone_state.dart';
import '../view_models/phone_view_model.dart';
import 'phone_style.dart';
import 'phone_text_prompt.dart';

class PhoneNotesTab extends StatelessWidget {
  const PhoneNotesTab({super.key, required this.model, required this.palette});

  final PhoneViewModel model;
  final PhonePalette palette;

  @override
  Widget build(BuildContext context) {
    final notes = model.state.notes;
    return Stack(
      children: [
        if (notes.isEmpty)
          const NyxEmptyNote('还没有备忘')
        else
          GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.9,
            ),
            itemCount: notes.length,
            itemBuilder: (context, index) =>
                _NoteCard(note: notes[index], model: model, palette: palette),
          ),
        PositionedDirectional(
          end: 12,
          bottom: 12,
          child: FloatingActionButton.small(
            heroTag: null,
            tooltip: '新建备忘',
            backgroundColor: palette.accent,
            foregroundColor: palette.onAccent,
            onPressed: () async {
              final note = await showPhoneNotePrompt(context);
              if (note != null) model.addNote(note.title, note.text, photo: note.photo);
            },
            child: const Icon(Icons.add),
          ),
        ),
      ],
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.note, required this.model, required this.palette});

  final PhoneNote note;
  final PhoneViewModel model;
  final PhonePalette palette;

  @override
  Widget build(BuildContext context) {
    final tokens = palette.tokens;
    final photo = note.kind == PhoneNoteKind.photo;
    final name = note.title.isEmpty ? (photo ? '相册卡片' : '备忘') : note.title;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: photo ? palette.accent.withValues(alpha: 0.14) : tokens.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 12),
                child: Icon(
                  photo ? Icons.photo_outlined : Icons.sticky_note_2_outlined,
                  size: 18,
                  color: photo ? palette.accent : tokens.muted,
                  semanticLabel: photo ? '相册卡片' : '备忘录',
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 8),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(color: tokens.text),
                  ),
                ),
              ),
              IconButton(
                tooltip: '删除$name',
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: () async {
                  if (await confirmDelete(context, name)) model.removeNote(note.id);
                },
              ),
            ],
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Text(
                note.text,
                overflow: TextOverflow.fade,
                style: TextStyle(color: tokens.text, fontStyle: photo ? FontStyle.italic : null),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Text(phoneTime(note.at), style: TextStyle(color: tokens.muted, fontSize: 11)),
          ),
        ],
      ),
    );
  }
}
