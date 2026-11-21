import 'package:flutter_test/flutter_test.dart';
import 'package:yetan/main.dart';

void main() {
  testWidgets('shows the Yetan app shell', (tester) async {
    await tester.pumpWidget(const YetanApp());
    expect(find.text('角色库'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
