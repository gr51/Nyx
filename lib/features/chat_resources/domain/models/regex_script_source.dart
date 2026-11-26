// 保存导入正则的原始文档与当时的备用名称，供数据层区分原值与本地编辑。
final class RegexScriptSource {
  const RegexScriptSource({required this.document, required this.fallbackName});

  /// Opaque to the execution layer; only the data codecs interpret it.
  final String document;
  final String fallbackName;

  @override
  bool operator ==(Object other) =>
      other is RegexScriptSource &&
      other.document == document &&
      other.fallbackName == fallbackName;

  @override
  int get hashCode => Object.hash(document, fallbackName);

  @override
  String toString() => 'RegexScriptSource(<redacted>)';
}
