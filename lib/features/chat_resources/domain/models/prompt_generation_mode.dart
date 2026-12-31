// 定义 Nyx 已有生成操作对应的酒馆触发名，供预设和世界书共用。
enum PromptGenerationMode {
  normal('normal'),
  regenerate('regenerate'),
  continueReply('continue'),
  impersonate('impersonate');

  const PromptGenerationMode(this.externalName);

  final String externalName;
}
