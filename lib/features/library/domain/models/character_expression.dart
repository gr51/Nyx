// 定义角色表情标签、SillyTavern 兼容别名与舞台立绘的回退链。
/// 表情标签沿用 SillyTavern Character Expressions 的默认集合，便于导入兼容。
const characterExpressionLabels = [
  'admiration', 'amusement', 'anger', 'annoyance', 'approval', 'caring',
  'confusion', 'curiosity', 'desire', 'disappointment', 'disapproval',
  'disgust', 'embarrassment', 'excitement', 'fear', 'gratitude', 'grief',
  'joy', 'love', 'nervousness', 'optimism', 'pride', 'realization', 'relief',
  'remorse', 'sadness', 'surprise', 'neutral',
];

/// 缺少当前表情时先回退到 neutral。
const characterExpressionFallback = 'neutral';

/// 常用的中英别名；未列出的标签按 SillyTavern 原名保存。
const _expressionAliases = {
  'happy': 'joy', 'happiness': 'joy', 'glad': 'joy', 'cheerful': 'joy',
  '开心': 'joy', '高兴': 'joy', '快乐': 'joy', '喜悦': 'joy', '笑': 'joy',
  'sad': 'sadness', 'unhappy': 'sadness', 'sorrow': 'sadness',
  '难过': 'sadness', '悲伤': 'sadness', '伤心': 'sadness', '哭': 'sadness',
  'angry': 'anger', 'mad': 'anger', 'rage': 'anger',
  '生气': 'anger', '愤怒': 'anger', '怒': 'anger',
  'surprised': 'surprise', 'shock': 'surprise', 'shocked': 'surprise',
  '惊讶': 'surprise', '吃惊': 'surprise', '震惊': 'surprise',
  'calm': 'neutral', 'normal': 'neutral', 'default': 'neutral', 'none': 'neutral',
  '平静': 'neutral', '中性': 'neutral', '默认': 'neutral', '无': 'neutral',
  'scared': 'fear', 'afraid': 'fear', '恐惧': 'fear', '害怕': 'fear',
  'disgusted': 'disgust', '厌恶': 'disgust', '恶心': 'disgust',
  'embarrassed': 'embarrassment', 'shy': 'embarrassment',
  '害羞': 'embarrassment', '尴尬': 'embarrassment', '羞涩': 'embarrassment',
  'excited': 'excitement', '兴奋': 'excitement',
  'tired': 'relief', 'relieved': 'relief', '松': 'relief', '安心': 'relief',
  'love': 'love', 'in_love': 'love', '爱': 'love', '恋爱': 'love',
  'curious': 'curiosity', '好奇': 'curiosity',
  'confused': 'confusion', 'puzzled': 'confusion', '困惑': 'confusion', '疑惑': 'confusion',
  'nervous': 'nervousness', 'anxious': 'nervousness', '紧张': 'nervousness',
  'proud': 'pride', '骄傲': 'pride',
  'grateful': 'gratitude', 'thankful': 'gratitude', '感激': 'gratitude', '感谢': 'gratitude',
  'disappointed': 'disappointment', '失望': 'disappointment',
  'annoyed': 'annoyance', 'irritated': 'annoyance', '烦恼': 'annoyance', '烦': 'annoyance',
  'approve': 'approval', '赞同': 'approval',
  'disapprove': 'disapproval', '反对': 'disapproval',
  'caring': 'caring', '关心': 'caring',
  'admiring': 'admiration', 'admire': 'admiration', '敬佩': 'admiration',
  'amused': 'amusement', '觉得好笑': 'amusement',
  'desiring': 'desire', 'desire': 'desire', '欲望': 'desire',
  'grieving': 'grief', 'grief': 'grief', '悲痛': 'grief',
  'optimistic': 'optimism', '乐观': 'optimism',
  'realized': 'realization', 'realization': 'realization', '领悟': 'realization',
  'remorseful': 'remorse', 'remorse': 'remorse', '懊悔': 'remorse',
};

/// 规范化表情标签；无法识别时返回 null。
String? normalizeCharacterExpression(String value) {
  final text = value.trim().toLowerCase().replaceAll(' ', '_');
  if (text.isEmpty) return null;
  final canonical = _expressionAliases[text] ?? text;
  return characterExpressionLabels.contains(canonical) ? canonical : null;
}

/// 保留顺序的表情名到托管素材逻辑路径；键已规范化。
typedef CharacterExpressionSprites = Map<String, String>;

/// 按情绪取立绘：当前表情、neutral、默认立绘依次回退。
String? resolveCharacterExpressionSprite(
  CharacterExpressionSprites sprites,
  String? expression,
) {
  if (sprites.isEmpty) return null;
  final wanted = expression == null ? null : normalizeCharacterExpression(expression);
  if (wanted != null && sprites.containsKey(wanted)) return sprites[wanted];
  return sprites[characterExpressionFallback];
}