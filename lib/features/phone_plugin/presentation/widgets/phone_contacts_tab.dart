// 小手机“联系人”应用：联系人列表、备注、在线状态与绑定变量（好感/状态）的实时数值。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';

import '../../domain/models/phone_state.dart';
import '../view_models/phone_view_model.dart';
import 'phone_style.dart';

class PhoneContactsTab extends StatelessWidget {
  const PhoneContactsTab({
    super.key,
    required this.model,
    required this.palette,
    required this.onMessage,
  });

  final PhoneViewModel model;
  final PhonePalette palette;
  final void Function(String contactId) onMessage;

  @override
  Widget build(BuildContext context) {
    final contacts = model.state.contacts;
    if (contacts.isEmpty) return const NyxEmptyNote('还没有联系人');
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: contacts.length,
      itemBuilder: (context, index) => _ContactTile(
        contact: contacts[index],
        model: model,
        palette: palette,
        onMessage: () => onMessage(contacts[index].id),
      ),
    );
  }
}

class _ContactTile extends StatelessWidget {
  const _ContactTile({
    required this.contact,
    required this.model,
    required this.palette,
    required this.onMessage,
  });

  final PhoneContact contact;
  final PhoneViewModel model;
  final PhonePalette palette;
  final VoidCallback onMessage;

  @override
  Widget build(BuildContext context) {
    final tokens = palette.tokens;
    final affinity = model.boundValue(contact.variableKey);
    final status = model.boundValue(contact.statusKey);
    final value = _number(affinity);
    final details = [
      if (contact.note.isNotEmpty) contact.note,
      contact.online ? '在线' : '离线',
      if (status != null) '状态：${_display(status)}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Card(
        margin: EdgeInsets.zero,
        color: tokens.surface,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
          child: Row(
            spacing: 12,
            children: [
              PhoneAvatar(
                name: contact.name,
                palette: palette,
                seed: model.config.seedFor(contact.id),
                online: contact.online,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(contact.name, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: tokens.text)),
                    Text(details, style: TextStyle(color: tokens.muted, fontSize: 12)),
                    if (affinity != null)
                      Semantics(
                        label: '好感 ${_display(affinity)}',
                        child: ExcludeSemantics(
                          child: Row(
                            spacing: 8,
                            children: [
                              Icon(Icons.favorite, size: 14, color: palette.accent),
                              if (value != null)
                                Expanded(
                                  child: LinearProgressIndicator(
                                    value: (value / 100).clamp(0, 1).toDouble(),
                                    color: palette.accent,
                                    backgroundColor: tokens.surfaceAlt,
                                    minHeight: 4,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              Text(_display(affinity), style: TextStyle(color: tokens.text, fontSize: 12)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '给 ${contact.name} 发消息',
                icon: const Icon(Icons.chat_bubble_outline),
                onPressed: onMessage,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static num? _number(Object? value) => switch (value) {
    final num n when n.isFinite => n,
    final String s => num.tryParse(s),
    _ => null,
  };

  static String _display(Object? value) {
    final text = switch (value) {
      final double d when d == d.roundToDouble() => d.toInt().toString(),
      final String s => s,
      final num n => n.toString(),
      final bool b => b ? '是' : '否',
      _ => value.toString(),
    };
    return text.length <= 24 ? text : '${text.substring(0, 24)}…';
  }
}
