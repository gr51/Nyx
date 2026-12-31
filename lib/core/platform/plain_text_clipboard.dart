// 将用户明确选择的纯文本复制到平台剪贴板，不自动记录或分享内容。
import 'package:flutter/services.dart';

Future<void> copyPlainText(String text) =>
    Clipboard.setData(ClipboardData(text: text));
