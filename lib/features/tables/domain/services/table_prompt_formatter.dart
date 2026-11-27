// 将启用的会话表格按配置装入系统提示或指定深度，并限制 UTF-8 字节数。
import 'dart:convert';

import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/stories/domain/services/chat_prompt_parts.dart';

import '../models/table_row.dart';
import '../models/table_schema.dart';

typedef TablePromptContribution = ({
  String systemText,
  List<DepthNote> depthNotes,
});

final class TablePromptFormatter {
  const TablePromptFormatter();

  TablePromptContribution format(Iterable<TableDocument> tables) {
    final enabled = tables.where((table) => table.schema.enabled).toList()
      ..sort((a, b) {
        final order = a.schema.injectionOrder.compareTo(
          b.schema.injectionOrder,
        );
        return order == 0 ? a.tableId.compareTo(b.tableId) : order;
      });
    final system = <String>[];
    final notes = <DepthNote>[];
    for (final table in enabled) {
      table.schema.validate();
      final text = _render(table);
      if (text.isEmpty) continue;
      switch (table.schema.injectionPosition) {
        case TableInjectionPosition.system:
          system.add(text);
        case TableInjectionPosition.atDepth:
          notes.add((
            depth: table.schema.injectionDepth,
            order: table.schema.injectionOrder,
            role: PromptRole.system,
            text: text,
          ));
      }
    }
    return (
      systemText: system.join('\n'),
      depthNotes: List.unmodifiable(notes),
    );
  }

  /// 模板支持表 ID、表名、列 ID 到列名的 JSON 和每行一条 JSON 记录。
  /// 插入的单元格内容不会再次作为模板求值。
  String _render(TableDocument table) {
    final schema = table.schema;
    final template = schema.promptTemplate;
    final out = _Utf8Buffer(schema.tokenBudget);
    var start = 0;
    for (final match in _placeholders.allMatches(template)) {
      if (!out.add(template.substring(start, match.start))) break;
      switch (match[1]) {
        case 'tableId':
          out.add(table.tableId);
        case 'tableName':
          out.add(schema.name);
        case 'columns':
          out.add(
            jsonEncode({
              for (final column in schema.columns) column.id: column.name,
            }),
          );
        case 'rows':
          var first = true;
          for (final row in table.rows) {
            if (out.full || (!first && !out.add('\n'))) break;
            if (!out.add(jsonEncode(schema.prepareCells(row.cells)))) break;
            first = false;
          }
      }
      if (out.full) return out.text;
      start = match.end;
    }
    if (!out.full) out.add(template.substring(start));
    return out.text;
  }
}

final _placeholders = RegExp(r'\{\{(tableId|tableName|columns|rows)\}\}');

final class _Utf8Buffer {
  _Utf8Buffer(this._remaining);

  int _remaining;
  final _buffer = StringBuffer();

  bool get full => _remaining == 0;
  String get text => _buffer.toString().trim();

  bool add(String value) {
    for (final rune in value.runes) {
      final width = rune <= 0x7f
          ? 1
          : rune <= 0x7ff
          ? 2
          : rune <= 0xffff
          ? 3
          : 4;
      if (width > _remaining) {
        _remaining = 0;
        return false;
      }
      _remaining -= width;
      _buffer.writeCharCode(rune);
    }
    return true;
  }
}
