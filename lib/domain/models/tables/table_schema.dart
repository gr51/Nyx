// 定义会话表格的列、提示词配置以及单元格约束。
enum TableColumnType { text, number, boolean }

enum TableInjectionPosition { system, atDepth }

final class TableColumn {
  const TableColumn({
    required this.id,
    required this.name,
    required this.type,
    this.defaultValue,
    this.required = false,
    this.unique = false,
  });

  final String id;
  final String name;
  final TableColumnType type;
  final Object? defaultValue;
  final bool required;
  final bool unique;

  void validate() {
    validateTableId(id, '列 ID');
    _validateName(name, '列名');
    if (defaultValue != null) validateValue(defaultValue);
  }

  void validateValue(Object? value, {bool primaryKey = false}) {
    validateType(value);
    if ((required || primaryKey) &&
        (value == null || (value is String && value.trim().isEmpty))) {
      throw FormatException('“$name”不能为空');
    }
  }

  void validateType(Object? value) {
    if (value == null) return;
    final valid = switch (type) {
      TableColumnType.text => value is String && _validText(value),
      TableColumnType.number => value is num && value.isFinite,
      TableColumnType.boolean => value is bool,
    };
    if (!valid) throw FormatException('“$name”的值与列类型不符');
  }
}

final class TableSchema {
  TableSchema({
    required this.id,
    required this.name,
    required Iterable<TableColumn> columns,
    this.primaryKeyColumn,
    this.promptTemplate = '{{tableName}}\n{{rows}}',
    this.injectionPosition = TableInjectionPosition.system,
    this.injectionDepth = 0,
    this.injectionOrder = 100,
    this.tokenBudget = 4096,
    this.enabled = true,
  }) : columns = List.unmodifiable(columns);

  final String id;
  final String name;
  final List<TableColumn> columns;
  final String? primaryKeyColumn;
  final String promptTemplate;
  final TableInjectionPosition injectionPosition;
  final int injectionDepth;
  final int injectionOrder;

  /// 字段沿用 tables@1 的名称，计算单位是 UTF-8 字节。
  final int tokenBudget;
  final bool enabled;

  void validate() {
    validateTableId(id, '表 ID');
    _validateName(name, '表名');
    if (columns.isEmpty || columns.length > 64) {
      throw const FormatException('每张表须有 1 至 64 列');
    }
    final ids = <String>{};
    for (final column in columns) {
      column.validate();
      if (!ids.add(column.id)) {
        throw FormatException('列 ID 重复：${column.id}');
      }
      if (column.id == primaryKeyColumn && column.defaultValue != null) {
        column.validateValue(column.defaultValue, primaryKey: true);
      }
    }
    if (primaryKeyColumn != null && !ids.contains(primaryKeyColumn)) {
      throw const FormatException('主键列不存在');
    }
    if (injectionDepth < 0 ||
        tokenBudget < 0 ||
        tokenBudget > 1024 * 1024 ||
        promptTemplate.length > 16384 ||
        !_validText(promptTemplate)) {
      throw const FormatException('提示词模板、深度或字节预算无效');
    }
  }

  TableColumn column(String id) {
    for (final column in columns) {
      if (column.id == id) return column;
    }
    throw FormatException('列不存在：$id');
  }

  /// 插入时只为缺失的键填默认值；显式 null 表示清空。
  Map<String, Object?> prepareCells(
    Map<String, Object?> cells, {
    bool useDefaults = false,
  }) {
    for (final id in cells.keys) {
      column(id);
    }
    return {
      for (final column in columns)
        column.id: cells.containsKey(column.id)
            ? cells[column.id]
            : useDefaults
            ? column.defaultValue
            : null,
    };
  }

  void validateCells(Map<String, Object?> cells) {
    for (final id in cells.keys) {
      column(id);
    }
    for (final column in columns) {
      column.validateValue(
        cells[column.id],
        primaryKey: column.id == primaryKeyColumn,
      );
    }
  }

  void validateUniqueCells(Iterable<Map<String, Object?>> rows) {
    final uniqueValues = {
      for (final column in columns)
        if (column.unique || column.id == primaryKeyColumn) column: <Object>{},
    };
    if (uniqueValues.isEmpty) return;
    for (final cells in rows) {
      for (final entry in uniqueValues.entries) {
        final value = cells[entry.key.id];
        if (value != null && !entry.value.add(value)) {
          throw FormatException('“${entry.key.name}”的值必须唯一');
        }
      }
    }
  }
}

void validateTableId(String id, String label) {
  if (id.trim().isEmpty || id.length > 160 || !_validText(id)) {
    throw FormatException('$label 无效');
  }
}

void _validateName(String name, String label) {
  if (name.trim().isEmpty || name.length > 160 || !_validText(name)) {
    throw FormatException('$label 无效');
  }
}

bool _validText(String value) {
  for (final rune in value.runes) {
    if (rune == 0 || (rune >= 0xd800 && rune <= 0xdfff)) return false;
  }
  return true;
}
