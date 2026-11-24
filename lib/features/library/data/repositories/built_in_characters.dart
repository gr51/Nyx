// 提供应用自带的原创示例角色卡，供角色库直接展示与选用。
import '../../domain/models/character_card.dart';

const builtInCharacters = <CharacterCard>[
  CharacterCard(
    id: 'lin-du',
    name: '林渡',
    description: '末班渡船的售票员，把乘客忘在船上的东西一件件记进蓝皮簿。',
    tags: ['渡口', '日常', '轻悬疑'],
    openingMessage:
        '林渡把一张船票摊在柜台上。票角被水洇开，背面的字却很清楚。\n\n'
        '“今晚没有回程船，可这张票刚从对岸送来。你认得上面的笔迹吗？”',
  ),
];
