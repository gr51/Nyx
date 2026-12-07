// 从真实预载脚本目录提供同步元数据接口，脚本树和注释更新经文档 CAS 持久化。
export function createScriptApi({check, fail, clone, request, readSnapshot, mergeSnapshot}) {
  let tail = Promise.resolve(), failure, sequence = 0;
  const scriptId = () => {
    check(); if (failure) throw failure;
    const id = window.__nyxBackgroundScriptId;
    if (typeof id !== 'string' || !id) fail('not_found'); return id;
  };
  const scope = option => {
    check(); if (failure) throw failure;
    if (!option || !['global', 'preset', 'character'].includes(option.type) ||
        Object.keys(option).some(key => key !== 'type')) fail('invalid');
    const trees = readSnapshot().scriptTrees?.[option.type];
    if (!Array.isArray(trees)) fail('not_found'); return option.type;
  };
  const flatten = (trees, inherited = true, result = []) => {
    if (!Array.isArray(trees)) fail('invalid');
    for (const entry of trees) {
      if (!entry || typeof entry !== 'object' || Array.isArray(entry)) fail('invalid');
      if (entry.type === 'folder') flatten(entry.scripts, inherited && entry.enabled !== false, result);
      else if (entry.type === 'script') result.push({...entry, enabled: inherited && entry.enabled !== false});
      else fail('invalid');
    }
    return result;
  };
  const find = () => {
    const id = scriptId();
    for (const [type, trees] of Object.entries(readSnapshot().scriptTrees ?? {})) {
      const script = flatten(trees).find(entry => entry.id === id); if (script) return {type, script};
    }
    fail('not_found');
  };
  const normalize = (values, previous) => {
    if (!Array.isArray(values) || values.length > 256) fail('invalid');
    const old = new Map(flatten(previous).map(entry => [entry.id, entry])), ids = new Set();
    const read = (entry, folder = false) => {
      if (!entry || typeof entry !== 'object' || Array.isArray(entry)) fail('invalid');
      const type = entry.type ?? 'script';
      const id = entry.id ?? `helper-script-${Date.now().toString(36)}-${++sequence}`;
      if (typeof id !== 'string' || !id || id.length > 128 || ids.has(id) || ids.size >= 256) fail('invalid');
      ids.add(id);
      const base = old.get(id) ?? {};
      if (type === 'folder' && !folder) {
        if (!Array.isArray(entry.scripts)) fail('invalid');
        return {type, id, name: entry.name ?? '', enabled: entry.enabled ?? true,
          icon: entry.icon ?? '', color: entry.color ?? '', scripts: entry.scripts.map(child => read(child, true))};
      }
      if (type !== 'script') fail('invalid');
      const next = {type, id, enabled: true, name: '', content: '', info: '', data: {},
        button: {enabled: false, buttons: []}, export_with: {data: true, button: true}, ...base, ...clone(entry)};
      if (typeof next.name !== 'string' || typeof next.content !== 'string' || typeof next.info !== 'string' ||
          typeof next.enabled !== 'boolean' || !next.data || typeof next.data !== 'object' || Array.isArray(next.data)) fail('invalid');
      return next;
    };
    return values.map(entry => read(entry));
  };
  const enqueue = (method, params, rollback) => {
    const result = tail.then(() => {
      check(); if (failure) throw failure; return request(method, params);
    });
    tail = result.catch(error => {
      failure = error;
      try { rollback?.(); } catch (_) {}
    });
    return result;
  };
  const replace = (values, option) => {
    const type = scope(option), before = clone(readSnapshot().scriptTrees[type]), next = normalize(values, before);
    mergeSnapshot({scriptTrees: {...readSnapshot().scriptTrees, [type]: next}, scripts: flatten(next)});
    enqueue('scripts.replace', {type, expected: before, trees: next}, () =>
      mergeSnapshot({scriptTrees: {...readSnapshot().scriptTrees, [type]: before}, scripts: flatten(before)}));
  };
  const api = {
    getScriptId: scriptId,
    getScriptName() { return find().script.name; },
    getScriptInfo() { return find().script.info ?? ''; },
    getScriptTrees(option) { return clone(readSnapshot().scriptTrees[scope(option)]); },
    replaceScriptTrees: replace,
    updateScriptTreesWith(updater, option) {
      if (typeof updater !== 'function') fail('invalid');
      const type = scope(option), before = clone(readSnapshot().scriptTrees[type]);
      const next = updater(clone(before));
      const commit = value => {
        check(); if (JSON.stringify(readSnapshot().scriptTrees[type]) !== JSON.stringify(before)) fail('conflict');
        replace(value, option); return clone(readSnapshot().scriptTrees[type]);
      };
      return next && typeof next.then === 'function' ? next.then(commit) : commit(next);
    },
    replaceScriptInfo(info) {
      const {type, script} = find();
      if (typeof info !== 'string' || info.length > 65536) fail('invalid');
      const trees = clone(readSnapshot().scriptTrees[type]);
      const update = values => values.forEach(entry => entry.type === 'folder' ? update(entry.scripts) : entry.id === script.id ? entry.info = info : null);
      update(trees); replace(trees, {type});
    },
  };
  return {api, async flush() { check(); await tail; check(); if (failure) throw failure; }};
}
