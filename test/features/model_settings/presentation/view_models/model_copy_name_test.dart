// 验证复制名称在重名和长度边界仍保持可区分且合法。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_validation.dart';
import 'package:nyx/features/model_settings/presentation/view_models/model_copy_name.dart';

void main() {
  test('连续复制使用未占用的副本名称', () {
    expect(
      modelCopyName('供应商', ['供应商', '供应商（副本）', '供应商（副本 2）']),
      '供应商（副本 3）',
    );
  });

  test('最长名称复制保留完整字符并遵守名称校验', () {
    final source = List.filled(40, '😀').join();
    final first = modelCopyName(source, [source]);
    final second = modelCopyName(source, [source, first]);
    expect(first.length, lessThanOrEqualTo(80));
    expect(second.length, lessThanOrEqualTo(80));
    expect(first, isNot(second));
    expect(first.runes, isNot(contains(0xfffd)));
    expect(ModelConfigurationValidation.name(first), first);
    expect(ModelConfigurationValidation.name(second), second);
  });
}
