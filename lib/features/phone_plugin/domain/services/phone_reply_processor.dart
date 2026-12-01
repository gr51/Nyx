// 回复处理扩展点：扫描已保存回复中的 <nyx-phone> 协议块，更新小手机状态与未读计数；无标签时静默跳过。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

import 'phone_protocol_parser.dart';
import 'phone_session.dart';

final class PhoneReplyProcessor implements NyxReplyProcessor {
  PhoneReplyProcessor(this._session);

  final PhoneSession _session;

  @override
  String get id => 'phone-protocol';

  @override
  int get priority => 0;

  @override
  Future<void> onReply(NyxReplyContext context) async {
    final text = context.text;
    if (text == null || _session.disposed || !PhoneProtocolParser.contains(text)) {
      return;
    }
    final actions = PhoneProtocolParser.parse(text);
    if (actions.isEmpty) return;
    // 同一楼层同一正文重复完成时只写入一次；重新生成得到新正文会重新处理。
    final digest = sha256.convert(utf8.encode(text)).toString().substring(0, 24);
    await _session.applyReply('${context.messageId ?? context.serial}:$digest', actions);
  }
}
