import 'package:dio/dio.dart';
import 'package:flutter_sesame/cloud/deepseek.dart';
import 'package:flutter_sesame/cloud/deepseek_budget.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DeepSeek switch', () {
    final budget = DeepSeekBudget.shared;
    tearDown(() => budget.setEnabled(true));

    test('is on by default and remembers being turned off', () async {
      expect(await budget.isEnabled(), isTrue);
      await budget.setEnabled(false);
      expect(await budget.isEnabled(), isFalse);
    });

    test('service refuses every request while off', () async {
      await budget.setEnabled(false);
      // Unroutable address: a request that got through would fail differently.
      final service = DeepSeekService(
        dio: Dio(BaseOptions(baseUrl: 'http://0.0.0.0:1')),
      );
      const messages = [
        {'role': 'user', 'content': 'hi'},
      ];
      await expectLater(
        service.complete(apiKey: 'k', messages: messages),
        throwsA(isA<DeepSeekDisabledException>()),
      );
      await expectLater(
        service.stream(apiKey: 'k', messages: messages).toList(),
        throwsA(isA<DeepSeekDisabledException>()),
      );
      expect(
        DeepSeekService.describeError(const DeepSeekDisabledException()),
        'DeepSeek 已关闭',
      );
    });
  });
}
