// 验证连接地址的危险网段、数字别名、路径和外部配置私网隔离边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_validation.dart';

void main() {
  test('元数据链路本地组播保留网段和数字别名在联网前拒绝', () {
    for (final host in [
      '169.254.169.254', '0.0.0.0', '100.100.100.200', '198.18.0.1',
      '224.0.0.1', '255.255.255.255', '[::]', '[fe80::1]', '[ff02::1]',
      '[::ffff:169.254.169.254]', '[::ffff:100.100.100.200]', '[::127.0.0.1]',
      '0x7f000001', '0x7f.0.0.1', '2130706433', '127.1', '0177.0.0.1',
      'metadata.google.internal', 'instance-data',
      'metadata.google.internal.', 'instance-data.',
    ]) {
      expect(() => ModelConnectionValidation.normalizeBaseUrl('https://$host/v1'),
        throwsA(isA<ModelConnectionFailure>()
          .having((error) => error.kind, 'kind', ModelConnectionFailureKind.invalidAddress)));
    }
  });

  test('显式本地连接仍可用，便携交换不接收私网与本地主机', () {
    for (final host in [
      'localhost', '127.0.0.1', '10.0.0.1', '172.16.0.1', '192.168.1.1',
      '[::1]', '[fd00::1]', '[::ffff:192.168.1.1]',
    ]) {
      expect(ModelConnectionValidation.normalizeBaseUrl('http://$host/v1'),
        'http://$host/v1');
      expect(() => ModelConnectionValidation.normalizePublicBaseUrl('https://$host/v1'),
        throwsA(isA<ModelConnectionFailure>()));
    }
    for (final host in ['localhost.', 'router', 'router.local', 'api.localhost', 'api.internal']) {
      expect(() => ModelConnectionValidation.normalizePublicBaseUrl('https://$host/v1'),
        throwsA(isA<ModelConnectionFailure>()));
    }
    expect(ModelConnectionValidation.normalizePublicBaseUrl('https://example.invalid/v1'),
      'https://example.invalid/v1');
  });

  test('拒绝认证查询片段控制字符路径穿越及非法端口且错误不含地址', () {
    for (final address in [
      'https://user:private-secret@example.invalid/v1',
      'https://example.invalid/v1?key=private-secret',
      'https://example.invalid/v1#private-secret',
      'https://example.invalid:65536/v1', 'https://example.invalid:0/v1',
      'https://example.invalid/%0d%0aPrivate', 'https://example.invalid/%5cPrivate',
      'https://example.invalid/v1/%2e%2e/private-secret',
      'https://example.invalid/${'x' * 2048}',
    ]) {
      expect(() => ModelConnectionValidation.normalizeBaseUrl(address),
        throwsA(isA<ModelConnectionFailure>()
          .having((error) => error.toString(), 'redacted', isNot(contains('private-secret')))));
    }
  });
}
