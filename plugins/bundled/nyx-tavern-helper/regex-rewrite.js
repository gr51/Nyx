// 按宿主给出的逐条位置与深度应用酒馆正则；规则读取失败时保留原文。
export function createRegexRewriter(nyx, isCurrent) {
  return async ({texts}) => {
    if (!isCurrent()) throw new Error('stale_context');
    const state = await nyx.resources.read();
    const rules = state?.regexState?.rules;
    if (!Array.isArray(rules) || !rules.length) return texts.map(item => item.text);
    return texts.map(item => rewriteOne(item, rules));
  };
}

function rewriteOne({text, placement, depth}, rules) {
  let out = text;
  for (const rule of rules) {
    if (!rule || rule.enabled === false) continue;
    const placements = Array.isArray(rule.placements) ? rule.placements : [];
    if (!placements.includes(placement)) continue;
    if (typeof depth === 'number') {
      if (typeof rule.minDepth === 'number' && depth < rule.minDepth) continue;
      if (typeof rule.maxDepth === 'number' && depth > rule.maxDepth) continue;
    }
    try {
      out = out.replace(new RegExp(rule.pattern, 'g'), rule.replacement ?? '');
    } catch (_) {}
  }
  return out;
}
