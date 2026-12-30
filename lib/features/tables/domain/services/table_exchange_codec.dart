// 编解码带版本的会话表格 JSON 和基于列 ID 的 CSV，并验证外部数据。
import 'dart:convert';

import '../models/table_row.dart';
import '../models/table_schema.dart';

final class TableExchangeCodec {
  const TableExchangeCodec();

  static const format = 'tables@1';
  static const maxExchangeBytes = 1024 * 1024;
  // 单行的 JSON 元数据超过 100 字节，先拦截无法装入存储的巨量 CSV 记录。
  static const _maxRows = 10000;

  String encodeJson(String sessionId, Iterable<TableDocument> tables) {
    final text = jsonEncode(encodeDocument(sessionId, tables));
    _checkSize(text);
    return text;
  }

  List<TableDocument> decodeJson(String text) {
    _checkSize(text);
    _checkJsonMembers(text);
    return decodeDocument(jsonDecode(text));
  }

  Map<String, Object?> encodeDocument(
    String sessionId,
    Iterable<TableDocument> tables,
  ) {
    validateTableId(sessionId, '会话 ID');
    final ids = <String>{};
    final encoded = <Object?>[];
    var rowCount = 0;
    for (final table in tables) {
      rowCount += table.rows.length;
      if (rowCount > _maxRows) throw const FormatException('表格行数过多');
      table.validate();
      if (table.sessionId != sessionId || !ids.add(table.tableId)) {
        throw const FormatException('表所属会话不匹配或表 ID 重复');
      }
      encoded.add({
        'id': table.tableId,
        'revision': table.revision,
        'schema': _encodeSchema(table.schema),
        'rows': [
          for (final row in table.rows)
            {
              'rowId': row.rowId,
              'cells': table.schema.prepareCells(row.cells),
              'sourceMessageId': row.sourceMessageId,
              'sourceSwipeIndex': row.sourceSwipeIndex,
              'updatedAt': row.updatedAt.toUtc().toIso8601String(),
            },
        ],
      });
    }
    return {'format': format, 'sessionId': sessionId, 'tables': encoded};
  }

  List<TableDocument> decodeDocument(
    Object? value, {
    String? expectedSessionId,
  }) {
    final root = _object(value, {'format', 'sessionId', 'tables'}, '会话表格');
    if (root['format'] != format) {
      throw const FormatException('不支持的表格格式');
    }
    final sessionId = _read<String>(root, 'sessionId');
    validateTableId(sessionId, '会话 ID');
    if (expectedSessionId != null && sessionId != expectedSessionId) {
      throw const FormatException('表格数据与会话不匹配');
    }
    final ids = <String>{};
    final result = <TableDocument>[];
    var rowCount = 0;
    for (final entry in _read<List<Object?>>(root, 'tables')) {
      final data = _object(entry, {'id', 'revision', 'schema', 'rows'}, '表格');
      final id = _read<String>(data, 'id');
      if (!ids.add(id)) throw const FormatException('表 ID 重复');
      final schema = _decodeSchema(data['schema']);
      final keys = {for (final column in schema.columns) column.id};
      final rows = _read<List<Object?>>(data, 'rows');
      rowCount += rows.length;
      if (rowCount > _maxRows) throw const FormatException('表格行数过多');
      final table = TableDocument(
        sessionId: sessionId,
        tableId: id,
        schema: schema,
        revision: _read<int>(data, 'revision'),
        rows: [for (final row in rows) _decodeRow(row, keys)],
      );
      table.validate();
      result.add(table);
    }
    return List.unmodifiable(result);
  }

  Map<String, Object?> _encodeSchema(TableSchema schema) => {
    'id': schema.id,
    'name': schema.name,
    'columns': [
      for (final column in schema.columns)
        {
          'id': column.id,
          'name': column.name,
          'type': column.type.name,
          'defaultValue': column.defaultValue,
          'required': column.required,
          'unique': column.unique,
        },
    ],
    'primaryKeyColumn': schema.primaryKeyColumn,
    'promptTemplate': schema.promptTemplate,
    'injectionPosition': schema.injectionPosition.name,
    'injectionDepth': schema.injectionDepth,
    'injectionOrder': schema.injectionOrder,
    'tokenBudget': schema.tokenBudget,
    'enabled': schema.enabled,
  };

  TableSchema _decodeSchema(Object? value) {
    final data = _object(value, {
      'id',
      'name',
      'columns',
      'primaryKeyColumn',
      'promptTemplate',
      'injectionPosition',
      'injectionDepth',
      'injectionOrder',
      'tokenBudget',
      'enabled',
    }, '表结构');
    return TableSchema(
      id: _read<String>(data, 'id'),
      name: _read<String>(data, 'name'),
      columns: [
        for (final column in _read<List<Object?>>(data, 'columns'))
          _decodeColumn(column),
      ],
      primaryKeyColumn: _read<String?>(data, 'primaryKeyColumn'),
      promptTemplate: _read<String>(data, 'promptTemplate'),
      injectionPosition: _readEnum(
        TableInjectionPosition.values,
        data,
        'injectionPosition',
      ),
      injectionDepth: _read<int>(data, 'injectionDepth'),
      injectionOrder: _read<int>(data, 'injectionOrder'),
      tokenBudget: _read<int>(data, 'tokenBudget'),
      enabled: _read<bool>(data, 'enabled'),
    );
  }

  TableColumn _decodeColumn(Object? value) {
    final data = _object(value, {
      'id',
      'name',
      'type',
      'defaultValue',
      'required',
      'unique',
    }, '列');
    return TableColumn(
      id: _read<String>(data, 'id'),
      name: _read<String>(data, 'name'),
      type: _readEnum(TableColumnType.values, data, 'type'),
      defaultValue: data['defaultValue'],
      required: _read<bool>(data, 'required'),
      unique: _read<bool>(data, 'unique'),
    );
  }

  TableRowRecord _decodeRow(Object? value, Set<String> columns) {
    final data = _object(value, {
      'rowId',
      'cells',
      'sourceMessageId',
      'sourceSwipeIndex',
      'updatedAt',
    }, '行');
    final stamp = _read<String>(data, 'updatedAt');
    final updatedAt = DateTime.tryParse(stamp);
    if (updatedAt == null ||
        !updatedAt.isUtc ||
        updatedAt.toIso8601String() != stamp) {
      throw const FormatException('更新时间必须是标准 UTC 时间');
    }
    return TableRowRecord(
      rowId: _read<String>(data, 'rowId'),
      cells: _object(data['cells'], columns, '单元格'),
      sourceMessageId: _read<String?>(data, 'sourceMessageId'),
      sourceSwipeIndex: _read<int?>(data, 'sourceSwipeIndex'),
      updatedAt: updatedAt,
    );
  }

  /// CSV 只交换行的单元格；ID、来源及修订号用 JSON 交换。
  String encodeCsv(TableDocument table) {
    table.validate();
    final columns = table.schema.columns;
    final out = StringBuffer()
      ..write(columns.map((column) => _quote(column.id)).join(','))
      ..write('\r\n');
    for (final row in table.rows) {
      out.write(
        columns
            .map((column) {
              final value = row.cells[column.id];
              return value == null ? '' : _quote(value.toString());
            })
            .join(','),
      );
      out.write('\r\n');
    }
    final text = out.toString();
    _checkSize(text);
    return text;
  }

  /// 未加引号的空字段是 null；`""` 保留为空字符串。表头须覆盖全部列。
  List<Map<String, Object?>> decodeCsv(String text, TableSchema schema) {
    _checkSize(text);
    schema.validate();
    final records = _csvRecords(text, 64).iterator;
    final header = _readCsvHeader(records);
    final known = schema.columns.map((column) => column.id).toSet();
    final unknown = header.where((id) => !known.contains(id)).toList();
    final missing = known.difference(header.toSet());
    if (unknown.isNotEmpty || missing.isNotEmpty) {
      throw FormatException(
        [
          if (unknown.isNotEmpty) 'CSV 未知列：${unknown.join('、')}',
          if (missing.isNotEmpty) 'CSV 缺少列：${missing.join('、')}',
        ].join('；'),
      );
    }
    return _decodeCsvRows(records, header, schema);
  }

  /// 用 CSV 表头创建文本列；交换完整列类型与约束请使用 JSON。
  TableDocument decodeCsvAsNewTable(
    String text, {
    required String sessionId,
    required String tableId,
    required String name,
    required String Function() newRowId,
    required DateTime updatedAt,
  }) {
    _checkSize(text);
    final records = _csvRecords(text, 64).iterator;
    final header = _readCsvHeader(records);
    final schema = TableSchema(
      id: tableId,
      name: name,
      columns: [
        for (final id in header)
          TableColumn(id: id, name: id, type: TableColumnType.text),
      ],
    )..validate();
    final cells = _decodeCsvRows(records, header, schema);
    return TableDocument(
      sessionId: sessionId,
      tableId: tableId,
      schema: schema,
      revision: 1,
      rows: [
        for (final row in cells)
          TableRowRecord(rowId: newRowId(), cells: row, updatedAt: updatedAt),
      ],
    )..validate();
  }

  List<String> _readCsvHeader(Iterator<List<_CsvField>> records) {
    if (!records.moveNext()) throw const FormatException('CSV 没有表头');
    final seen = <String>{};
    return [
      for (final field in records.current)
        if (field.text.trim().isEmpty)
          throw const FormatException('CSV 表头包含空列名')
        else if (!seen.add(field.text))
          throw FormatException('CSV 表头列重复：${field.text}')
        else
          field.text,
    ];
  }

  List<Map<String, Object?>> _decodeCsvRows(
    Iterator<List<_CsvField>> records,
    List<String> header,
    TableSchema schema,
  ) {
    final columns = header.map(schema.column).toList();
    final rows = <Map<String, Object?>>[];
    var record = 1;
    while (records.moveNext()) {
      record++;
      if (rows.length >= _maxRows) throw const FormatException('CSV 行数过多');
      final fields = records.current;
      if (fields.length != columns.length) {
        throw FormatException('CSV 第 $record 条记录的列数不匹配');
      }
      try {
        final cells = {
          for (var i = 0; i < columns.length; i++)
            columns[i].id: !fields[i].quoted && fields[i].text.isEmpty
                ? null
                : parseCell(columns[i], fields[i].text),
        };
        schema.validateCells(cells);
        rows.add(Map.unmodifiable(cells));
      } on FormatException catch (error) {
        throw FormatException('CSV 第 $record 条记录：${error.message}');
      }
    }
    try {
      schema.validateUniqueCells(rows);
    } on FormatException catch (error) {
      throw FormatException('CSV 行冲突：${error.message}');
    }
    return List.unmodifiable(rows);
  }

  Object parseCell(TableColumn column, String text) {
    final Object? value = switch (column.type) {
      TableColumnType.text => text,
      TableColumnType.number =>
        _decimal.stringMatch(text) == text ? num.tryParse(text) : null,
      TableColumnType.boolean => switch (text) {
        'true' => true,
        'false' => false,
        _ => null,
      },
    };
    if (value == null) throw FormatException('“${column.name}”的值与列类型不符');
    column.validateType(value);
    return value;
  }
}

final _decimal = RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$');

Map<String, Object?> _object(Object? value, Set<String> keys, String label) {
  if (value is! Map<String, Object?> ||
      value.length != keys.length ||
      !keys.every(value.containsKey)) {
    throw FormatException('$label 的字段不符合 tables@1');
  }
  return value;
}

T _read<T>(Map<String, Object?> data, String key) {
  final value = data[key];
  if (value is! T) throw FormatException('字段 $key 的类型无效');
  return value;
}

T _readEnum<T extends Enum>(
  List<T> values,
  Map<String, Object?> data,
  String key,
) {
  final name = _read<String>(data, key);
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw FormatException('字段 $key 的选项无效');
}

void _checkSize(String text) {
  if (text.length > TableExchangeCodec.maxExchangeBytes ||
      utf8.encode(text).length > TableExchangeCodec.maxExchangeBytes) {
    throw const FormatException('表格交换数据不能超过 1 MiB');
  }
}

/// Dart 的 JSON 解码会覆盖重名成员；先识别对象成员并限制嵌套层数。
void _checkJsonMembers(String text) {
  final stack = <Set<String>?>[];
  for (var i = 0; i < text.length; i++) {
    switch (text.codeUnitAt(i)) {
      case 0x7b: // {
        stack.add(<String>{});
      case 0x5b: // [
        stack.add(null);
      case 0x7d: // }
      case 0x5d: // ]
        if (stack.isEmpty) throw const FormatException('JSON 结构无效');
        stack.removeLast();
      case 0x22: // "
        final start = i++;
        while (i < text.length && text.codeUnitAt(i) != 0x22) {
          i += text.codeUnitAt(i) == 0x5c ? 2 : 1;
        }
        if (i >= text.length) throw const FormatException('JSON 字符串未闭合');
        final members = stack.isEmpty ? null : stack.last;
        if (members == null) break;
        var after = i + 1;
        while (after < text.length &&
            const [0x20, 0x09, 0x0a, 0x0d].contains(text.codeUnitAt(after))) {
          after++;
        }
        if (after < text.length && text.codeUnitAt(after) == 0x3a) {
          final key = jsonDecode(text.substring(start, i + 1)) as String;
          if (!members.add(key)) throw const FormatException('JSON 字段重复');
        }
    }
    if (stack.length > 16) throw const FormatException('JSON 嵌套层数过多');
  }
}

final _csvSpecial = RegExp('[,"\r\n]');

String _quote(String text) =>
    text.isEmpty || text.startsWith('\ufeff') || text.contains(_csvSpecial)
    ? '"${text.replaceAll('"', '""')}"'
    : text;

typedef _CsvField = ({String text, bool quoted});

/// 输出使用 CRLF；粘贴时也接受 LF。引号内的换行原样保留。
Iterable<List<_CsvField>> _csvRecords(String input, int maxFields) sync* {
  var index = input.startsWith('\ufeff') ? 1 : 0;
  while (index < input.length) {
    final fields = <_CsvField>[];
    while (true) {
      final quoted = index < input.length && input.codeUnitAt(index) == 0x22;
      final String text;
      if (quoted) {
        final out = StringBuffer();
        var start = ++index;
        while (true) {
          final end = input.indexOf('"', index);
          if (end < 0) throw const FormatException('CSV 引号未闭合');
          out.write(input.substring(start, end));
          index = end + 1;
          if (index == input.length || input.codeUnitAt(index) != 0x22) break;
          out.write('"');
          start = ++index;
        }
        text = out.toString();
      } else {
        final start = index;
        while (index < input.length) {
          final char = input.codeUnitAt(index);
          if (char == 0x2c || char == 0x0d || char == 0x0a) break;
          if (char == 0x22) throw const FormatException('CSV 字段内的引号未转义');
          index++;
        }
        text = input.substring(start, index);
      }
      fields.add((text: text, quoted: quoted));
      if (fields.length > maxFields) {
        throw const FormatException('CSV 记录的列数多于表格');
      }
      if (index == input.length) break;
      switch (input.codeUnitAt(index++)) {
        case 0x2c:
          continue;
        case 0x0a:
          break;
        case 0x0d:
          if (index == input.length || input.codeUnitAt(index++) != 0x0a) {
            throw const FormatException('CSV 行尾应为 CRLF 或 LF');
          }
        default:
          throw const FormatException('CSV 闭合引号后须紧跟分隔符');
      }
      break;
    }
    yield fields;
  }
}
