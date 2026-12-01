// 声明记忆页读取与调整当前会话自动摘要所需的最小控制面，由聊天会话实现。
import 'package:flutter/foundation.dart';

abstract interface class MemoryAutoSummaryControls implements Listenable {
  /// 0 表示关闭，其余为每多少条新消息自动摘要一次。
  int get interval;
  List<int> get intervals;

  /// 上次自动摘要成功保存时会话中的消息条数。
  int? get lastSummaryCount;
  bool get running;
  bool get canChange;

  /// 每次自动摘要写入记忆条目后递增，记忆页据此重新读取条目。
  int get savedSerial;

  /// 需要用户处理的最近一次失败；模型未配置等跳过情形不记录。
  Object? get failure;

  Future<bool> setInterval(int value);
  void cancel();
}
