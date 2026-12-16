// 复用 ST 原文中未编辑的 JSON 片段，避免未知数字、转义和空白被重新编码。
import 'dart:convert';

/// Both trees must come from the bounded ST codec. The original text remains
/// authoritative for every subtree whose decoded value has not changed.
String writeStPresetChanges(
  String source,
  Map<String, dynamic> original,
  Map<String, dynamic> edited, {
  Map<String, String> orderTemplates = const {},
}) {
  final root = _Reader(source).read(original);
  final writer = _Writer(source, orderTemplates);
  return '${source.substring(0, root.start)}${writer.write(root, edited)}'
      '${source.substring(root.end)}';
}

final class _Node {
  const _Node(this.start, this.end, this.value, {this.members, this.elements});

  final int start;
  final int end;
  final Object? value;
  final Map<String, _Member>? members;
  final List<_Node>? elements;
}

final class _Member {
  const _Member(this.start, this.value);

  final int start;
  final _Node value;
}

final class _Writer {
  const _Writer(this.source, this.orderTemplates);

  final String source;
  final Map<String, String> orderTemplates;

  String write(_Node node, Object? value) {
    if (_same(node.value, value)) {
      return source.substring(node.start, node.end);
    }
    final members = node.members;
    if (value is Map<String, dynamic> && members != null) {
      if (value.length == members.length &&
          value.keys.every(members.containsKey)) {
        return _replace(node, [
          for (final entry in members.entries)
            (entry.value.value, write(entry.value.value, value[entry.key])),
        ]);
      }
      return '{${[
        for (final entry in value.entries)
          if (members[entry.key] case final member?)
            '${source.substring(member.start, member.value.start)}'
                '${write(member.value, entry.value)}'
          else
            '${jsonEncode(entry.key)}:${jsonEncode(entry.value)}',
      ].join(',')}}';
    }
    final elements = node.elements;
    if (value is List && elements != null) {
      final used = <_Node>{};
      final replacements = <String>[];
      for (final item in value) {
        _Node? match;
        for (final candidate in elements) {
          if (!used.contains(candidate) && _same(candidate.value, item)) {
            match = candidate;
            break;
          }
        }
        if (match == null && item is Map<String, dynamic>) {
          for (final key in ['identifier', 'character_id']) {
            if (!item.containsKey(key)) {
              continue;
            }
            final candidates = elements.where((candidate) {
              final before = candidate.value;
              return !used.contains(candidate) &&
                  before is Map<String, dynamic> &&
                  before.containsKey(key) &&
                  _same(before[key], item[key]);
            }).toList();
            if (candidates.length == 1) {
              match = candidates.single;
            }
            break;
          }
          final template = item.containsKey('character_id')
              ? orderTemplates['${item['character_id']}']
              : null;
          if (match == null && template != null) {
            for (final candidate in elements) {
              final before = candidate.value;
              if (before is Map<String, dynamic> &&
                  before.containsKey('character_id') &&
                  '${before['character_id']}' == template) {
                match = candidate;
                break;
              }
            }
          }
        }
        if (match == null) {
          replacements.add(jsonEncode(item));
        } else {
          used.add(match);
          replacements.add(write(match, item));
        }
      }
      if (value.length == elements.length) {
        return _replace(node, [
          for (var index = 0; index < elements.length; index++)
            (elements[index], replacements[index]),
        ]);
      }
      return '[${replacements.join(',')}]';
    }
    return jsonEncode(value);
  }

  String _replace(_Node node, List<(_Node, String)> replacements) {
    final result = StringBuffer();
    var offset = node.start;
    for (final (child, replacement) in replacements) {
      result
        ..write(source.substring(offset, child.start))
        ..write(replacement);
      offset = child.end;
    }
    result.write(source.substring(offset, node.end));
    return result.toString();
  }
}

bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

/// A span reader, not another JSON validator: the codec has already checked
/// duplicate keys, syntax, depth and size before this private traversal.
final class _Reader {
  _Reader(this.source) : offset = source.startsWith('\uFEFF') ? 1 : 0;

  final String source;
  int offset;

  _Node read(Object? value) {
    _space();
    final start = offset;
    if (value is Map<String, dynamic>) {
      _need('{');
      final members = <String, _Member>{};
      _space();
      while (source.codeUnitAt(offset) != 125) {
        final keyStart = offset;
        final key = _string();
        _need(':');
        members[key] = _Member(keyStart, read(value[key]));
        _space();
        if (source.codeUnitAt(offset) != 44) {
          break;
        }
        offset++;
        _space();
      }
      _need('}');
      return _Node(start, offset, value, members: members);
    }
    if (value is List) {
      _need('[');
      final elements = <_Node>[];
      for (var index = 0; index < value.length; index++) {
        if (index > 0) {
          _need(',');
        }
        elements.add(read(value[index]));
      }
      _need(']');
      return _Node(start, offset, value, elements: elements);
    }
    if (value is String) {
      _string();
    } else {
      while (offset < source.length &&
          ![9, 10, 13, 32, 44, 93, 125].contains(source.codeUnitAt(offset))) {
        offset++;
      }
    }
    return _Node(start, offset, value);
  }

  String _string() {
    _space();
    final start = offset;
    _need('"');
    while (offset < source.length) {
      final character = source.codeUnitAt(offset++);
      if (character == 92) {
        offset++;
      } else if (character == 34) {
        return jsonDecode(source.substring(start, offset)) as String;
      }
    }
    throw const FormatException();
  }

  void _space() {
    while (offset < source.length &&
        [9, 10, 13, 32].contains(source.codeUnitAt(offset))) {
      offset++;
    }
  }

  void _need(String token) {
    _space();
    if (!source.startsWith(token, offset)) {
      throw const FormatException();
    }
    offset += token.length;
  }
}
