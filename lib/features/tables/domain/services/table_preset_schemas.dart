// 提供人物、背包、关系、任务、势力与剧情事件的内置表格结构。
import '../models/table_schema.dart';

abstract final class TablePresetSchemas {
  static final List<TableSchema> all = List<TableSchema>.unmodifiable([
    TableSchema(
      id: 'characters',
      name: '人物档案与好感表',
      columns: const [
        TableColumn(
          id: 'name',
          name: '姓名',
          type: TableColumnType.text,
          required: true,
        ),
        TableColumn(id: 'identity', name: '身份', type: TableColumnType.text),
        TableColumn(
          id: 'affection',
          name: '好感度',
          type: TableColumnType.number,
          defaultValue: 0,
        ),
        TableColumn(id: 'status', name: '当前状态', type: TableColumnType.text),
        TableColumn(id: 'notes', name: '备注', type: TableColumnType.text),
      ],
      promptTemplate:
          '{{tableName}}\n'
          '参考已记录的人物身份、好感度与当前状态，保持人物关系和行为连贯。\n'
          '列定义：{{columns}}\n{{rows}}',
    )..validate(),
    TableSchema(
      id: 'inventory',
      name: '背包与装备表',
      columns: const [
        TableColumn(
          id: 'name',
          name: '物品名',
          type: TableColumnType.text,
          required: true,
        ),
        TableColumn(
          id: 'quantity',
          name: '数量',
          type: TableColumnType.number,
          defaultValue: 1,
        ),
        TableColumn(id: 'category', name: '类别', type: TableColumnType.text),
        TableColumn(
          id: 'equipped',
          name: '已装备',
          type: TableColumnType.boolean,
          defaultValue: false,
        ),
        TableColumn(id: 'description', name: '说明', type: TableColumnType.text),
      ],
      promptTemplate:
          '{{tableName}}\n'
          '参考已记录的物品数量、类别和装备状态，保持持有、消耗与装备描写一致。\n'
          '列定义：{{columns}}\n{{rows}}',
    )..validate(),
    TableSchema(
      id: 'relationships',
      name: '人物关系表',
      columns: const [
        TableColumn(
          id: 'person',
          name: '人物',
          type: TableColumnType.text,
          required: true,
        ),
        TableColumn(
          id: 'target',
          name: '关系对象',
          type: TableColumnType.text,
          required: true,
        ),
        TableColumn(id: 'relation', name: '关系', type: TableColumnType.text),
        TableColumn(id: 'affection', name: '好感度', type: TableColumnType.number),
        TableColumn(id: 'trust', name: '信任', type: TableColumnType.number),
        TableColumn(id: 'status', name: '关系状态', type: TableColumnType.text),
        TableColumn(id: 'notes', name: '变化依据', type: TableColumnType.text),
      ],
      promptTemplate:
          '{{tableName}}\n依据已记录的关系和变化依据保持人物互动连贯。\n'
          '列定义：{{columns}}\n{{rows}}',
    )..validate(),
    TableSchema(
      id: 'quests',
      name: '任务与目标表',
      columns: const [
        TableColumn(
          id: 'name',
          name: '任务名',
          type: TableColumnType.text,
          required: true,
        ),
        TableColumn(
          id: 'status',
          name: '进度状态',
          type: TableColumnType.text,
          defaultValue: '未开始',
        ),
        TableColumn(id: 'clues', name: '关键线索', type: TableColumnType.text),
        TableColumn(
          id: 'urgency',
          name: '紧急度',
          type: TableColumnType.text,
          defaultValue: '普通',
        ),
      ],
      promptTemplate:
          '{{tableName}}\n'
          '参考已记录的任务进度、关键线索和紧急度推进目标，避免重复完成的任务。\n'
          '列定义：{{columns}}\n{{rows}}',
    )..validate(),
    TableSchema(
      id: 'factions',
      name: '江湖势力表',
      columns: const [
        TableColumn(
          id: 'name',
          name: '势力名称',
          type: TableColumnType.text,
          required: true,
        ),
        TableColumn(id: 'leader', name: '首领', type: TableColumnType.text),
        TableColumn(id: 'location', name: '据点', type: TableColumnType.text),
        TableColumn(id: 'strength', name: '实力', type: TableColumnType.text),
        TableColumn(id: 'stance', name: '立场', type: TableColumnType.text),
        TableColumn(id: 'allies', name: '盟友', type: TableColumnType.text),
        TableColumn(id: 'rivals', name: '敌对势力', type: TableColumnType.text),
        TableColumn(id: 'notes', name: '近况', type: TableColumnType.text),
      ],
      promptTemplate:
          '{{tableName}}\n参考势力立场、盟敌和近况维持江湖格局一致。\n'
          '列定义：{{columns}}\n{{rows}}',
    )..validate(),
    TableSchema(
      id: 'timeline',
      name: '剧情事件时间线',
      columns: const [
        TableColumn(id: 'time', name: '时间节点', type: TableColumnType.text),
        TableColumn(id: 'location', name: '地点', type: TableColumnType.text),
        TableColumn(
          id: 'summary',
          name: '事件摘要',
          type: TableColumnType.text,
          required: true,
        ),
        TableColumn(id: 'characters', name: '相关人物', type: TableColumnType.text),
      ],
      promptTemplate:
          '{{tableName}}\n'
          '参考已记录的时间节点、地点、事件和相关人物，保持剧情时序与因果连贯。\n'
          '列定义：{{columns}}\n{{rows}}',
    )..validate(),
    TableSchema(
      id: 'events',
      name: '江湖事件表',
      columns: const [
        TableColumn(
          id: 'name',
          name: '事件',
          type: TableColumnType.text,
          required: true,
        ),
        TableColumn(id: 'time', name: '时间', type: TableColumnType.text),
        TableColumn(id: 'location', name: '地点', type: TableColumnType.text),
        TableColumn(
          id: 'participants',
          name: '相关人物与势力',
          type: TableColumnType.text,
        ),
        TableColumn(id: 'outcome', name: '结果', type: TableColumnType.text),
        TableColumn(
          id: 'openThreads',
          name: '后续线索',
          type: TableColumnType.text,
        ),
      ],
      promptTemplate:
          '{{tableName}}\n参考已发生事件及其结果推进后续剧情，避免颠倒时序。\n'
          '列定义：{{columns}}\n{{rows}}',
    )..validate(),
  ]);
}
