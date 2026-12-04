// 以具名声明提取真实 Kotlin 脚本模板并填入合成文档身份；模板漂移直接失败，不跳过协议校验。
'use strict';
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const path = require('node:path');

const sourceDir = path.resolve(__dirname, '../../../../../../main/kotlin/app/nyx/nyx/compatibility');
const source = name => readFileSync(path.join(sourceDir, name + '.kt'), 'utf8').replace(/\r\n/g, '\n');
function literal(name, declaration) {
  const text = source(name), declarationAt = text.indexOf(declaration);
  assert.ok(declarationAt >= 0, `${name}: missing declaration ${declaration}`);
  const start = text.indexOf('"""', declarationAt), end = text.indexOf('"""', start + 3);
  assert.ok(start >= 0 && end > start, `${name}: Kotlin JavaScript literal missing`);
  return text.slice(start + 3, end);
}
function substitute(template, replacements) {
  for (const [key, value] of Object.entries(replacements)) {
    assert.ok(template.includes(key), `Production interpolation changed: ${key}`);
    template = template.split(key).join(value);
  }
  assert.doesNotMatch(template, /\$\{|\$(?:epoch|generation)\b/, 'unexpanded Kotlin interpolation');
  return template;
}
const scope = Object.freeze({sessionId: 'native-runtime-fixture', epoch: 1, generation: 1});
const origin = 'https://offline.invalid';
const documentUrl = `${origin}/frame/layout/1`;
const bootstrap = configuration => substitute(literal('CompatibilityBootstrap', 'fun compatibilityBootstrap('), {
  '${compatibilityQuote(configuration.toString())}': JSON.stringify(JSON.stringify(configuration)),
  '${compatibilityScriptHost}': literal('CompatibilityScriptHost', 'val compatibilityScriptHost'),
  '${compatibilityBackgroundHost}': literal('CompatibilityBackgroundScripts', 'val compatibilityBackgroundHost'),
  '${compatibilityCardActions}': literal('CompatibilityCardActions', 'val compatibilityCardActions'),
  '${CompatibilityResources.ASSET_ORIGIN}': 'https://nyx-compat-assets.invalid',
});
const prelude = ({url = documentUrl, messageIndex = 0, session = scope} = {}) =>
  substitute(literal('CompatibilityScriptDocument', 'fun compatibilityScriptPrelude('), {
    '${compatibilityQuote(documentUrl)}': JSON.stringify(url),
    '${compatibilityQuote(sessionId)}': JSON.stringify(session.sessionId),
    '$epoch': String(session.epoch),
    '$generation': String(session.generation),
    '${backgroundEnabled}': 'false',
    '${compatibilityHtmlString(JSONObject(offlineLibraries).toString())}': JSON.stringify('{}'),
    '${messageIndex ?: "null"}': JSON.stringify(messageIndex),
    '${backgroundScriptLiteral}': 'null',
  });
module.exports = {source, literal, scope, origin, documentUrl, bootstrap, prelude};
