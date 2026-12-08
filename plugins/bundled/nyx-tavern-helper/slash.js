// 解释酒馆 Slash 的常用子集：变量在失败时回滚，消息整批写入，未实现命令明确报错。
export function createSlashApi({api, fail}) {
  const injected = [];
  async function run(raw) {
    if (typeof raw !== 'string') fail('invalid');
    const original = JSON.parse(JSON.stringify(api.getVariables()));
    const messages = [];
    let pipe = '';
    try {
      for (const part of raw.split('|')) {
        const command = part.trim();
        if (!command) continue;
        if (!command.startsWith('/')) fail('unsupported');
        const space = command.indexOf(' ');
        const name = (space < 0 ? command.slice(1) : command.slice(1, space)).toLowerCase();
        const argument = (space < 0 ? '' : command.slice(space + 1)).replaceAll('{{pipe}}', pipe).trim();
        if (name === 'getvar') {
          const value = api.getVariables()[argument];
          pipe = value == null ? '' : String(value);
          continue;
        }
        if (name === 'setvar' || name === 'addvar') {
          const index = argument.indexOf('=');
          if (index <= 0) fail('invalid');
          const key = argument.slice(0, index).trim(), value = argument.slice(index + 1);
          const current = api.getVariables();
          const next = name === 'setvar' ? value : String(Number(current[key] ?? 0) + Number(value));
          api.replaceVariables({...current, [key]: next});
          pipe = next;
          continue;
        }
        if (name === 'delvar') {
          api.deleteVariable(argument);
          pipe = '';
          continue;
        }
        if (name === 'mulvar' || name === 'divvar') {
          const index = argument.indexOf('=');
          if (index <= 0) fail('invalid');
          const key = argument.slice(0, index).trim(), value = Number(argument.slice(index + 1));
          if (!Number.isFinite(value) || name === 'divvar' && value === 0) fail('invalid');
          const current = api.getVariables();
          const next = String(Number(current[key] ?? 0) * (name === 'mulvar' ? value : 1 / value));
          api.replaceVariables({...current, [key]: next});
          pipe = next;
          continue;
        }
        if (name === 'listvar') {
          pipe = Object.keys(api.getVariables()).join(' ');
          continue;
        }
        if (name === 'stop') {
          api.stopAllGeneration();
          pipe = '';
          continue;
        }
        if (name === 'trigger') {
          const generated = await api.generate({});
          pipe = typeof generated === 'string' ? generated : '';
          if (pipe) messages.push({role: 'assistant', message: pipe});
          continue;
        }
        if (name === 'continue' || name === 'impersonate') {
          const generated = await api.generate({});
          const text = typeof generated === 'string' ? generated : '';
          pipe = text;
          if (text) messages.push({role: name === 'continue' ? 'assistant' : 'user', message: text});
          continue;
        }
        if (name === 'inject') {
          const id = `slash-inject-${injected.length}-${Date.now()}`;
          await api.injectPrompts([{id, content: argument, position: 'inChat', depth: 0, role: 'system'}]);
          injected.push(id);
          pipe = '';
          continue;
        }
        if (name === 'listinjects') {
          pipe = injected.join(' ');
          continue;
        }
        if (name === 'flushinject') {
          api.uninjectPrompts([...injected]);
          injected.length = 0;
          pipe = '';
          continue;
        }
        if (name === 'echo' || name === 'pass') {
          pipe = argument;
          continue;
        }
        if (name === 'send') {
          messages.push({role: 'user', message: argument});
          pipe = '';
          continue;
        }
        if (name === 'sys' || name === 'comment') {
          messages.push({role: 'system', message: argument, is_hidden: name === 'comment'});
          pipe = '';
          continue;
        }
        if (name === 'sendas') {
          const index = argument.indexOf('=');
          if (index <= 0) fail('invalid');
          messages.push({role: 'assistant', name: argument.slice(0, index).trim(),
            message: argument.slice(index + 1)});
          pipe = '';
          continue;
        }
        fail('unsupported');
      }
      // 单个批次写入：任一命令失败时不会留下部分消息。
      if (messages.length) await api.createChatMessages(messages);
      return pipe;
    } catch (error) {
      try {
        api.replaceVariables(original);
      } catch (_) {}
      throw error;
    }
  }
  return {
    triggerSlash: raw => run(raw),
    triggerSlashWithResult: raw => run(raw).then(pipe => ({pipe})),
  };
}
