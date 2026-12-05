// 按生产顺序读取 Dart 兼容脚本并合成 Node 运行时夹具源码。
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '../../../../../');
const read = file => fs.readFileSync(path.join(root, file), 'utf8').replace(/\r\n/g, '\n');
const rawScript = (file, declaration) => {
  const source = read(file);
  const marker = `static const ${declaration} = r'''`;
  const start = source.indexOf(marker);
  if (start < 0) throw new Error(`Missing ${declaration} in ${file}`);
  const bodyStart = start + marker.length;
  const end = source.indexOf("'''", bodyStart);
  if (end < 0) throw new Error(`Unterminated ${declaration} in ${file}`);
  return source.slice(bodyStart, end);
};

const runtime = [
  // Dart 单一词表生成；生产 generate() 同样注入配置，测试不能另写别名表。
  `config.nativeCapabilityAliases = ${read('test/features/tavern_helper_plugin/data/services/compatibility_method_aliases.generated.json')};`,
  rawScript('lib/features/tavern_helper_plugin/data/services/tavern_shared_events_script.dart', 'source'),
  rawScript('lib/features/tavern_helper_plugin/data/services/tavern_composer_script.dart', 'source'),
  rawScript('lib/features/tavern_helper_plugin/data/services/tavern_write_coordinator_script.dart', 'source'),
  rawScript('lib/features/tavern_helper_plugin/data/services/tavern_legacy_api_script.dart', 'characterBookConverter'),
  rawScript('lib/features/tavern_helper_plugin/data/services/tavern_legacy_api_script.dart', '_runtime'),
  rawScript('lib/features/tavern_helper_plugin/data/services/jsr_compat_bridge_script.dart', '_runtime'),
].join('\n');

module.exports = {runtime};
