// 验证 EJS 子集的分支、插值、安全拒绝和资源上限回退。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/services/template_evaluator.dart';

void main() {
  const evaluator = TemplateEvaluator();
  test('evaluates conditions, operators, and getvar', () {
    expect(
      evaluator.evaluate(
        "<% if (level >= 2 && enabled) { %>yes<% } else if (level == 1) { %>one<% } else { %>no<% } %>",
        {'level': 3, 'enabled': true},
      ),
      'yes',
    );
    expect(
      evaluator.evaluate("<%= getvar('name') %>|<%= name %>", {'name': 'Mira'}),
      'Mira|Mira',
    );
  });
  test('escapes output and rejects unsafe property names', () {
    expect(
      evaluator.evaluate('<%= value %>', {'value': '<b>&'}),
      '&lt;b&gt;&amp;',
    );
    expect(
      evaluator.evaluate('<%- value %>', {'value': '<b>&'}),
      '<b>&',
    );
    const attack = "<%= getvar('__proto__') %>";
    expect(evaluator.evaluate(attack, {}), attack);
    const code = '<%= (() => 1)() %>';
    expect(evaluator.evaluate(code, {}), code);
  });
  test('returns source on malformed syntax or exceeded limits', () {
    const malformed = '<% if (true) { %>oops';
    expect(evaluator.evaluate(malformed, {}), malformed);
    const tooMany = TemplateEvaluator(maxNodes: 1);
    const source = '<%= 1 %><%= 2 %>';
    expect(tooMany.evaluate(source, {}), source);
  });
}
