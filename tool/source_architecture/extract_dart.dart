// 解析生产 Dart 源码的真实声明、导入和静态调用，供文件级架构图生成器使用。
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln('用法：extract_dart.dart <项目根目录> <文件清单 JSON> <输出 JSON>');
    exitCode = 64;
    return;
  }
  final root = p.normalize(p.absolute(args[0]));
  final paths = (jsonDecode(File(args[1]).readAsStringSync()) as List)
      .cast<String>();
  final dartPaths = paths.where((path) => path.endsWith('.dart')).toList();
  final collection = AnalysisContextCollection(
    includedPaths: [
      for (final path in dartPaths) p.normalize(p.join(root, path)),
    ],
  );
  final output = <String, Object?>{};
  var count = 0;
  try {
    for (final path in dartPaths) {
      final absolute = p.normalize(p.join(root, path));
      final session = collection.contextFor(absolute).currentSession;
      final result = await session.getResolvedUnit(absolute);
      if (result is! ResolvedUnitResult) {
        output[path] = {'status': result.runtimeType.toString()};
        continue;
      }
      final visitor = _FileVisitor(root, path, result);
      result.unit.accept(visitor);
      final declarations = <Map<String, Object?>>[];
      void collect(Fragment fragment, String parent) {
        final element = fragment.element;
        final kind = element.kind.toString().split('.').last;
        final hasDeclaration =
            fragment.nameOffset != null ||
            (element is ConstructorElement && element.isOriginDeclaration);
        if (hasDeclaration &&
            !const {
              'PARAMETER',
              'LOCAL_VARIABLE',
              'TYPE_PARAMETER',
              'PREFIX',
              'LABEL',
            }.contains(kind)) {
          final name = fragment.name ?? element.displayName;
          final doc = (fragment.documentationComment ?? '')
              .replaceAll(RegExp(r'^\s*///?\s?', multiLine: true), '')
              .replaceAll(RegExp(r'/\*\*?|\*/'), '')
              .trim();
          declarations.add({
            'name': name,
            'qualified': parent.isEmpty ? name : '$parent.$name',
            'kind': kind,
            'signature': element.displayString(
              includePositionalParameterNames: true,
            ),
            'line': result.lineInfo.getLocation(fragment.offset).lineNumber,
            if (doc.isNotEmpty)
              'doc': doc.length > 700 ? '${doc.substring(0, 700)}…' : doc,
          });
          if (const {
            'CLASS',
            'MIXIN',
            'ENUM',
            'EXTENSION',
            'EXTENSION_TYPE',
          }.contains(kind)) {
            for (final child in fragment.children) {
              collect(child, parent.isEmpty ? name : '$parent.$name');
            }
          }
        }
      }

      for (final fragment in result.libraryFragment.children) {
        collect(fragment, '');
      }
      declarations.sort(
        (a, b) => (a['line'] as int).compareTo(b['line'] as int),
      );
      final directives = <Map<String, Object?>>[];
      for (final directive in result.unit.directives) {
        if (directive is UriBasedDirective) {
          directives.add({
            'kind': directive is ImportDirective
                ? 'import'
                : directive is ExportDirective
                ? 'export'
                : 'part',
            'uri': directive.uri.stringValue,
            'line': result.lineInfo.getLocation(directive.offset).lineNumber,
          });
          if (directive is NamespaceDirective) {
            for (final conditional in directive.configurations) {
              directives.add({
                'kind': 'conditional-import',
                'uri': conditional.uri.stringValue,
                'line': result.lineInfo
                    .getLocation(conditional.offset)
                    .lineNumber,
              });
            }
          }
        } else if (directive is PartOfDirective) {
          directives.add({
            'kind': 'part-of',
            'uri': directive.uri?.stringValue,
            'libraryPath': p
                .relative(
                  result.libraryElement.firstFragment.source.fullName,
                  from: root,
                )
                .replaceAll('\\', '/'),
            'line': result.lineInfo.getLocation(directive.offset).lineNumber,
          });
        }
      }
      output[path] = {
        'status': 'resolved',
        'declarations': declarations,
        'directives': directives,
        'references': visitor.references.values.toList(),
        'unresolvedInvocations': visitor.unresolvedInvocations,
      };
      count++;
      if (count % 100 == 0) {
        stderr.writeln('已解析 $count / ${dartPaths.length} 个 Dart 文件');
      }
    }
    File(args[2]).writeAsStringSync(jsonEncode(output));
    stdout.writeln('Dart 已解析：$count / ${dartPaths.length}');
  } finally {
    await collection.dispose();
  }
}

final class _FileVisitor extends RecursiveAstVisitor<void> {
  _FileVisitor(this.root, this.path, this.result);
  final String root;
  final String path;
  final ResolvedUnitResult result;
  final references = <String, Map<String, Object?>>{};
  var unresolvedInvocations = 0;

  void add(Element? element, AstNode node, String kind) {
    if (element == null) {
      if (kind == 'call' || kind == 'construct') unresolvedInvocations++;
      return;
    }
    final source = element.firstFragment.libraryFragment?.source;
    if (source == null || !p.isWithin(root, source.fullName)) return;
    final target = p
        .relative(source.fullName, from: root)
        .replaceAll('\\', '/');
    final owner = element.enclosingElement;
    final symbol = element is ConstructorElement
        ? element.displayName
        : owner is InterfaceElement || owner is ExtensionElement
        ? '${owner!.displayName}.${element.displayName}'
        : element.displayName;
    final key = '$target|$kind|$symbol';
    final entry = references.putIfAbsent(
      key,
      () => {
        'target': target,
        'kind': kind,
        'symbol': symbol,
        'count': 0,
        'lines': <int>[],
      },
    );
    entry['count'] = (entry['count'] as int) + 1;
    final lines = entry['lines'] as List<int>;
    final line = result.lineInfo.getLocation(node.offset).lineNumber;
    if (lines.length < 16 && !lines.contains(line)) lines.add(line);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    add(node.methodName.element, node, 'call');
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    add(node.constructorName.element, node, 'construct');
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitNamedType(NamedType node) {
    final parent = node.parent;
    final kind =
        parent is ExtendsClause ||
            parent is ImplementsClause ||
            parent is WithClause ||
            parent is MixinOnClause
        ? 'inherit'
        : 'type';
    add(node.element, node, kind);
    super.visitNamedType(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (!node.inDeclarationContext()) {
      final parent = node.parent;
      if (!(parent is MethodInvocation && identical(parent.methodName, node))) {
        final element = node.element;
        add(
          element,
          node,
          element is ExecutableElement && element is! PropertyAccessorElement
              ? 'callback'
              : 'reference',
        );
      }
    }
    super.visitSimpleIdentifier(node);
  }
}
