// 提示词处理扩展点：把小手机近期聊天与动态整理为 [小手机动态] 片段追加到插件提示，并附协议说明。
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

import '../models/phone_state.dart';
import 'phone_session.dart';

final class PhonePromptProcessor implements NyxPromptProcessor {
  PhonePromptProcessor(this._session);

  final PhoneSession _session;

  static const header = '[小手机动态]';
  static const _maxMoments = 3;

  @override
  String get id => 'phone-context';

  @override
  int get priority => 0;

  @override
  List<String> process(List<String> fragments) {
    if (_session.disposed || !_session.autoInject) return fragments;
    final state = _session.state;
    final empty = state.threads.values.every((t) => t.isEmpty) && state.moments.isEmpty;
    if (empty && !_session.config.declared) return fragments;
    return [
      ...fragments,
      build(state, ownerName: _session.config.ownerName, limit: _session.contextMessages),
    ];
  }

  /// 无手机内容时只含协议说明，让模型知道可以发手机消息。
  static String build(PhoneState state, {required String ownerName, int limit = 6}) {
    final lines = <String>[header];
    final recent = <(PhoneContact, PhoneMessage)>[
      for (final contact in state.contacts)
        for (final message in state.thread(contact.id)) (contact, message),
    ]..sort((a, b) => a.$2.at.compareTo(b.$2.at));
    final window = recent.length <= limit ? recent : recent.sublist(recent.length - limit);
    if (window.isNotEmpty) {
      lines.add('手机聊天（按时间）：');
      for (final (contact, message) in window) {
        final pending = message.sender == PhoneSender.user && !message.synced;
        lines.add(message.sender == PhoneSender.user
            ? '- $ownerName → ${contact.name}：${message.text}${pending ? '（未回复）' : ''}'
            : '- ${contact.name} → $ownerName：${message.text}');
      }
    }
    final moments = state.moments.take(_maxMoments).toList();
    if (moments.isNotEmpty) {
      lines.add('近期动态：');
      for (final moment in moments) {
        final likes = moment.liked ? '，$ownerName已点赞' : '';
        lines.add('- [${moment.id}] ${moment.author}：${moment.text}$likes');
        for (final comment in moment.comments.reversed.take(3).toList().reversed) {
          lines.add('  · ${comment.author}评论：${comment.text}');
        }
      }
    }
    lines.add(
      '角色可在回复末尾用 <nyx-phone>{"action":"message","from":"联系人","text":"内容"}</nyx-phone> '
      '发送手机消息；action 还可为 moment（author、text，或 reply_to 与 comments 评论已有动态）、'
      'contact_update（contact、note、online）、note（title、text）。正文照常叙述，不要复述本段说明。',
    );
    return lines.join('\n');
  }
}
