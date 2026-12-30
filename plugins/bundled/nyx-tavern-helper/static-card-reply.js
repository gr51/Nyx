// 识别离线卡片的旧回复字面量，由宿主展示确认界面。
const slashCall = /^(?:(?:window\.)?parent\.|window\.)?triggerSlash\(\s*(['"`])([^\\\r\n]*?)\1\s*\)\s*;?$/;
const generateCall = /^(?:(?:window\.)?parent\.|window\.)?TavernHelper\.generate\(\s*\{\s*user_input\s*:\s*(['"`])([^\\\r\n]*?)\1\s*\}\s*\)\s*;?$/;
const sendAndTrigger = /^\/send[ \t]+([^|]+?)\s*\|\s*\/trigger\s*$/;

function readLiteral(match) {
  if (match === null) return null;
  const [, quote, literal] = match;
  if (literal.includes(quote) || (quote === '`' && literal.includes('${'))) return null;
  return literal;
}

export function resolveStaticCardReply(source) {
  if (typeof source !== 'string' || source.length > 2304) return null;
  const handler = source.trim();
  const slash = readLiteral(slashCall.exec(handler));
  if (slash === null) return readLiteral(generateCall.exec(handler));
  const match = sendAndTrigger.exec(slash.trim());
  if (match === null || /^\w+=/.test(match[1])) return null;
  return match[1];
}
