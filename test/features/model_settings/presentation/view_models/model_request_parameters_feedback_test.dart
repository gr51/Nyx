// 验证所有请求参数校验分类均提供固定提示，并由配置反馈复用。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_request_parameters_validation.dart';
import 'package:nyx/features/model_settings/presentation/view_models/model_configuration_feedback.dart';
import 'package:nyx/features/model_settings/presentation/view_models/model_request_parameters_feedback.dart';

void main() {
  test('参数错误有完整且可区分的提示，配置保存不降级为未知错误', () {
    final messages = <String>{};
    for (final kind in ModelRequestParametersFailureKind.values) {
      expect(kind.message, isNotEmpty);
      expect(configurationMessage(ModelRequestParametersFailure(kind)), kind.message);
      messages.add(kind.message);
    }
    expect(messages, hasLength(ModelRequestParametersFailureKind.values.length));
  });
}
