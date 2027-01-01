// 让当前会话选择沿用默认人设或改用另一个人设；只保存引用，不编辑人设。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_avatar.dart';

class ChatPersonaPicker extends StatelessWidget {
  const ChatPersonaPicker({
    super.key,
    required this.library,
    required this.selectedId,
    required this.onSelect,
    this.onEditPersona,
    this.unavailable = false,
  });

  final PersonaLibrary library;

  /// The conversation's own choice; null while it follows the default.
  final String? selectedId;

  /// Called with a persona's id, or null to follow the default.
  final ValueChanged<String?> onSelect;

  /// 可选：直接编辑某个人设（名称与描述）。
  final ValueChanged<Persona>? onEditPersona;

  /// Whether the personas could not be read.
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    // A choice that has since been deleted behaves as following the default.
    final chosen = library.find(selectedId)?.id;
    final check = Icon(
      Icons.check_rounded,
      semanticLabel: s.text('当前选择', 'Selected'),
    );
    final maxHeight = MediaQuery.sizeOf(context).height * 0.75;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        s.text('本会话的人设', 'Session persona'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: s.text('关闭人设选择', 'Close persona picker'),
                    onPressed: () => Navigator.of(context).pop(),
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    visualDensity: VisualDensity.standard,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (unavailable)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                child: NyxStatusBanner(
                  message: s.text(
                    '人设无法读取。到工坊检查人设后重试。',
                    'Could not load personas. Check them in Workshop and try again.',
                  ),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 16),
                  children: [
                    ListTile(
                      key: const Key('chat-persona-use-default'),
                      leading: const SizedBox(
                        width: 40,
                        child: Icon(Icons.person_outline_rounded),
                      ),
                      title: Text(s.text('沿用默认', 'Use default')),
                      subtitle: Text(
                        library.defaultPersona?.name ??
                            s.text('未设默认人设', 'No default persona'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      selected: chosen == null,
                      trailing: chosen == null ? check : null,
                      onTap: () => onSelect(null),
                    ),
                    for (final persona in library.personas)
                      ListTile(
                        leading: PersonaAvatar(
                          name: persona.name,
                          avatarId: persona.avatarId,
                        ),
                        title: Text(
                          persona.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        selected: persona.id == chosen,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (persona.id == chosen) check,
                            if (onEditPersona != null)
                              IconButton(
                                tooltip: s.text('编辑人设', 'Edit persona'),
                                visualDensity: VisualDensity.compact,
                                onPressed: () => onEditPersona!(persona),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                              ),
                          ],
                        ),
                        onTap: () => onSelect(persona.id),
                      ),
                    if (library.personas.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                        child: Text(
                          s.text(
                            '到工坊的“人设”新建后，可在这里选用。',
                            'Create personas in Workshop to select them here.',
                          ),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
