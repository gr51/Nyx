// 将作者生成和提示回调编排为公开生成请求，保留真实取消、工具结果和文档卸载生命周期。
export function createGenerationApi({check, fail, clone, request, readSnapshot, flush, api, author}) {
  const jobs = new Map(), prompts = new Map(), reservations = new Map();
  let sequence = 0, closed = false;
  const live = () => { check(); if (closed) fail('stale_context'); };
  const record = value => { if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid'); return value; };
  const events = author.api.iframe_events;
  const emit = (type, ...args) => author.emitHost(type, ...args);
  const validatePrompt = value => {
    record(value);
    const result = {id: `helper-prompt-${++sequence}`, role: 'system', content: '', position: 'in_chat', depth: 0, ...value};
    if (typeof result.id !== 'string' || !result.id || result.id.length > 128 ||
        typeof result.content !== 'string' || result.content.length > 65536 || !['system', 'user', 'assistant'].includes(result.role) ||
        !['in_chat', 'none'].includes(result.position) || !Number.isSafeInteger(result.depth) || result.depth < 0 ||
        result.filter !== undefined && typeof result.filter !== 'function') fail('invalid');
    return result;
  };
  const stringify = value => typeof value === 'string' ? value : value == null ? '' : JSON.stringify(value);
  const promptMessage = (role, text, id) => ({id, role, text: api.substituteMacros(stringify(text))});
  function rawRequest(config, injections) {
    const snapshot = readSnapshot(), context = snapshot.context, resources = snapshot.resources ?? {};
    const overrides = record(config.overrides ?? {}), character = context.characterData ?? {};
    const historyConfig = record(overrides.chat_history ?? {});
    const count = config.max_chat_history ?? 'all';
    if (count !== 'all' && (!Number.isSafeInteger(count) || count < 0)) fail('invalid');
    let history = historyConfig.prompts ?? snapshot.messages.filter(message => !message.hidden)
      .map(message => ({role: message.role, content: message.swipes[message.swipeIndex]}));
    if (!Array.isArray(history)) fail('invalid');
    if (count !== 'all') history = count ? history.slice(-count) : [];
    const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
    const text = (key, fallback) => own(overrides, key) ? overrides[key] : fallback;
    const characterDescription = text('char_description', character.description);
    const characterPersonality = text('char_personality', character.personality);
    const builtins = {
      char_description: [promptMessage('system', characterDescription, 'char-description')],
      char_personality: [promptMessage('system', characterPersonality, 'char-personality')],
      scenario: [promptMessage('system', text('scenario', character.scenario), 'scenario')],
      persona_description: [promptMessage('system', text('persona_description', context.personaDescription), 'persona')],
      world_info_before: [promptMessage('system', text('world_info_before', context.worldInfoBefore), 'world-before')],
      world_info_after: [promptMessage('system', text('world_info_after', context.worldInfoAfter), 'world-after')],
      dialogue_examples: [promptMessage('system', text('dialogue_examples', character.mes_example), 'examples')],
      chat_history: history.map((item, index) => promptMessage(item.role, item.content ?? item.text, `history-${index}`)),
      user_input: config.user_input == null ? [] : [promptMessage('user', config.user_input, 'input')],
    };
    let order = config.ordered_prompts;
    if (order == null) order = ['persona_description', 'world_info_before', 'char_description', 'char_personality',
      'scenario', 'world_info_after', 'dialogue_examples', 'chat_history', 'user_input'];
    if (!Array.isArray(order) || order.length > 1024) fail('invalid');
    const messages = order.flatMap((item, index) => {
      if (typeof item === 'string') {
        if (!own(builtins, item)) fail('invalid'); return builtins[item];
      }
      record(item); return [promptMessage(item.role, item.content, `ordered-${index}`)];
    }).filter(message => message.text.length > 0);
    for (const [index, injection] of injections.entries()) {
      if (injection.position === 'none') continue;
      const at = Math.max(0, messages.length - injection.depth);
      messages.splice(at, 0, promptMessage(injection.role, injection.content, `inject-${index}`));
    }
    // 高级结果保持完整；工具回调由宿主公共工具扩展处理，不在此执行模型提供的代码。
    return {messages, ...(config.json_schema ? {jsonSchema: clone(config.json_schema)} : {}),
      ...(config.tools ? {tools: clone(config.tools)} : {}), ...(config.tool_choice ? {toolChoice: clone(config.tool_choice)} : {}),
      ...(config.max_tokens ? {maxTokens: config.max_tokens} : {}),
      ...(config.custom_api ? {connection: clone(config.custom_api)} : {}),
      ...(config.image != null ? {image: config.image} : {}),
      presetRevision: resources.presetRevision ?? null};
  }
  async function generateUsing(raw, input = {}) {
    live(); record(input);
    if (input.preset_name != null && input.preset_name !== 'in_use' || input.should_silence === true) fail('unavailable');
    const config = {...input};
    const id = config.generation_id ?? `helper-generation-${++sequence}`;
    if (typeof id !== 'string' || !id || id.length > 128 || jobs.has(id)) fail('invalid');
    if (jobs.size >= 4) fail('busy');
    config.generation_id = id;
    let rejectCancel;
    const cancellation = new Promise((_, reject) => { rejectCancel = reject; });
    cancellation.catch(() => {});
    const job = {id, cancelled: false, cancel() {
      if (job.cancelled) return; job.cancelled = true;
      rejectCancel(Object.assign(new Error('cancelled'), {code: 'cancelled'}));
    }};
    jobs.set(id, job);
    let stage = 'start';
    const run = async () => {
      try {
        // 使用共享事件实参引用；作者可在请求事件中修改本次配置。
        stage = 'requested';
        await emit(events.GENERATION_REQUESTED, id, raw ? 'generateRaw' : 'generate', config);
        stage = 'inject';
        live(); if (job.cancelled) fail('cancelled');
        const injections = (config.injects ?? []).map(validatePrompt), consume = [];
        for (const entry of [...prompts.values()]) {
          if (entry.once && reservations.has(entry.id)) continue;
          if (entry.once) reservations.set(entry.id, job);
          if (!entry.filter || await entry.filter()) {
            live(); if (job.cancelled) fail('cancelled');
            if (prompts.get(entry.id) !== entry) continue;
            injections.push(entry); if (entry.once) consume.push(entry);
          } else if (reservations.get(entry.id) === job) reservations.delete(entry.id);
        }
        stage = 'flush';
        await flush(); live(); if (job.cancelled) fail('cancelled');
        stage = 'request';
        const useSessionPipeline = !raw && !config.overrides && !config.ordered_prompts && !config.custom_api &&
          !config.image && !config.tools?.length && !config.json_schema && !config.should_return_reasoning &&
          !injections.length;
        const maxChatHistory = config.max_chat_history === 'all' || config.max_chat_history == null
          ? null : config.max_chat_history;
        if (maxChatHistory != null && (!Number.isSafeInteger(maxChatHistory) || maxChatHistory < 0)) fail('invalid');
        const result = await request('generation.run', {id, mode: useSessionPipeline ? 'session' : 'raw',
          ...(useSessionPipeline
            ? {prompt: stringify(config.user_input), ...(maxChatHistory != null ? {maxChatHistory} : {})}
            : {request: rawRequest(config, injections)}),
          stream: config.should_stream === true, detailed: config.should_return_reasoning === true || !!config.tools?.length});
        stage = 'done';
        live(); if (job.cancelled || result == null) fail('cancelled');
        for (const entry of consume) if (prompts.get(entry.id) === entry) prompts.delete(entry.id);
        // STARTED、增量与 ENDED 只从真实任务 owner 投递；不把发送请求当成模型已经开始。
        if (config.should_return_reasoning || config.tools?.length) return result;
        return typeof result === 'string' ? result : result?.text ?? fail('invalid_response');
      } catch (error) {
        console.error('[TavernHelper generate] stage=' + stage + ' code=' + (error?.code ?? '') +
          ' message=' + (error?.message ?? String(error)));
        throw error;
      }
    };
    try { return await Promise.race([run(), cancellation]); }
    finally {
      jobs.delete(id);
      for (const [key, owner] of reservations) if (owner === job) reservations.delete(key);
    }
  }
  const apiResult = {
    generate: config => generateUsing(false, config), generateRaw: config => generateUsing(true, config),
    stopGenerationById(id) {
      live(); const job = jobs.get(id); if (!job || job.cancelled) return false;
      job.cancel(); request('generation.cancel', {id}).catch(error => console.error('[TavernHelper generation]', error)); return true;
    },
    stopAllGeneration() {
      live(); let stopped = false;
      for (const id of jobs.keys()) stopped = apiResult.stopGenerationById(id) || stopped;
      return stopped;
    },
    injectPrompts(values, options = {}) {
      live(); record(options);
      if (!Array.isArray(values) || values.length > 128 || prompts.size + values.length > 128 ||
          options.once !== undefined && typeof options.once !== 'boolean') fail('invalid');
      const entries = values.map(value => ({...validatePrompt(value), once: options.once === true}));
      for (const entry of entries) prompts.set(entry.id, entry);
      let removed = false;
      return {uninject() {
        if (removed) return; removed = true;
        for (const entry of entries) if (prompts.get(entry.id) === entry) prompts.delete(entry.id);
      }};
    },
    uninjectPrompts(ids) {
      live(); if (!Array.isArray(ids) || ids.some(id => typeof id !== 'string')) fail('invalid');
      for (const id of ids) { prompts.delete(id); reservations.delete(id); }
    },
    getProxyPresetNames() {
      live(); const providers = readSnapshot().providers;
      if (!Array.isArray(providers)) fail('not_found');
      return providers.map(provider => provider.name);
    },
  };
  return {api: apiResult, handleEvent(event) {
    const job = jobs.get(event?.id); if (!job || job.cancelled) return;
    if (event.phase === 'started') void emit(events.GENERATION_STARTED, event.id);
    else if (event.phase === 'delta') {
      void emit(events.STREAM_TOKEN_RECEIVED_INCREMENTALLY, event.delta, event.id);
      void emit(events.STREAM_TOKEN_RECEIVED_FULLY, event.text, event.id);
    } else if (event.phase === 'ended') void emit(events.GENERATION_ENDED, event.text, event.id);
  }, dispose() {
    closed = true;
    for (const job of jobs.values()) job.cancel();
    jobs.clear(); prompts.clear(); reservations.clear();
  }};
}
