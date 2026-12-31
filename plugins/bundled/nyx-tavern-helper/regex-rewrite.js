// 按宿主给出的逐条位置与深度应用酒馆正则；规则读取失败时保留原文。
export function createRegexRewriter(nyx, isCurrent, expander = null) {
  const expand = typeof expander === 'function' ? expander
    : typeof nyx.macros?.expand === 'function' ? text => nyx.macros.expand(text) : null;
  return async ({texts, stage, isEdit = false, is_edit = isEdit}) => {
    if (!isCurrent()) throw new Error('stale_context');
    const originals = texts.map(item => item.text);
    let rules;
    try {
      const state = await nyx.resources.read();
      rules = state?.regexState?.rules;
      if (isCurrent() && Array.isArray(rules) && rules.some(rule => rule &&
          (rule.trim_strings ?? rule.trimStrings ?? rule.trim) == null) && typeof nyx.regex?.list === 'function') {
        const snapshot = await nyx.regex.list();
        if (!Array.isArray(snapshot?.rules)) throw new Error('invalid_regex_rules');
        const details = new Map(snapshot.rules.filter(rule => rule && typeof rule.id === 'string').map(rule => [rule.id, rule]));
        rules = rules.map(rule => {
          const detail = details.get(rule?.id);
          return detail && detail.revision === rule.revision ? {...detail, ...rule} : rule;
        });
      }
    } catch (_) { rules = null; }
    if (!isCurrent()) throw new Error('stale_context');
    if (!Array.isArray(rules) || !rules.length) return originals;
    const rewritten = await Promise.all(texts.map(item => rewriteOne(item, rules,
      stage, is_edit === true || stage === 'edit', expand)));
    if (!isCurrent()) throw new Error('stale_context');
    return rewritten;
  };
}

const placementNames = [
  ['user_input', 'userInput', 1], ['ai_output', 'aiOutput', 2], ['slash_command', 'slashCommand', 3],
  ['world_info', 'worldInfo', 5], ['reasoning', 'reasoning', 6],
];

function normalizePlacement(value) {
  return placementNames.find(names => names.includes(value))?.[0];
}

function ruleAppliesToStage(rule, stage, target) {
  const scope = rule.scope;
  const markdownOnly = rule.markdownOnly ?? rule.markdown_only;
  const promptOnly = rule.promptOnly ?? rule.prompt_only;
  const effectiveScope = typeof scope === 'string' && scope
    ? scope
    : markdownOnly === true && promptOnly === true
      ? 'displayAndPrompt'
      : markdownOnly === true
        ? 'display'
        : promptOnly === true
          ? 'prompt'
          : 'message';
  if (stage === 'display') {
    return effectiveScope === 'display' || effectiveScope === 'displayAndPrompt';
  }
  if (stage === 'prompt') {
    return effectiveScope === 'prompt' || effectiveScope === 'displayAndPrompt'
      || (effectiveScope === 'message' && target === 'world_info');
  }
  // 'message' / 'reply' / 'edit' 持久化阶段只执行 message 作用域，不把仅显示正则（如内嵌 HTML 卡片）写进消息原文。
  return effectiveScope === 'message';
}

async function rewriteOne(item, rules, stage, isEdit, expand) {
  const {text, placement, depth} = item;
  const target = normalizePlacement(placement);
  if (typeof text !== 'string' || !text || !target) return text;
  const editing = (item.is_edit ?? item.isEdit ?? isEdit) === true;
  let out = text;
  for (const rule of rules) {
    try {
      if (!rule || rule.enabled === false || rule.disabled === true) continue;
      if (!ruleAppliesToStage(rule, stage, target)) continue;
      if (editing && (rule.run_on_edit ?? rule.runOnEdit) !== true) continue;
      const placements = rule.placements ?? rule.scriptPlacements ?? rule.placement;
      if (Array.isArray(placements)
        ? !placements.some(value => normalizePlacement(value) === target)
        : rule.source?.[target] !== true) continue;
      if (Number.isFinite(depth) && depth >= 0) {
        const min = rule.min_depth !== undefined ? rule.min_depth : rule.minDepth;
        const max = rule.max_depth !== undefined ? rule.max_depth : rule.maxDepth;
        if (Number.isFinite(min) && min >= 0 && depth < min) continue;
        if (Number.isFinite(max) && max >= 0 && depth > max) continue;
      }
      out = await replaceText(out, rule, expand);
    } catch (_) { continue; }
  }
  return out;
}

const ESCAPE_CHARS = new Set(".*+?^${}()|[]".split("").concat([String.fromCharCode(92)]));
const BACKSLASH = String.fromCharCode(92);
function escapeRegex(value) {
  let out = "";
  for (const ch of value) out += ESCAPE_CHARS.has(ch) ? BACKSLASH + ch : ch;
  return out;
}

async function expandPattern(raw, rule, expand) {
  if (!expand || !raw.includes('{{')) return raw;
  const mode = rule.macros ?? rule.substituteRegex ?? rule.substitute_regex;
  if (mode === 'raw' || mode === 1 || mode === true) {
    try {
      const expanded = await expand(raw);
      return typeof expanded === 'string' ? expanded : raw;
    } catch (_) {
      return raw;
    }
  }
  if (mode === 'escaped' || mode === 2) {
    // 仅替换 {{...}} 宏片段本身并转义其展开结果，不破坏正则原文中的元字符。
    const parts = [];
    const macroPattern = /\{\{[^{}]+\}\}/g;
    let lastIndex = 0;
    let match;
    while ((match = macroPattern.exec(raw)) !== null) {
      parts.push(raw.slice(lastIndex, match.index));
      try {
        const expanded = await expand(match[0]);
        parts.push(typeof expanded === 'string' ? escapeRegex(expanded) : match[0]);
      } catch (_) {
        parts.push(match[0]);
      }
      lastIndex = match.index + match[0].length;
    }
    if (lastIndex === 0) return raw;
    parts.push(raw.slice(lastIndex));
    return parts.join('');
  }
  return raw;
}

async function replaceText(text, rule, expand) {
  const pattern = rule.pattern ?? rule.find_regex ?? rule.findRegex;
  if (!pattern) return text;
  const close = pattern.startsWith('/') ? pattern.lastIndexOf('/') : -1;
  const rawPattern = close > 0 ? pattern.slice(1, close) : pattern;
  const flags = close > 0 ? pattern.slice(close + 1) : '';
  const raw = await expandPattern(rawPattern, rule, expand);
  const regex = new RegExp(raw, flags.includes('g') || flags.includes('y') ? flags : `${flags}g`);
  let replacement = rule.replacement ?? rule.replace_string ?? rule.replaceString ?? '';
  if (typeof replacement !== 'string') throw new Error('invalid_regex_replacement');
  if (rule.literalReplacement === true) return text.replace(regex, () => replacement);
  const trims = rule.trim_strings ?? rule.trimStrings ?? rule.trim ?? [];
  if (!Array.isArray(trims) || trims.some(value => typeof value !== 'string')) throw new Error('invalid_regex_trim');
  const template = replacement.replace(/\{\{match\}\}/gi, '$0');
  const replaced = text.replace(regex, (...matches) => {
    const last = matches[matches.length - 1];
    const named = last && typeof last === 'object' ? last : null;
    const groups = matches.slice(0, named ? -3 : -2);
    return template.replace(/\$(\d+)|\$<([^>]+)>/g, (reference, number, name) => {
      let capture = number !== undefined ? groups[Number(number)] : named?.[name];
      if (typeof capture !== 'string') return '';
      for (const trim of trims) if (trim) capture = capture.split(trim).join('');
      return capture;
    });
  });
  if (expand && replaced.includes('{{') && replacement.includes('{{')) {
    try {
      const expanded = await expand(replaced);
      if (typeof expanded === 'string') return expanded;
    } catch (_) {}
  } else if (expand && /<(?:user|bot|char)>/i.test(replaced) && /<(?:user|bot|char)>/i.test(replacement)) {
    try {
      const expanded = await expand(replaced);
      if (typeof expanded === 'string') return expanded;
    } catch (_) {}
  }
  return replaced;
}
