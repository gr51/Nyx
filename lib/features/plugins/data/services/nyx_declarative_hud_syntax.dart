// 从插件声明的字面量变量宏提取有界静态 HUD，不运行模板脚本或动态表达式。
part of 'nyx_declarative_extensions.dart';

final class _MacroHudSource implements NativeStatusHudSource {
  const _MacroHudSource(
    this.id,
    this.prefix,
    this.ownershipPrefix,
    this.suffix,
    this.pathPrefix,
    this.pathSeparators,
    this.labelSeparators,
    this.ignoreCase,
  );

  @override
  final String id;
  final String prefix;
  final String ownershipPrefix;
  final String suffix;
  final String pathPrefix;
  final List<String> pathSeparators;
  final List<String> labelSeparators;
  final bool ignoreCase;

  static _MacroHudSource read(String id, Object? value) {
    final data = _object(value, {
      'prefix',
      'ownershipPrefix',
      'suffix',
      'pathPrefix',
      'pathSeparators',
      'labelSeparators',
      'ignoreCase',
    });
    final pathSeparators = _syntaxStringList(data['pathSeparators'], 8, 8);
    final labelSeparators = _syntaxStringList(data['labelSeparators'], 8, 8);
    if (pathSeparators.isEmpty || labelSeparators.isEmpty) {
      throw const FormatException('Expected macro separators');
    }
    return _MacroHudSource(
      id,
      _string(data['prefix'], 128),
      _optionalString(data, 'ownershipPrefix', 128) ??
          _string(data['prefix'], 128),
      _string(data['suffix'], 128),
      _string(data['pathPrefix'], 128),
      pathSeparators,
      labelSeparators,
      _boolean(data, 'ignoreCase'),
    );
  }

  int _find(String source, String text, [int at = 0]) => ignoreCase
      ? RegExp(
              RegExp.escape(text),
              caseSensitive: false,
            ).allMatches(source, at).firstOrNull?.start ??
            -1
      : source.indexOf(text, at);

  @override
  bool ownsReplacement(String text) {
    var at = 0;
    while (true) {
      at = _find(text, ownershipPrefix, at);
      if (at < 0) return false;
      final start = at + ownershipPrefix.length;
      if (pathSeparators.any(
        (separator) => _find(text, '$pathPrefix$separator', start) == start,
      )) {
        return true;
      }
      at = start;
    }
  }

  @override
  List<NyxCardStatusHudItem>? parse(String source) {
    if (source.length > 8192) return null;
    final labelStops = labelSeparators.map(RegExp.escape).join();
    final separatorPattern = pathSeparators.map(RegExp.escape).join('|');
    final labels = labelSeparators.map(RegExp.escape).join('|');
    final pattern = RegExp(
      '([^\\r\\n$labelStops]{1,80})\\s*(?:$labels)\\s*'
      '${RegExp.escape(prefix)}${RegExp.escape(pathPrefix)}'
      '(?:$separatorPattern)([^{}]+)${RegExp.escape(suffix)}',
      caseSensitive: !ignoreCase,
    );
    final items = <NyxCardStatusHudItem>[];
    final seen = <String>{};
    for (final match in pattern.allMatches(source)) {
      final label = match[1]!.trim();
      var path = match[2]!.trim();
      if (path.startsWith('$pathPrefix.')) {
        path = path.substring(pathPrefix.length + 1);
      }
      if (label.isEmpty ||
          !NyxCardStatusHudItem.isValidKey(path) ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(label) ||
          !seen.add(path)) {
        continue;
      }
      items.add(NyxCardStatusHudItem(key: path, label: label));
      if (items.length >= NyxCardNativeBlueprint.maxStatusHudItems) break;
    }
    return items.isEmpty ? null : List.unmodifiable(items);
  }
}
