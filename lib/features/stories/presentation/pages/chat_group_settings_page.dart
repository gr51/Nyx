// 编辑会话内群聊快照；成员顺序、静音和触发开关彼此独立，保存前不修改会话。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import '../../domain/models/chat_group.dart';

class ChatGroupSettingsPage extends StatefulWidget {
  const ChatGroupSettingsPage({super.key, required this.initialGroup,
    required this.availableCharacters});
  final ChatGroup initialGroup;
  final List<CharacterCard> availableCharacters;
  @override
  State<ChatGroupSettingsPage> createState() => _ChatGroupSettingsPageState();
}

class _ChatGroupSettingsPageState extends State<ChatGroupSettingsPage> {
  late ChatGroup _group = widget.initialGroup;

  @override
  Widget build(BuildContext context) {
    final choices = widget.availableCharacters.where((card) => _group.member(card.id) == null).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('群聊成员'), actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(_group), child: const Text('保存')),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('每条回复只由一位成员发言。成员移除后，已保存的消息和发言者名字不会删除。'),
        const SizedBox(height: 16),
        DropdownButtonFormField<ChatGroupTurnMode>(
          initialValue: _group.turnMode,
          decoration: const InputDecoration(labelText: '发言方式', border: OutlineInputBorder()),
          items: const [
            DropdownMenuItem(value: ChatGroupTurnMode.roundRobin, child: Text('按顺序轮转')),
            DropdownMenuItem(value: ChatGroupTurnMode.modelPicks, child: Text('让模型选人')),
            DropdownMenuItem(value: ChatGroupTurnMode.manual, child: Text('手动指定')),
          ],
          onChanged: (mode) { if (mode != null) setState(() => _group = _group.withTurnMode(mode)); },
        ),
        const SizedBox(height: 16),
        for (var index = 0; index < _group.members.length; index++) _member(index),
        const SizedBox(height: 12),
        if (choices.isNotEmpty && _group.members.length < ChatGroup.maxMembers)
          PopupMenuButton<String>(
            tooltip: '从角色库添加成员',
            onSelected: (id) => setState(() => _group = _group.withMember(
              ChatGroupMember(character: choices.firstWhere((card) => card.id == id)))),
            itemBuilder: (_) => [for (final card in choices)
              PopupMenuItem(value: card.id, child: Text(card.name))],
            child: const Padding(padding: EdgeInsets.all(16), child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [Icon(Icons.person_add_alt_1_rounded), SizedBox(width: 8), Text('添加角色')],
            )),
          )
        else if (choices.isEmpty)
          const Padding(padding: EdgeInsets.all(12), child: Text('角色库中暂无其他可添加的角色。')),
      ]),
    );
  }

  Widget _member(int index) {
    final member = _group.members[index];
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
      Row(children: [
        CharacterPortrait(name: member.name, width: 40, height: 40,
          image: member.character.portraitPath == null ? null : localImageProvider(member.character.portraitPath!)),
        const SizedBox(width: 12),
        Expanded(child: Text(member.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
        IconButton(tooltip: '上移 ${member.name}', onPressed: index == 0 ? null :
          () => setState(() => _group = _group.moveMember(index, index - 1)),
          icon: const Icon(Icons.arrow_upward_rounded)),
        IconButton(tooltip: '下移 ${member.name}', onPressed: index == _group.members.length - 1 ? null :
          () => setState(() => _group = _group.moveMember(index, index + 1)),
          icon: const Icon(Icons.arrow_downward_rounded)),
        IconButton(tooltip: '移除 ${member.name}', onPressed: _group.members.length == 1 ? null :
          () => setState(() => _group = _group.withoutMember(member.id)),
          icon: const Icon(Icons.person_remove_outlined)),
      ]),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('静音'),
        subtitle: const Text('不参与轮转、模型选人和手动发言'), value: member.muted,
        onChanged: (value) => setState(() => _group = _group.withMuted(member.id, value))),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('允许模型选中'),
        subtitle: const Text('仅影响“让模型选人”，不影响轮转'), value: member.trigger,
        onChanged: (value) => setState(() => _group = _group.withTrigger(member.id, value))),
      if (_group.turnMode == ChatGroupTurnMode.manual)
        TextButton.icon(onPressed: member.canSpeak ? () => setState(() =>
          _group = _group.withManualSpeaker(member.id)) : null,
          icon: Icon(_group.manualSpeakerId == member.id ? Icons.check_circle : Icons.radio_button_unchecked),
          label: Text(_group.manualSpeakerId == member.id ? '当前指定发言者' : '指定此成员发言')),
    ])));
  }
}
