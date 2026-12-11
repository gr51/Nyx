// 编辑会话内群聊快照；成员顺序、静音和触发开关彼此独立，保存前不修改会话。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';

import '../../domain/models/chat_group.dart';

class ChatGroupSettingsPage extends StatefulWidget {
  const ChatGroupSettingsPage({
    super.key,
    required this.initialGroup,
    required this.availableCharacters,
  });
  final ChatGroup initialGroup;
  final List<CharacterCard> availableCharacters;
  @override
  State<ChatGroupSettingsPage> createState() => _ChatGroupSettingsPageState();
}

class _ChatGroupSettingsPageState extends State<ChatGroupSettingsPage> {
  late ChatGroup _group = widget.initialGroup;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final turnModes = <ChatGroupTurnMode, String>{
      ChatGroupTurnMode.roundRobin: '按顺序轮转',
      ChatGroupTurnMode.modelPicks: '让模型选人',
      ChatGroupTurnMode.manual: '手动指定',
    };
    final choices = widget.availableCharacters
        .where((card) => _group.member(card.id) == null)
        .toList();
    return NyxPageScaffold(
      title: '群聊成员',
      actions: [
        NyxAppBarPrimaryAction(
          label: '保存',
          onPressed: () => Navigator.of(context).pop(_group),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
            NyxSelectField<ChatGroupTurnMode>(
              label: '发言方式',
              value: _group.turnMode,
              options: [
                for (final entry in turnModes.entries)
                  NyxSelectOption<ChatGroupTurnMode>(
                    value: entry.key,
                    label: entry.value,
                  ),
              ],
              onChanged: (mode) =>
                  setState(() => _group = _group.withTurnMode(mode)),
            ),
            const SizedBox(height: 16),
            for (var index = 0; index < _group.members.length; index++) ...[
              if (index > 0) const SizedBox(height: 12),
              _member(index),
            ],
            const SizedBox(height: 16),
            if (choices.isNotEmpty &&
                _group.members.length < ChatGroup.maxMembers)
              Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () async {
                    final id = await showNyxSelectSheet<String>(
                      context: context,
                      title: '从角色库添加成员',
                      options: [
                        for (final card in choices)
                          NyxSelectOption<String>(
                            value: card.id,
                            label: card.name,
                          ),
                      ],
                    );
                    if (id == null || !mounted) return;
                    setState(
                      () => _group = _group.withMember(
                        ChatGroupMember(
                          character: choices.firstWhere(
                            (card) => card.id == id,
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.person_add_alt_1_rounded),
                        SizedBox(width: 8),
                        Flexible(child: Text('添加角色')),
                      ],
                    ),
                  ),
                ),
              )
            else if (choices.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    '暂无其他可添加的角色',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
    );
  }

  Widget _member(int index) {
    final theme = Theme.of(context);
    final member = _group.members[index];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CharacterPortrait(
                  name: member.name,
                  width: 40,
                  height: 40,
                  image: member.character.portraitPath == null
                      ? null
                      : localImageProvider(member.character.portraitPath!),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(member.name, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              runSpacing: 4,
              children: [
                IconButton(
                  tooltip: '上移 ${member.name}',
                  onPressed: index == 0
                      ? null
                      : () => setState(
                          () => _group = _group.moveMember(index, index - 1),
                        ),
                  icon: const Icon(Icons.arrow_upward_rounded),
                ),
                IconButton(
                  tooltip: '下移 ${member.name}',
                  onPressed: index == _group.members.length - 1
                      ? null
                      : () => setState(
                          () => _group = _group.moveMember(index, index + 1),
                        ),
                  icon: const Icon(Icons.arrow_downward_rounded),
                ),
                IconButton(
                  tooltip: '移除 ${member.name}',
                  onPressed: _group.members.length == 1
                      ? null
                      : () => setState(
                          () => _group = _group.withoutMember(member.id),
                        ),
                  icon: const Icon(Icons.person_remove_outlined),
                ),
              ],
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('静音'),
              subtitle: const Text('暂停此成员发言'),
              value: member.muted,
              onChanged: (value) =>
                  setState(() => _group = _group.withMuted(member.id, value)),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('允许模型选中'),
              subtitle: const Text('不影响按顺序轮转'),
              value: member.trigger,
              onChanged: (value) =>
                  setState(() => _group = _group.withTrigger(member.id, value)),
            ),
            if (_group.turnMode == ChatGroupTurnMode.manual)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: member.canSpeak
                      ? () => setState(
                          () => _group = _group.withManualSpeaker(member.id),
                        )
                      : null,
                  icon: Icon(
                    _group.manualSpeakerId == member.id
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                  ),
                  label: Text(
                    _group.manualSpeakerId == member.id ? '当前指定发言者' : '指定此成员发言',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
