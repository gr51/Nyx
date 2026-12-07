// 解释酒馆 Slash 的变量与发送子集；未实现的命令明确报错，不静默降级。
export function createSlashApi({api, fail}) {
  async function run(raw) {
    if (typeof raw !== 'string') fail('invalid');
    let pipe = '';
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
      if (name === 'trigger') {
        const generated = await api.generate({});
        if (typeof generated === 'string' && generated) {
          await api.createChatMessages([{role: 'assistant', message: generated}]);
          pipe = generated;
        } else pipe = '';
        continue;
      }
      if (name === 'send') {
        await api.createChatMessages([{role: 'user', message: argument}]);
        pipe = '';
        continue;
      }
      if (name === 'sys' || name === 'comment') {
        await api.createChatMessages([{role: 'system', message: argument, is_hidden: name === 'comment'}]);
        pipe = '';
        continue;
      }
      if (name === 'sendas') {
        const index = argument.indexOf('=');
        if (index <= 0) fail('invalid');
        await api.createChatMessages([{role: 'assistant', name: argument.slice(0, index).trim(),
          message: argument.slice(index + 1)}]);
        pipe = '';
        continue;
      }
      if (name === 'stop') {
        api.stopAllGeneration();
        pipe = '';
        continue;
      }
      if (name === 'listvar') {
        pipe = Object.keys(api.getVariables()).join(' ');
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
      fail('unsupported');
    }
    return pipe;
  }
  return {
    triggerSlash: raw => run(raw),
    triggerSlashWithResult: raw => run(raw).then(pipe => ({pipe})),
  };
}
