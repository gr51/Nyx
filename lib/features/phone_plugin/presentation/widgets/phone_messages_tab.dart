// 小手机“消息”应用：会话列表（最近消息、未读角标）与联系人聊天页（气泡列表、输入与发送）。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';

import '../../domain/models/phone_state.dart';
import '../view_models/phone_view_model.dart';
import 'phone_style.dart';

class PhoneMessagesTab extends StatelessWidget {
  const PhoneMessagesTab({super.key, required this.model, required this.palette});

  final PhoneViewModel model;
  final PhonePalette palette;

  @override
  Widget build(BuildContext context) {
    final openId = model.openContactId;
    final open = openId == null ? null : model.state.contact(openId);
    if (open != null) {
      return PhoneThreadView(model: model, palette: palette, contact: open);
    }
    final contacts = [...model.state.contacts]
      ..sort((a, b) => _lastAt(b).compareTo(_lastAt(a)));
    if (contacts.isEmpty) return const NyxEmptyNote('还没有联系人');
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: contacts.length,
      separatorBuilder: (_, _) => Divider(height: 1, indent: 72, color: palette.tokens.border),
      itemBuilder: (context, index) {
        final contact = contacts[index];
        final last = model.state.thread(contact.id).lastOrNull;
        final preview = last == null
            ? (contact.note.isEmpty ? '开始聊天' : contact.note)
            : '${last.sender == PhoneSender.user ? '${model.config.ownerName}：' : ''}${last.text}';
        return ListTile(
          key: ValueKey('phone-thread-${contact.id}'),
          minTileHeight: 64,
          leading: PhoneAvatar(
            name: contact.name,
            palette: palette,
            seed: model.config.seedFor(contact.id),
            online: contact.online,
          ),
          title: Text(contact.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            preview,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.tokens.muted),
          ),
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 4,
            children: [
              if (last != null)
                Text(phoneTime(last.at), style: TextStyle(color: palette.tokens.muted, fontSize: 11)),
              if (contact.unread > 0)
                Semantics(
                  label: '${contact.unread} 条未读',
                  excludeSemantics: true,
                  child: Badge(
                    label: Text(contact.unread > 99 ? '99+' : '${contact.unread}'),
                  ),
                ),
            ],
          ),
          onTap: () => model.openThread(contact.id),
        );
      },
    );
  }

  int _lastAt(PhoneContact contact) => model.state.thread(contact.id).lastOrNull?.at ?? 0;
}

class PhoneThreadView extends StatefulWidget {
  const PhoneThreadView({
    super.key,
    required this.model,
    required this.palette,
    required this.contact,
  });

  final PhoneViewModel model;
  final PhonePalette palette;
  final PhoneContact contact;

  @override
  State<PhoneThreadView> createState() => _PhoneThreadViewState();
}

class _PhoneThreadViewState extends State<PhoneThreadView> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    widget.model.send(widget.contact.id, text);
    _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final tokens = palette.tokens;
    final messages = widget.model.state.thread(widget.contact.id);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.model.closeThread();
      },
      child: Column(
        children: [
          Material(
            color: tokens.surface,
            child: Row(
              children: [
                IconButton(
                  tooltip: '返回会话列表',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: widget.model.closeThread,
                ),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      widget.contact.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(color: tokens.text),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 16),
                  child: Text(
                    widget.contact.online ? '在线' : '离线',
                    style: TextStyle(color: tokens.muted, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          Expanded(
            child: messages.isEmpty
                ? const Center(child: NyxEmptyNote('还没有消息'))
                : ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    itemCount: messages.length,
                    itemBuilder: (context, index) => _Bubble(
                      message: messages[messages.length - 1 - index],
                      palette: palette,
                      name: widget.contact.name,
                      owner: widget.model.config.ownerName,
                    ),
                  ),
          ),
          Divider(height: 1, color: tokens.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: PhoneLimits.textLength,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      hintText: '发消息给 ${widget.contact.name}',
                      counterText: '',
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '发送',
                  icon: Icon(Icons.send, color: palette.accent),
                  onPressed: _send,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.palette,
    required this.name,
    required this.owner,
  });

  final PhoneMessage message;
  final PhonePalette palette;
  final String name;
  final String owner;

  @override
  Widget build(BuildContext context) {
    final mine = message.sender == PhoneSender.user;
    final tokens = palette.tokens;
    return Semantics(
      label: '${mine ? owner : name}，${phoneTime(message.at)}',
      child: Align(
        alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.7),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: mine ? palette.accent : tokens.surfaceAlt,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              message.text,
              style: TextStyle(color: mine ? palette.onAccent : tokens.text),
            ),
          ),
        ),
      ),
    );
  }
}
