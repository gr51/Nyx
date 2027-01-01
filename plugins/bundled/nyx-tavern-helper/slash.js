// 解释酒馆 Slash 的常用子集：变量在失败时回滚，消息整批写入，未实现命令明确报错。
export function createSlashApi({api, fail, sendMessage, setDraft, showPopup}) {
  const injected = [];
  const splitPipes = text => {
    const parts = [];
    let current = '';
    for (let i = 0; i < text.length; i++) {
      const ch = text[i];
      if (ch === '\\' && text[i + 1] === '|') {
        current += '|';
        i++;
      } else if (ch === '|') {
        parts.push(current);
        current = '';
      } else {
        current += ch;
      }
    }
    parts.push(current);
    return parts;
  };
  const namedMessage = argument => {
    const match = /^name=(?:"([^"]*)"|'([^']*)'|([^\s"']+))(?:\s+([\s\S]*))?$/.exec(argument);
    if (!match) fail('invalid');
    const speaker = (match[1] ?? match[2] ?? match[3]).trim();
    if (!speaker) fail('invalid');
    return {name: speaker, message: match[4] ?? ''};
  };
  async function run(raw) {
    if (typeof raw !== 'string') fail('invalid');
    const chatValues = await api.getVariables({type: 'chat'});
    const original = new Map([['chat', JSON.parse(JSON.stringify(chatValues))]]);
    const readVariables = async options => {
      const values = await api.getVariables(options);
      if (!original.has(options.type)) original.set(options.type, JSON.parse(JSON.stringify(values)));
      return values;
    };
    const messages = [];
    let pipe = '';
    try {
      for (const part of splitPipes(raw)) {
        const command = part.trim();
        if (!command) continue;
        if (!command.startsWith('/')) fail('unsupported');
        const space = command.indexOf(' ');
        const name = (space < 0 ? command.slice(1) : command.slice(1, space)).toLowerCase();
        const argument = (space < 0 ? '' : command.slice(space + 1)).replaceAll('{{pipe}}', pipe).trim();
        const options = {type: name.endsWith('globalvar') ? 'global' : 'chat'};
        if (name === 'getvar' || name === 'getglobalvar') {
          if (name === 'getglobalvar' && !argument) fail('invalid');
          const value = (await readVariables(options))[argument];
          pipe = value == null ? '' : String(value);
          continue;
        }
        if (name === 'setvar' || name === 'addvar' || name === 'setglobalvar' ||
            name === 'addglobalvar' || name === 'setchatvar') {
          let key, value;
          const named = /^key=(?:"([^"]*)"|'([^']*)'|([^\s"']+))\s+(?:value=)?([\s\S]*)$/.exec(argument);
          if (named) {
            key = (named[1] ?? named[2] ?? named[3]).trim();
            value = named[4] ?? '';
          } else {
            const index = argument.indexOf('=');
            if (index <= 0) fail('invalid');
            key = argument.slice(0, index).trim();
            value = argument.slice(index + 1);
          }
          if (!key) fail('invalid');
          const current = await readVariables(options);
          const next = name === 'addvar' || name === 'addglobalvar'
            ? String(Number(current[key] ?? 0) + Number(value)) : value;
          if (name === 'addglobalvar' && !Number.isFinite(Number(next))) fail('invalid');
          await api.replaceVariables({...current, [key]: next}, options);
          pipe = next;
          continue;
        }
        if (name === 'delvar') {
          await api.deleteVariable(argument, {type: 'chat'});
          pipe = '';
          continue;
        }
        if (name === 'delglobalvar') {
          if (!argument) fail('invalid');
          const current = {...await readVariables(options)};
          delete current[argument];
          await api.replaceVariables(current, options);
          pipe = '';
          continue;
        }
        if (name === 'flushvar') {
          if (argument) fail('invalid');
          await api.replaceVariables({}, {type: 'chat'});
          pipe = '';
          continue;
        }
        if (name === 'mulvar' || name === 'divvar') {
          const index = argument.indexOf('=');
          if (index <= 0) fail('invalid');
          const key = argument.slice(0, index).trim(), value = Number(argument.slice(index + 1));
          if (!Number.isFinite(value) || name === 'divvar' && value === 0) fail('invalid');
          const current = await api.getVariables({type: 'chat'});
          const next = String(Number(current[key] ?? 0) * (name === 'mulvar' ? value : 1 / value));
          await api.replaceVariables({...current, [key]: next}, {type: 'chat'});
          pipe = next;
          continue;
        }
        if (name === 'listvar') {
          pipe = Object.keys(await api.getVariables({type: 'chat'})).join(' ');
          continue;
        }
        if (name === 'buttons') {
          pipe = (await api.getScriptButtons()).map(button => button.name).join(' ');
          continue;
        }
        if (name === 'stop') {
          api.stopAllGeneration();
          pipe = '';
          continue;
        }
        if (name === 'trigger') {
          // 常见酒馆开场/选项组合 `/send <正文> | /trigger`：直接走宿主原生发送，一步写入用户消息并流式生成。
          if (typeof sendMessage === 'function' && messages.length === 1 && messages[0].role === 'user' && !messages[0].is_hidden) {
            const pending = messages.splice(0)[0];
            await sendMessage(pending.message);
            pipe = '';
            continue;
          }
          if (messages.length) await api.createChatMessages(messages.splice(0));
          const generated = await api.generate({});
          pipe = typeof generated === 'string' ? generated : '';
          if (pipe) messages.push({role: 'assistant', message: pipe});
          continue;
        }
        if (name === 'continue' || name === 'impersonate') {
          if (messages.length) await api.createChatMessages(messages.splice(0));
          const generated = await api.generate(argument ? {user_input: argument} : {});
          const text = typeof generated === 'string' ? generated : '';
          pipe = text;
          if (text) messages.push({role: name === 'continue' ? 'assistant' : 'user', message: text});
          continue;
        }
        if (name === 'inject') {
          const id = `slash-inject-${injected.length}-${Date.now()}`;
          await api.injectPrompts([{id, content: argument, position: 'in_chat', depth: 0, role: 'system'}]);
          injected.push(id);
          pipe = '';
          continue;
        }
        if (name === 'setinput') {
          if (typeof setDraft === 'function') await setDraft(argument);
          pipe = argument;
          continue;
        }
        if (name === 'hide' || name === 'unhide') {
          const hide = name === 'hide';
          const target = argument || '{{lastMessageId}}';
          if (messages.length && (!argument || argument === '-1' || /^(?:\{\{lastMessageId\}\}|lastMessageId)$/i.test(argument))) {
            messages[messages.length - 1].is_hidden = hide;
            pipe = '';
            continue;
          }
          const matched = api.getChatMessages(target);
          if (matched.length) {
            await api.setChatMessages(matched.map(item => ({message_id: item.message_id, is_hidden: hide})));
          }
          pipe = '';
          continue;
        }
        if (name === 'popup') {
          if (typeof showPopup === 'function') {
            const res = await showPopup(argument);
            pipe = res == null ? '' : String(res);
          } else {
            pipe = '';
          }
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
        if (name === 'message' || name === 'force_send') {
          messages.push({role: 'assistant', message: argument});
          pipe = '';
          continue;
        }
        if (name === 'cut') {
          const limit = argument ? Number(argument) : 200;
          if (!Number.isSafeInteger(limit) || limit < 0) fail('invalid');
          pipe = Array.from(pipe).slice(0, limit).join('');
          continue;
        }
        if (name === 'random') {
          const choices = argument.split('|').map(item => item.trim()).filter(Boolean);
          if (!choices.length) fail('invalid');
          pipe = choices[Math.floor(Math.random() * choices.length)];
          continue;
        }
        if (name === 'send') {
          messages.push({role: 'user', message: argument});
          pipe = '';
          continue;
        }
        if (name === 'sys' || name === 'comment') {
          const value = name === 'sys' && argument.startsWith('name=')
            ? namedMessage(argument) : {message: argument};
          messages.push({role: 'system', ...value, is_hidden: name === 'comment'});
          pipe = '';
          continue;
        }
        if (name === 'sendas') {
          const index = argument.indexOf('=');
          if (index <= 0) fail('invalid');
          const value = argument.startsWith('name=') ? namedMessage(argument)
            : {name: argument.slice(0, index).trim(), message: argument.slice(index + 1)};
          messages.push({role: 'assistant', ...value});
          pipe = '';
          continue;
        }
        fail('unsupported');
      }
      // 单个批次写入：任一命令失败时不会留下部分消息。
      if (messages.length) await api.createChatMessages(messages);
      return pipe;
    } catch (error) {
      for (const [type, values] of original) {
        try {
          await api.replaceVariables(values, {type});
        } catch {}
      }
      throw error;
    }
  }
  return {
    triggerSlash: raw => run(raw),
    triggerSlashWithResult: raw => run(raw).then(pipe => ({pipe})),
  };
}
