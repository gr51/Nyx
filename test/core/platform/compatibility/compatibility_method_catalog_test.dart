// 验证单一方法词表派生运行时、宿主授权和 Android 白名单，拒绝边界扩权或目录漂移。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_method_catalog.dart';
import 'package:nyx/core/platform/compatibility/compatibility_surface.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_compatibility_bridge.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';

void main() {
  test(
    'canonical methods and host operations round trip through one catalog',
    () {
      final ids = CompatibilityMethodCatalog.methods.map((method) => method.id);
      expect(ids.length, ids.toSet().length);
      expect(
        CompatibilitySurface.optionalScriptMethods,
        same(CompatibilityMethodCatalog.optionalScriptMethods),
      );
      for (final method in CompatibilityMethodCatalog.methods) {
        expect(
          CompatibilityMethodCatalog.hostMethods[method.hostOperation],
          method.id,
        );
        expect(
          CompatibilityMethodCatalog.hostOperations[method.id],
          method.hostOperation,
        );
        expect(
          CompatibilityMethodCatalog.optionalScriptMethods[method.id],
          method.id,
        );
        expect(CompatibilityMethodCatalog.bridgeMethods[method.id], method.id);
        expect(
          CompatibilityMethodCatalog.androidTransportMethods,
          contains(method.id),
        );
      }
      expect(
        CompatibilityMethodCatalog.hostOperations['vars.replace'],
        'vars.replace',
      );
    },
  );

  test('legacy mapping and distinct admission ranges remain unchanged', () {
    String nativeMethod(String method) =>
        TavernCompatibilityBridge.mapRequest(method, const {}).method;
    expect(nativeMethod('generate.start'), 'generation.start');
    expect(nativeMethod('worldbook.entries'), 'resource.worldbook.entries');
    // 这些旧桥入口刻意留给宿主映射，不能借统一词表改变原有语义。
    expect(nativeMethod('chat.get'), 'chat.get');
    expect(nativeMethod('events.emit'), 'events.emit');
    expect(nativeMethod('worldbook.names'), 'worldbook.names');
    expect(() => nativeMethod('events.ack'), throwsA(isA<TavernFailure>()));
    expect(
      () => nativeMethod('worldbook.characterNames'),
      throwsA(isA<TavernFailure>()),
    );
    expect(
      () => nativeMethod('author.arbitraryMethod'),
      throwsA(isA<TavernFailure>()),
    );
    expect(
      CompatibilityMethodCatalog.optionalScriptMethods['generate.start'],
      'generation.start',
    );
    expect(
      CompatibilityMethodCatalog.optionalScriptMethods,
      isNot(contains('worldbook.get')),
    );
    expect(
      CompatibilityMethodCatalog.androidTransportMethods,
      contains('worldbook.get'),
    );
    expect(
      CompatibilityMethodCatalog.androidTransportMethods,
      isNot(contains('chat.get')),
    );
    expect(
      CompatibilityMethodCatalog.androidTransportMethods,
      isNot(contains('events.emit')),
    );
    expect(
      CompatibilityMethodCatalog.capabilityAliases,
      isNot(contains('events.ack')),
    );
  });

  test('supported methods still require the actual owner capability', () {
    expect(
      CompatibilityMethodCatalog.supportedNativeMethods({
        'chat.messages.set': true,
        'resource.worldbook.get': 'partial',
        'generation.start': false,
        'author.arbitraryMethod': true,
      }),
      {'chat.messages.set', 'resource.worldbook.get'},
    );
    expect(
      CompatibilityMethodCatalog.supportedNativeMethods(const {}),
      isEmpty,
    );
  });

  test('raw Node runtime uses the same generated capability aliases', () {
    final aliases = jsonDecode(
      File(
        'test/features/tavern_helper_plugin/data/services/compatibility_method_aliases.generated.json',
      ).readAsStringSync(),
    );
    expect(aliases, CompatibilityMethodCatalog.capabilityAliases);
  });

  test(
    'generated Android transport set exactly matches the Dart authority',
    () {
      final source = File(
        'android/app/src/main/kotlin/app/nyx/nyx/compatibility/CompatibilityMethodCatalog.kt',
      ).readAsStringSync();
      final names = RegExp(r'"([^"\r\n]+)"')
          .allMatches(source)
          .map((match) => match.group(1)!)
          .toList();
      expect(names.length, names.toSet().length);
      expect(names.toSet(), CompatibilityMethodCatalog.androidTransportMethods);
      final protocol = File(
        'android/app/src/main/kotlin/app/nyx/nyx/compatibility/CompatibilityScriptProtocol.kt',
      ).readAsStringSync();
      expect(protocol, contains('CompatibilityMethodCatalog.methods'));
      expect(protocol, isNot(contains('val methods = setOf(')));
    },
  );
}
