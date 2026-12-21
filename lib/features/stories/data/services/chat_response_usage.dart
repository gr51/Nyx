// 合并三种生成协议的累计用量快照，只保留服务商报告的 Token 计数。
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';

final class ChatResponseUsage {
  ChatResponseUsage(this.protocol);

  final ModelProtocol protocol;
  int? _input, _output, _cacheRead, _cacheWrite, _thoughts, _toolInput, _total;
  bool _anthropicOutputFinal = false;
  bool _complete = false;

  int? get totalTokens => !_complete
      ? null
      : switch (protocol) {
          ModelProtocol.anthropicMessages
              when _anthropicOutputFinal && _input != null && _output != null =>
            _counter(
              _input! + _output! + (_cacheRead ?? 0) + (_cacheWrite ?? 0),
            ),
          _ => _total,
        };

  int? get inputTokens => !_complete
      ? null
      : switch (protocol) {
          ModelProtocol.openAiChat => _input,
          ModelProtocol.anthropicMessages =>
            _sum(_input, _cacheRead, _cacheWrite),
          ModelProtocol.geminiGenerateContent => _sum(_input, _toolInput),
        };

  int? get outputTokens => !_complete
      ? null
      : switch (protocol) {
          ModelProtocol.openAiChat => _output,
          ModelProtocol.anthropicMessages =>
            _anthropicOutputFinal ? _output : null,
          ModelProtocol.geminiGenerateContent => _sum(_output, _thoughts),
        };

  /// Marks the response boundary; earlier stream snapshots remain provisional.
  void markComplete() => _complete = true;

  void observe(Map<String, dynamic> payload, {bool completeResponse = false}) {
    if (completeResponse) _complete = true;
    switch (protocol) {
      case ModelProtocol.openAiChat:
        if (payload['usage'] case final Map<String, dynamic> counts) {
          _input = _counter(counts['prompt_tokens']) ?? _input;
          _output = _counter(counts['completion_tokens']) ?? _output;
          _total = _counter(counts['total_tokens']) ?? _total;
        }
      case ModelProtocol.anthropicMessages:
        final message = payload['message'];
        final usage = payload['type'] == 'message_start' && message is Map
            ? message['usage']
            : payload['usage'];
        if (usage case final Map<String, dynamic> counts) {
          _input = _counter(counts['input_tokens']) ?? _input;
          _output = _counter(counts['output_tokens']) ?? _output;
          _cacheRead = _counter(counts['cache_read_input_tokens']) ?? _cacheRead;
          _cacheWrite =
              _counter(counts['cache_creation_input_tokens']) ?? _cacheWrite;
          final delta = payload['delta'];
          final terminalDelta = payload['type'] == 'message_delta' &&
              delta is Map && delta['stop_reason'] is String;
          // 开头的输出计数只是初始快照；取消或异常不能据此结算最终用量。
          if (completeResponse || terminalDelta) {
            _anthropicOutputFinal = _counter(counts['output_tokens']) != null;
          }
        }
      case ModelProtocol.geminiGenerateContent:
        if (payload['usageMetadata'] case final Map<String, dynamic> counts) {
          // promptTokenCount 已含缓存输入；思考和工具输入则独立报告。
          _input = _counter(counts['promptTokenCount']) ?? _input;
          _output = _counter(counts['candidatesTokenCount']) ?? _output;
          _thoughts = _counter(counts['thoughtsTokenCount']) ?? _thoughts;
          _toolInput = _counter(counts['toolUsePromptTokenCount']) ?? _toolInput;
          _total = _counter(counts['totalTokenCount']) ?? _total;
        }
    }
  }

  static int? _counter(Object? value) =>
      value is int && value >= 0 && value <= 0x7fffffff ? value : null;

  static int? _sum(int? first, int? second, [int? third]) =>
      first == null && second == null && third == null
      ? null
      : _counter((first ?? 0) + (second ?? 0) + (third ?? 0));
}
