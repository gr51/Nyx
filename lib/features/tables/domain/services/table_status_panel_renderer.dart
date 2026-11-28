// 将独立面板模板与表格行及聚合数据组合为有界、安全的纯文本或 Markdown。
import '../models/table_row.dart';
import '../models/table_schema.dart';

/// 模板可长期复用，每轮只需传入新快照或 [buildData] 返回的数据。
/// 仅替换原模板中的占位符，不执行表达式，也不再次展开替换值。
final class TableStatusPanelRenderer {
  const TableStatusPanelRenderer({
    this.maxOutputBytes = defaultMaxOutputBytes,
    this.maxPathDepth = 12,
  });

  static const defaultMaxOutputBytes = 64 * 1024;
  static const maxAllowedOutputBytes = 1024 * 1024;
  static const maxAllowedPathDepth = 32;
  static const maxTemplateLength = 65536;
  static const maxAggregateRows = 10000;
  static const maxValueNodes = 8192;

  final int maxOutputBytes;
  final int maxPathDepth;

  /// 路径示例：tableName、rows.0.体力、stats.columns.体力.sum、summary。
  /// 行只暴露列数据；不把会话标识、来源坐标等持久化元数据带入面板。
  Map<String, Object?> buildData(TableDocument table) {
    if (table.rows.length > maxAggregateRows) {
      throw const FormatException('面板表格行数超过汇总上限');
    }
    table.validate();
    final rows = List<Map<String, Object?>>.unmodifiable([
      for (final row in table.rows)
        Map<String, Object?>.unmodifiable(table.schema.prepareCells(row.cells)),
    ]);
    final columns = List<Map<String, Object?>>.unmodifiable([
      for (final column in table.schema.columns)
        Map<String, Object?>.unmodifiable({
          'id': column.id,
          'name': column.name,
          'type': column.type.name,
        }),
    ]);
    final statistics = Map<String, Object?>.unmodifiable({
      for (final column in table.schema.columns)
        column.id: _columnStats(column, rows),
    });
    final summary =
        '${table.schema.name} · ${rows.length} 行 · ${columns.length} 列';
    return Map<String, Object?>.unmodifiable({
      'tableId': table.tableId,
      'tableName': table.schema.name,
      'revision': table.revision,
      'rowCount': rows.length,
      'columns': columns,
      'rows': rows,
      'stats': Map<String, Object?>.unmodifiable({
        'rowCount': rows.length,
        'columnCount': columns.length,
        'columns': statistics,
      }),
      'summary': summary,
      'tableSummary': summary,
    });
  }

  String render({
    required String template,
    required TableDocument table,
    bool markdown = true,
  }) {
    _validateOptions(template);
    if (maxOutputBytes == 0) return '';
    return renderData(
      template: template,
      data: buildData(table),
      markdown: markdown,
    );
  }

  /// 也可渲染调用方提供的嵌套 Map/List 数据，支持中文键和数字列表索引。
  /// 路径以点分隔，键内的点与反斜线分别写成 `\.` 与 `\\`。
  /// 缺失或超深路径保留占位符，显式 null 显示“—”。
  /// Markdown 保留标题、强调、列表等排版；链接、图片和 HTML 均作为文本。
  /// markdown=false 的结果用于纯文本组件，不应交给 HTML/Markdown 执行。
  String renderData({
    required String template,
    required Map<String, Object?> data,
    bool markdown = true,
  }) {
    _validateOptions(template);
    if (maxOutputBytes == 0) return '';
    final out = _PanelWriter(maxOutputBytes, maxPathDepth, markdown);
    var start = 0;
    for (final match in _placeholder.allMatches(template)) {
      out.writeText(template.substring(start, match.start), literal: false);
      if (out.full) return out.text;
      final resolved = _resolve(data, match[1]!.trim());
      if (resolved.found) {
        out.writeValue(resolved.value);
      } else {
        out.writeText(match[0]!, literal: true);
      }
      if (out.full) return out.text;
      start = match.end;
    }
    out.writeText(template.substring(start), literal: false);
    return out.text;
  }

  void _validateOptions(String template) {
    if (maxOutputBytes < 0 ||
        maxOutputBytes > maxAllowedOutputBytes ||
        maxPathDepth < 1 ||
        maxPathDepth > maxAllowedPathDepth ||
        template.length > maxTemplateLength) {
      throw const FormatException('面板模板或输出预算无效');
    }
  }

  Map<String, Object?> _columnStats(
    TableColumn column,
    List<Map<String, Object?>> rows,
  ) {
    var present = 0;
    var trueCount = 0;
    var falseCount = 0;
    var sum = 0.0;
    num? minimum;
    num? maximum;
    final distinct = <String>{};
    for (final row in rows) {
      final value = row[column.id];
      if (value == null) continue;
      present++;
      switch (column.type) {
        case TableColumnType.number:
          final number = value as num;
          sum += number.toDouble();
          if (minimum == null || number < minimum) minimum = number;
          if (maximum == null || number > maximum) maximum = number;
        case TableColumnType.boolean:
          if (value == true) trueCount++;
          if (value == false) falseCount++;
        case TableColumnType.text:
          distinct.add(value as String);
      }
    }
    return Map<String, Object?>.unmodifiable({
      'count': rows.length,
      'nonNullCount': present,
      'nullCount': rows.length - present,
      if (column.type == TableColumnType.number) ...{
        // 浮点溢出不向面板泄漏 Infinity/NaN；空列合计为零，极值/均值为空。
        'sum': sum.isFinite ? sum : null,
        'min': minimum,
        'max': maximum,
        'average': present > 0 && sum.isFinite ? sum / present : null,
      },
      if (column.type == TableColumnType.boolean) ...{
        'trueCount': trueCount,
        'falseCount': falseCount,
      },
      if (column.type == TableColumnType.text) 'distinctCount': distinct.length,
    });
  }

  ({bool found, Object? value}) _resolve(
    Map<String, Object?> root,
    String path,
  ) {
    final segments = <String>[];
    var segment = StringBuffer();
    var escaped = false;
    for (final rune in path.runes) {
      if (escaped) {
        if (rune != 0x2e && rune != 0x5c) return (found: false, value: null);
        segment.writeCharCode(rune);
        escaped = false;
      } else if (rune == 0x5c) {
        escaped = true;
      } else if (rune == 0x2e) {
        if (segment.isEmpty || segments.length >= maxPathDepth - 1) {
          return (found: false, value: null);
        }
        segments.add(segment.toString());
        segment = StringBuffer();
      } else {
        segment.writeCharCode(rune);
      }
    }
    if (escaped || segment.isEmpty) return (found: false, value: null);
    segments.add(segment.toString());
    Object? value = root;
    for (final key in segments) {
      if (value is Map<String, Object?> && value.containsKey(key)) {
        value = value[key];
      } else if (value is List<Object?>) {
        final index = int.tryParse(key);
        if (index == null || index < 0 || index >= value.length) {
          return (found: false, value: null);
        }
        value = value[index];
      } else {
        return (found: false, value: null);
      }
    }
    return (found: true, value: value);
  }
}

// 占位内容长度有界，避免畸形模板的无界路径解析；仅扫描原始模板一次。
final _placeholder = RegExp(r'\{\{([^{}\r\n]{1,512})\}\}');

final class _PanelWriter {
  _PanelWriter(this._remaining, this.maxDepth, this.markdown);

  int _remaining;
  int _nodes = TableStatusPanelRenderer.maxValueNodes;
  final int maxDepth;
  final bool markdown;
  final _buffer = StringBuffer();
  final _ancestors = Set<Object>.identity();

  bool get full => _remaining == 0;
  String get text => _buffer.toString();

  void writeValue(Object? value, [int depth = 0]) {
    if (full) return;
    if (_nodes-- <= 0 || depth >= maxDepth) {
      writeText('…', literal: true);
      return;
    }
    if (value == null || value is num && !value.isFinite) {
      writeText('—', literal: true);
    } else if (value is String || value is num || value is bool) {
      writeText('$value', literal: true);
    } else if (value is List<Object?> || value is Map<String, Object?>) {
      if (!_ancestors.add(value)) {
        writeText('…', literal: true);
        return;
      }
      if (value is List<Object?>) {
        writeText('[', literal: true);
        for (var i = 0; i < value.length && !full; i++) {
          if (i > 0) writeText(', ', literal: true);
          writeValue(value[i], depth + 1);
          if (_nodes <= 0) {
            if (i + 1 < value.length) writeText(', …', literal: true);
            break;
          }
        }
        writeText(']', literal: true);
      } else if (value is Map<String, Object?>) {
        writeText('{', literal: true);
        var first = true;
        for (final entry in value.entries) {
          if (full) break;
          if (!first) writeText(', ', literal: true);
          first = false;
          writeText(entry.key, literal: true);
          writeText(': ', literal: true);
          writeValue(entry.value, depth + 1);
          if (_nodes <= 0) {
            writeText(', …', literal: true);
            break;
          }
        }
        writeText('}', literal: true);
      }
      _ancestors.remove(value);
    } else {
      // 任意对象不调用 toString/toJson，避免把业务对象当模板执行入口。
      writeText('—', literal: true);
    }
  }

  void writeText(String value, {required bool literal}) {
    for (var rune in value.runes) {
      if (full) return;
      if (rune < 0x20 || rune >= 0x7f && rune <= 0x9f) {
        if (literal || rune != 0x09 && rune != 0x0a && rune != 0x0d) {
          rune = 0x20;
        }
      } else if (rune >= 0xd800 && rune <= 0xdfff) {
        rune = 0xfffd;
      }
      var atom = String.fromCharCode(rune);
      if (markdown) {
        atom = switch (rune) {
          0x26 => '&amp;',
          0x3c => '&lt;',
          0x3e => '&gt;',
          _ => atom,
        };
        if (atom.length == 1 &&
            (literal && _isPunctuation(rune) ||
                rune == 0x5c ||
                rune == 0x5b ||
                rune == 0x5d ||
                rune == 0x28 ||
                rune == 0x29 ||
                rune == 0x21)) {
          atom = '\\$atom';
        }
      }
      _addAtom(atom);
    }
  }

  bool _isPunctuation(int rune) =>
      rune >= 0x21 && rune <= 0x2f ||
      rune >= 0x3a && rune <= 0x40 ||
      rune >= 0x5b && rune <= 0x60 ||
      rune >= 0x7b && rune <= 0x7e;

  /// 一个转义串或 Unicode 码点整体写入，截断不留下半个实体或反斜线。
  void _addAtom(String atom) {
    var bytes = 0;
    for (final rune in atom.runes) {
      bytes += rune <= 0x7f
          ? 1
          : rune <= 0x7ff
          ? 2
          : rune <= 0xffff
          ? 3
          : 4;
    }
    if (bytes > _remaining) {
      _remaining = 0;
      return;
    }
    _remaining -= bytes;
    _buffer.write(atom);
  }
}
