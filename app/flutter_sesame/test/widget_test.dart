import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_sesame/main.dart';

void main() {
  testWidgets('shows the Sesame remote control', (tester) async {
    await tester.pumpWidget(const SesameApp());
    expect(find.text('Sesame 机器人'), findsOneWidget);
    expect(find.text('紧急停止'), findsOneWidget);
    expect(find.text('机器人地址'), findsOneWidget);
  });
}
