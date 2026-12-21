// 定义单条消息的显示与上下文状态，折叠不影响发送，隐藏和删除不进入历史。
enum ChatMessageVisibility {
  visible,
  folded,
  hidden,
  deleted;

  bool get includedInHistory => this == visible || this == folded;
}
