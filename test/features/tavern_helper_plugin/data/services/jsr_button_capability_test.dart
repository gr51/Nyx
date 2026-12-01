// 验证按钮监听与按钮表读取沿用本地能力，不额外申请原生请求权限。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_compatibility_bridge.dart';

void main() {
  test('eventOnButton 与 getAllEnabledScriptButtons 使用本地能力声明', () {
    final source = const TavernCompatibilityBridge().generate();
    expect(source, contains("eventOnButton: 'events.local'"));
    expect(
      source,
      contains("getAllEnabledScriptButtons: 'script.buttons.read'"),
    );
    expect(source, contains("'script.buttons.read': true"));
    expect(source, contains("'events.local','events.subscribe'"));
  });
}
