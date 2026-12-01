// 小手机结构化协议动作：模型回复中 <nyx-phone> 块解析出的消息、动态、联系人更新与备忘四类动作。

sealed class PhoneAction {
  const PhoneAction();
}

/// 联系人发来一条消息；[contact] 可以是联系人 ID 或名字，未知名字会新建联系人。
final class PhoneMessageAction extends PhoneAction {
  const PhoneMessageAction({required this.contact, required this.text});
  final String contact;
  final String text;
}

final class PhoneMomentComment {
  const PhoneMomentComment({required this.author, required this.text});
  final String author;
  final String text;
}

/// 发布一条动态，或在 [replyTo] 指定的已有动态下追加评论。
final class PhoneMomentAction extends PhoneAction {
  const PhoneMomentAction({
    required this.author,
    this.text,
    this.replyTo,
    this.comments = const [],
  });
  final String author;
  final String? text;
  final String? replyTo;
  final List<PhoneMomentComment> comments;
}

/// 更新联系人资料；联系人不存在时按名字新建。
final class PhoneContactUpdateAction extends PhoneAction {
  const PhoneContactUpdateAction({
    required this.contact,
    this.name,
    this.note,
    this.online,
  });
  final String contact;
  final String? name;
  final String? note;
  final bool? online;
}

final class PhoneNoteAction extends PhoneAction {
  const PhoneNoteAction({
    required this.title,
    required this.text,
    this.photo = false,
  });
  final String title;
  final String text;
  final bool photo;
}
