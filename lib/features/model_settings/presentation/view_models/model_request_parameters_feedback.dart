// 将自定义请求参数的校验分类映射为不回显请求内容或凭据的编辑提示。
import '../../domain/models/model_request_parameters_validation.dart';

extension ModelRequestParametersFeedback on ModelRequestParametersFailureKind {
  String get message => switch (this) {
    ModelRequestParametersFailureKind.tooManyHeaders => '最多添加 16 个请求头。',
    ModelRequestParametersFailureKind.invalidHeaderName =>
      '请求头名称须为 HTTP token，最多 64 个字符。',
    ModelRequestParametersFailureKind.duplicateHeaderName =>
      '请求头名称不能重复，大小写视为相同。',
    ModelRequestParametersFailureKind.invalidHeaderValue =>
      '请求头值须为可打印 ASCII，最多 2048 个字符。',
    ModelRequestParametersFailureKind.protectedHeader => '此请求头由应用管理。',
    ModelRequestParametersFailureKind.invalidJson => '填写有效的 JSON。',
    ModelRequestParametersFailureKind.extraBodyNotObject => '请求体参数须为 JSON 对象。',
    ModelRequestParametersFailureKind.extraBodyInvalidValue =>
      '请求体参数只能包含 JSON 值和有限数字。',
    ModelRequestParametersFailureKind.extraBodyProtectedKey =>
      '不能覆盖 model、messages、stream 或协议的正文和系统提示词字段。',
    ModelRequestParametersFailureKind.extraBodyTooLarge =>
      '请求体参数编码后最多 8 KiB，编辑文本最多 64 KiB。',
    ModelRequestParametersFailureKind.extraBodyTooDeep => '请求体参数最多嵌套 8 层。',
  };
}
