// 用合成源码验证有限扫描识别能力边界，避免把注释或普通文本当作可执行证据。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/data/services/st_extension_source_scanner.dart';
import 'package:nyx/features/plugins/domain/models/st_extension_diagnosis.dart';

void main() {
  test('忽略行注释、块注释、转义字符串及相似但不同的标识符', () {
    final found = StExtensionSourceScanner.scan(r'''
      // document.querySelector(); fetch('https://example.invalid');
      /* jQuery.ajax(); setExtensionPrompt(); */
      const description = 'document fetch jQuery getContext';
      const escaped = "\"document fetch";
      const prefix_fetch = 1;
      const getContextSuffix = 2;
    ''', 'js');
    expect(found, isEmpty);
  });
  test('注释后的代码仍被识别，未闭合注释不会触发求值', () {
    final found = StExtensionSourceScanner.scan('''
      /* document */ getContext(); // document
      setExtensionPrompt(); /* document
    ''', 'mjs');
    expect(found, {
      StExtensionCapability.stContext,
      StExtensionCapability.promptInjection,
    });
  });
  test('识别 DOM、jQuery 和 jQuery 网络接口并保持大小写敏感', () {
    expect(StExtensionSourceScanner.scan(r'''
      const node = document.createElement('div');
      $(node).appendTo('#chat');
      jQuery.ajax({}); $.getJSON('/local');
    ''', 'js'), containsAll({
      StExtensionCapability.dom,
      StExtensionCapability.jquery,
      StExtensionCapability.network,
    }));
    expect(StExtensionSourceScanner.scan('FETCH(); GETCONTEXT();', 'js'), isEmpty);
  });
  test('记录 Node 路由线索但不把整段字符串当成代码', () {
    final found = StExtensionSourceScanner.scan('''
      const target = '/api/plugins/synthetic';
      const noExecution = 'eval fetch document';
    ''', 'js');
    expect(found, {
      StExtensionCapability.network,
      StExtensionCapability.nodeEndpoint,
    });
  });
  test('事件/生成/提示/聊天/宏/模板/分词器保留独立能力', () {
    expect(StExtensionSourceScanner.scan('''
      eventSource.on(event_types.READY, generate);
      setExtensionPrompt(); saveChat(); addOneMessage();
      substituteParams(); renderExtensionTemplateAsync(); tokenizers;
    ''', 'js'), containsAll({
      StExtensionCapability.events,
      StExtensionCapability.generation,
      StExtensionCapability.promptInjection,
      StExtensionCapability.chatAccess,
      StExtensionCapability.macros,
      StExtensionCapability.templates,
      StExtensionCapability.tokenizers,
    }));
  });
  test('动态执行和模板插值仅标记为未检查，不解析拼接内容', () {
    final found = StExtensionSourceScanner.scan(r'''
      eval('document.querySelector()');
      new Function('fetch()');
      const opaque = `${getContext()}`;
    ''', 'js');
    expect(found, {StExtensionCapability.dynamicCode});
  });
  test('CSS/HTML 资源地址只提供网络线索，不返回地址或加载内容', () {
    expect(StExtensionSourceScanner.scan('''
      @import "https://example.invalid/remote.css";
      body { background: url(//example.invalid/image.png); }
    ''', 'css'), {
      StExtensionCapability.dom,
      StExtensionCapability.network,
    });
    expect(StExtensionSourceScanner.scan('''
      <div><script src="https://example.invalid/remote.js"></script></div>
    ''', 'html'), containsAll({
      StExtensionCapability.dom,
      StExtensionCapability.network,
    }));
  });
}
