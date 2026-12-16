// 以中英关键词与简单否定规则为角色回复判定情绪，纯 Dart 且不发起请求。
import '../models/character_expression.dart';

/// 关键词命中权重；英文按单词边界匹配，中文按子串匹配。
const _lexicon = <String, Map<String, int>>{
  'joy': {
    'happy': 2, 'glad': 2, 'joy': 2, 'delighted': 3, 'cheerful': 2,
    'smile': 1, 'smiles': 1, 'smiling': 1, 'grin': 1, 'grins': 1,
    'laugh': 1, 'laughs': 1, 'laughing': 1, 'yay': 2, 'wonderful': 1,
    '开心': 3, '高兴': 3, '快乐': 3, '喜悦': 3, '欢喜': 2, '愉快': 2,
    '笑了': 2, '微笑': 2, '笑着': 2, '笑容': 2, '嘻嘻': 2, '哈哈': 2,
    '太好了': 2, '好开心': 3, '雀跃': 2,
  },
  'sadness': {
    'sad': 2, 'sadly': 2, 'unhappy': 2, 'cry': 2, 'cries': 2, 'crying': 2,
    'tears': 2, 'tearful': 2, 'sob': 2, 'sobs': 2, 'sorrow': 2, 'lonely': 1,
    'heartbroken': 3, 'depressed': 2,
    '难过': 3, '伤心': 3, '悲伤': 3, '哭': 2, '眼泪': 2, '泪水': 2, '落泪': 2,
    '哽咽': 2, '委屈': 2, '心痛': 2, '失落': 2, '寂寞': 1, '呜呜': 2,
  },
  'anger': {
    'angry': 3, 'anger': 2, 'furious': 3, 'mad': 1, 'rage': 3, 'glare': 2,
    'glares': 2, 'glaring': 2, 'shout': 1, 'shouts': 1, 'yell': 1, 'yells': 1,
    'damn': 1, 'hate': 2,
    '生气': 3, '愤怒': 3, '恼火': 3, '气死': 3, '怒': 2, '瞪': 2, '吼': 2,
    '可恶': 2, '混蛋': 2, '讨厌': 1, '火大': 3,
  },
  'surprise': {
    'surprised': 3, 'surprise': 2, 'shocked': 3, 'astonished': 3, 'wow': 2,
    'whoa': 2, 'gasp': 2, 'gasps': 2, 'unexpected': 1, 'what?!': 2,
    '惊讶': 3, '吃惊': 3, '震惊': 3, '诶': 1, '欸': 1, '咦': 2, '居然': 1,
    '竟然': 1, '什么？！': 2, '愣住': 2, '瞪大眼': 2,
  },
  'fear': {
    'afraid': 3, 'scared': 3, 'fear': 2, 'terrified': 3, 'tremble': 2,
    'trembles': 2, 'shiver': 1, 'frightened': 3,
    '害怕': 3, '恐惧': 3, '可怕': 2, '发抖': 2, '颤抖': 2, '吓': 2,
  },
  'embarrassment': {
    'blush': 3, 'blushes': 3, 'blushing': 3, 'embarrassed': 3, 'shy': 2,
    'flustered': 3,
    '脸红': 3, '害羞': 3, '羞涩': 3, '不好意思': 2, '尴尬': 2, '羞': 2,
  },
  'love': {
    'love': 2, 'adore': 2, 'darling': 1, 'sweetheart': 1, 'kiss': 1,
    '喜欢你': 3, '爱你': 3, '心动': 2, '亲爱的': 1, '亲吻': 1,
  },
  'confusion': {
    'confused': 3, 'puzzled': 3, 'huh': 2, 'hmm': 1,
    '困惑': 3, '疑惑': 3, '不解': 2, '歪头': 2, '奇怪': 1,
  },
  'disgust': {
    'disgusting': 3, 'disgusted': 3, 'gross': 2, 'eww': 2, 'yuck': 2,
    '恶心': 3, '厌恶': 3, '嫌弃': 2,
  },
  'nervousness': {
    'nervous': 3, 'anxious': 3, 'worried': 2, 'uneasy': 2,
    '紧张': 3, '不安': 2, '担心': 2, '焦虑': 3, '忐忑': 3,
  },
  'admiration': {'admire': 3, 'admiration': 3, '敬佩': 3, '钦佩': 3},
  'amusement': {'amused': 3, 'amusing': 3, '好笑': 3, '忍俊不禁': 3},
  'annoyance': {'annoyed': 3, 'irritated': 3, '烦躁': 3, '不耐烦': 3},
  'approval': {'approve': 3, 'agreed': 2, '赞同': 3, '赞成': 3},
  'caring': {'caring': 3, '关心': 3, '关切': 3},
  'curiosity': {'curious': 3, 'curiosity': 3, '好奇': 3},
  'desire': {'desire': 3, 'longing': 3, '渴望': 3},
  'disappointment': {'disappointed': 3, '失望': 3},
  'disapproval': {'disapprove': 3, '反对': 3, '不赞同': 3},
  'excitement': {'excited': 3, 'thrilled': 3, '兴奋': 3, '激动': 3},
  'gratitude': {'grateful': 3, 'thankful': 3, '感谢': 3, '感激': 3},
  'grief': {'grieving': 3, 'grief': 3, '悲痛': 3, '痛不欲生': 3},
  'optimism': {'optimistic': 3, 'hopeful': 3, '乐观': 3, '充满希望': 3},
  'pride': {'proud': 3, 'pride': 3, '骄傲': 3, '自豪': 3},
  'realization': {'realized': 3, '领悟': 3, '恍然大悟': 3},
  'relief': {'relieved': 3, 'relief': 3, '松了口气': 3, '如释重负': 3},
  'remorse': {'remorse': 3, 'regret': 3, '懊悔': 3, '后悔': 3},
  'neutral': {'neutral': 2, '平静': 2},
};

/// 否定词：命中后紧随的正面情绪改记为悲伤，负面情绪不计分。
const _negations = ['not ', "n't ", 'never ', '不', '没', '别', '并不', '不太'];

/// 英文词的边界匹配缓存。
final _patterns = <String, RegExp>{};

RegExp _englishPattern(String word) => _patterns[word] ??= RegExp(
  r'(?<![A-Za-z])' + RegExp.escape(word) + r'(?![A-Za-z])',
  caseSensitive: false,
);

bool _isAscii(String word) => word.codeUnits.every((unit) => unit < 128);

/// 命中分不足以判断时返回 null，由调用方回退到 neutral。
String? classifyCharacterExpression(String text) {
  if (text.trim().isEmpty) return null;
  final sample = text.length > 8192 ? text.substring(text.length - 8192) : text;
  final lower = sample.toLowerCase();
  final scores = <String, int>{};
  for (final entry in _lexicon.entries) {
    for (final keyword in entry.value.entries) {
      final word = keyword.key;
      final starts = _isAscii(word)
          ? [for (final m in _englishPattern(word).allMatches(lower)) m.start]
          : _indexesOf(lower, word);
      for (final start in starts) {
        final negated = _isNegated(lower, start);
        final label = negated
            ? (entry.key == 'joy' || entry.key == 'love' ? 'sadness' : null)
            : entry.key;
        if (label == null) continue;
        scores[label] = (scores[label] ?? 0) + keyword.value;
      }
    }
  }
  // 感叹与问句只作为平局时的弱信号。
  final exclaims = '!！'.split('').fold(0, (n, c) => n + c.allMatches(text).length);
  if (exclaims >= 2 && scores.containsKey('surprise')) {
    scores['surprise'] = scores['surprise']! + 1;
  }
  String? best;
  var bestScore = 1;
  for (final entry in scores.entries) {
    if (entry.value > bestScore) {
      best = entry.key;
      bestScore = entry.value;
    }
  }
  return best == null ? null : normalizeCharacterExpression(best);
}

List<int> _indexesOf(String text, String word) {
  final result = <int>[];
  var index = text.indexOf(word);
  while (index >= 0) {
    result.add(index);
    index = text.indexOf(word, index + word.length);
  }
  return result;
}

bool _isNegated(String text, int start) {
  final from = start > 8 ? start - 8 : 0;
  final before = text.substring(from, start);
  return _negations.any(before.endsWith);
}