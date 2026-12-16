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

  /// null 沿用全部行；空映射只注入无来源消息的手动行。
  /// 过滤仅影响本次提示，不修改快照或持久化记录。
  TablePromptContribution format(
    Iterable<TableDocument> tables, {
    Map<String, int>? activeSwipesByMessageId,
  }) {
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
      final text = _render(
        table,
        activeSwipesByMessageId: activeSwipesByMessageId,
      );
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
  String _render(
    TableDocument table, {
    Map<String, int>? activeSwipesByMessageId,
  }) {
    final schema = table.schema;
    final rows = table.rows
        .where((row) => _isActive(row, activeSwipesByMessageId))
        .toList();
    if (rows.isEmpty || schema.tokenBudget == 0) return '';
    final template = schema.promptTemplate;
    final out = _Utf8Buffer(schema.tokenBudget);
    var start = 0;
    for (final match in _placeholders.allMatches(template)) {
      if (!out.add(template.substring(start, match.start))) return out.text;
      switch (match[1]) {
        case 'tableId':
          if (!out.add(table.tableId)) return out.text;
        case 'tableName':
          if (!out.add(schema.name)) return out.text;
        case 'columns':
          if (!out.add(
            jsonEncode({
              for (final column in schema.columns) column.id: column.name,
            }),
            atomic: true,
          )) {
            return out.text;
          }
        case 'rows':
          for (var index = 0; index < rows.length; index++) {
            final rowText = jsonEncode(schema.prepareCells(rows[index].cells));
            final separator = index == 0 ? '' : '\n';
            if (!out.add('$separator$rowText', atomic: true)) {
              return out.text;
            }
          }
      }
      start = match.end;
    }
    out.add(template.substring(start));
    return out.text;
  }

  bool _isActive(TableRowRecord row, Map<String, int>? activeSwipes) {
    if (activeSwipes == null || row.sourceMessageId == null) return true;
    final selectedSwipe = activeSwipes[row.sourceMessageId];
    if (selectedSwipe == null) return false;
    return row.sourceSwipeIndex == null ||
        row.sourceSwipeIndex == selectedSwipe;
  }
}

final _placeholders = RegExp(r'\{\{(tableId|tableName|columns|rows)\}\}');

final class _Utf8Buffer {
  _Utf8Buffer(this._remaining);

  int _remaining;
  final _chunks = <({String text, int bytes})>[];
  String get text => _chunks.map((chunk) => chunk.text).join().trim();

  bool add(String value, {bool atomic = false}) {
    if (value.isEmpty) return true;
    final bytes = utf8.encode(value).length;
    if (bytes <= _remaining) {
      _chunks.add((text: value, bytes: bytes));
      _remaining -= bytes;
      return true;
    }
    // 裁剪时保留整行 JSON。预算已满时释放最后一段，留出可见标记。
    if (_remaining == 0) _remaining += _chunks.removeLast().bytes;
    final separator = atomic && value.startsWith('\n') && _chunks.isNotEmpty
        ? '\n'
        : '';
    final marker = [
      '$separator…（预算已裁剪）',
      '$separator[截断]',
      '$separator…',
      '…',
      '.',
    ].firstWhere((item) => utf8.encode(item).length <= _remaining);
    final markerBytes = utf8.encode(marker).length;
    if (!atomic) {
      final prefix = StringBuffer();
      var room = _remaining - markerBytes;
      for (final rune in value.runes) {
        final width = rune <= 0x7f
            ? 1
            : rune <= 0x7ff
            ? 2
            : rune <= 0xffff
            ? 3
            : 4;
        if (width > room) break;
        room -= width;
        prefix.writeCharCode(rune);
      }
      _chunks.add((
        text: prefix.toString(),
        bytes: _remaining - markerBytes - room,
      ));
    }
    _chunks.add((text: marker, bytes: markerBytes));
    return false;
  }
}
