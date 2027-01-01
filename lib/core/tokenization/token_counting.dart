// 定义分词契约：只计量文本本身，不附加消息角色、模板或特殊词元。
/// 调用方只在确认分词器与实际发送的连接、模型匹配时注入；没有匹配项时传 null。
/// 实现必须在本地计量完整文本，保留其中的分隔符，不添加消息角色、模板或特殊词元。
/// 返回值必须非负；计量失败应抛出不含正文的异常，不能用字符数或估算值替代。
abstract interface class WorldbookTokenizer {
  int countTokens(String text);
}
