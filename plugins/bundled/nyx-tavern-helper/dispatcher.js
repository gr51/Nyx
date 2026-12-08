// 分发酒馆助手沙箱操作，业务映射留在包内，持久化只使用当前请求绑定的公共 SDK。
import {bounded, fail, own, keys, object, text, integer, requestContext, documentBytes} from './protocol.js';
import {characterDto, characterInput, characterPortraitBytes, personaDto, personaInput, resolvePersonaAvatar, presetDto, resourceByName, worldbookDto, replaceWorldbook} from './resources.js';
import {scriptOperation} from './scripts.js';

export function createDispatcher(isLive) {
  let pending = 0;
  return async (request, signal) => {
    if (pending >= 12) fail('busy');
    pending++;
    try {
      const context = requestContext(request, signal, isLive);
      const envelope = object(request.message);
      if (envelope.method !== 'sandbox.message') fail('unsupported');
      const payload = bounded(object(object(envelope.params).message));
      keys(payload, ['method', 'params']);
      const method = text(payload.method, 128, false), args = object(payload.params ?? {});
      const result = await dispatch(context, envelope, method, args);
      context.check();
      return bounded(result ?? null);
    } finally { pending--; }
  };
}

async function dispatch(context, envelope, method, args) {
  const {call, document} = context;
  switch (method) {
    case 'context.read': {
      keys(args, []);
      const character = await document('character.read');
      const persona = await document('personas.current');
      return {character, persona, messageIndex: envelope.messageIndex ?? null,
        selection: envelope.selection ?? null, scriptId: envelope.backgroundScriptId ?? null};
    }
    case 'character.catalog':
      keys(args, []);
      return document('characters.list');
    case 'character.get': {
      keys(args, ['name']);
      const name = args.name ?? 'current';
      if (name === 'current') return characterDto(await document('character.read'));
      const stored = await document('characters.documents.read', {idOrName: text(name, 256, false)});
      if (!stored) fail('not_found');
      const content = object(stored.content);
      const raw = ['chara_card_v2', 'chara_card_v3'].includes(content.spec) ? object(content.data) : content;
      const summary = await document('characters.get', {idOrName: text(name, 256, false)});
      return characterDto(summary?.avatarPath != null ? {...raw, avatarPath: summary.avatarPath} : raw);
    }
    case 'character.create':
    case 'character.update': {
      keys(args, ['name', 'character']);
      const character = keys(args.character, ['name', 'avatar', 'description', 'personality', 'scenario', 'first_messages']);
      // 公开创建端口只保存一条开场；无法保存的候选与字段直接拒绝。
      if (character.first_messages != null && (!Array.isArray(character.first_messages) || character.first_messages.length > 1)) fail('unsupported');
      if (method === 'character.update' && character.first_messages != null) fail('unsupported');
      for (const [key, value] of Object.entries(character)) {
        if (key === 'avatar') continue;
        if (key === 'first_messages') value.forEach(item => text(item)); else text(value);
      }
      const name = text(args.name, 256, false);
      if (method === 'character.create' && character.name != null && character.name !== name) fail('unsupported');
      if (own(character, 'avatar')) {
        if (method === 'character.create') {
          const portraitBytes = characterPortraitBytes(null, character);
          const {avatar: _avatar, ...basic} = character;
          const receipt = await document('characters.create', {name, character: basic});
          if (receipt?.created === true && portraitBytes) {
            const stored = await document('characters.documents.read', {idOrName: receipt.id});
            if (!stored) fail('not_found');
            await document('characters.documents.replace', {characterId: stored.characterId,
              contentBytes: documentBytes(stored.content), expectedBytes: documentBytes(stored.content), portraitBytes});
          }
          return receipt;
        }
        const stored = await document('characters.documents.read', {idOrName: name});
        if (!stored) fail('not_found');
        const summary = await document('characters.get', {idOrName: stored.characterId});
        const details = {avatarPath: summary?.avatarPath ?? null};
        const portraitBytes = characterPortraitBytes(stored.content, character, details);
        const next = characterInput(stored.content, character, details);
        const saved = await document('characters.documents.replace', {characterId: stored.characterId,
          contentBytes: documentBytes(next), expectedBytes: documentBytes(stored.content),
          ...(portraitBytes ? {portraitBytes} : {})});
        return {created: false, id: saved?.id ?? stored.characterId};
      }
      return document(method === 'character.create' ? 'characters.create' : 'characters.update',
        method === 'character.create' ? {name, character} : {idOrName: name, character});
    }
    case 'character.delete':
      keys(args, ['name', 'deleteChats']);
      if (args.deleteChats != null && typeof args.deleteChats !== 'boolean') fail('invalid');
      return call('characters.delete', {idOrName: text(args.name, 256, false), deleteChats: args.deleteChats === true});
    case 'persona.get': {
      keys(args, ['name']);
      return personaDto(await document(args.name == null || args.name === 'current' ? 'personas.current' : 'personas.get',
        args.name == null || args.name === 'current' ? {} : {idOrName: text(args.name, 256, false), scope: 'global'}));
    }
    case 'persona.catalog': {
      keys(args, []);
      const result = await document('personas.catalog');
      return {...result, items: result.items.map(personaDto)};
    }
    case 'persona.create':
    case 'persona.update': {
      keys(args, ['name', 'persona', 'expectedRevision']);
      const name = text(args.name, 96, false);
      const existing = method === 'persona.update' ? await document('personas.get', {idOrName: name, scope: 'global'}) : null;
      const resolved = await resolvePersonaAvatar(context, object(args.persona), existing);
      const persona = personaInput(name, resolved, existing);
      const parameters = {persona, expectedRevision: integer(args.expectedRevision)};
      if (method === 'persona.update') parameters.idOrName = name;
      await document(method === 'persona.create' ? 'personas.create' : 'personas.update', parameters);
      return true;
    }
    case 'persona.delete':
      keys(args, ['name', 'expectedRevision']);
      return call('personas.delete', {idOrName: text(args.name, 256, false), expectedRevision: integer(args.expectedRevision)});
    case 'persona.session':
      keys(args, ['name']);
      return personaDto(await document('personas.setSession', {idOrName: args.name == null ? null : text(args.name, 256, false)}));
    case 'preset.get': {
      keys(args, ['name']);
      const result = args.name == null || args.name === 'in_use'
        ? await document('resources.currentPreset') : await resourceByName(context, 'preset', args.name);
      return presetDto(result);
    }
    case 'preset.names':
      keys(args, []);
      return (await call('resources.list', {kind: 'preset', scope: 'session'})).map(item => item.name);
    case 'preset.session': {
      keys(args, ['name']);
      const preset = await resourceByName(context, 'preset', text(args.name, 256, false));
      const selection = await document('resources.selection');
      await call('resources.setSelection', {contentBytes: documentBytes({presetMode: 'selected', presetId: preset.content.id}),
        expectedSessionRevision: selection.sessionRevision});
      return true;
    }
    case 'worldbook.names':
      keys(args, []);
      return (await call('resources.list', {kind: 'worldbook', scope: 'session'})).map(item => item.name);
    case 'worldbook.get': {
      keys(args, ['name']);
      const value = await resourceByName(context, 'worldbook', args.name);
      return {entries: worldbookDto(value), expected: {id: value.content.id, revision: value.content.revision, catalogRevision: value.catalogRevision}};
    }
    case 'worldbook.replace': {
      keys(args, ['name', 'entries', 'expected']);
      await replaceWorldbook(context, args.name, args.entries, object(args.expected));
      return true;
    }
    case 'worldbook.bindings': {
      keys(args, []);
      const selection = await document('resources.selection');
      const books = await call('resources.list', {kind: 'worldbook', scope: 'session'});
      const name = id => {
        if (id == null) return null;
        const item = books.find(book => book.id === id);
        if (!item) fail('not_found');
        return item.name;
      };
      return {primary: name(selection.characterWorldbookId), additional: selection.characterAdditionalWorldbookIds.map(name),
        chat: selection.worldbookIds.map(name), global: selection.defaultWorldbookIds.map(name)};
    }
    case 'worldbook.bindChat': {
      keys(args, ['name']);
      const book = await resourceByName(context, 'worldbook', args.name);
      const selection = await document('resources.selection');
      await call('resources.setSelection', {contentBytes: documentBytes({worldbookIds: [book.content.id]}),
        expectedSessionRevision: selection.sessionRevision});
      return null;
    }
    case 'script.read': case 'script.info': case 'script.replace':
      keys(args, method === 'script.read' ? [] : method === 'script.info' ? ['info'] : ['trees', 'expected']);
      return scriptOperation(context, envelope.backgroundScriptId, method, args);
    case 'display.message':
      keys(args, ['index']);
      return document('display.message', {index: integer(args.index, 0, 1023)});
    case 'models.list':
      keys(args, ['apiurl', 'key']);
      return call('models.list', {baseUrl: text(args.apiurl, 2048, false), apiKey: text(args.key ?? '', 4096)});
    case 'macro.expand':
      keys(args, ['text']);
      return call('macros.expand', {text: text(args.text)});
    case 'draft.set':
      keys(args, ['text']);
      await call('chat.setDraft', {text: text(args.text)});
      return null;
    case 'ui.popup':
      return call('ui.popup', keys(args, ['kind', 'title', 'message', 'defaultValue', 'confirmLabel', 'cancelLabel', 'multiline', 'customButtons']));
    case 'ui.notice':
      return call('ui.notify', keys(args, ['kind', 'title', 'message', 'durationMs', 'id']));
    case 'ui.clear':
      return call('ui.clearNotices', keys(args, ['id']));
    case 'file.read':
      keys(args, ['path']);
      return call('files.read', {path: text(args.path, 240, false)});
    case 'file.write':
      keys(args, ['path', 'bytes', 'mimeType']);
      if (!Array.isArray(args.bytes) || args.bytes.length > 8192 || args.bytes.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) fail('limit');
      return call('files.write', {path: text(args.path, 240, false), bytes: args.bytes, mimeType: text(args.mimeType ?? 'application/octet-stream', 128, false)});
    case 'file.delete':
      keys(args, ['path']);
      return call('files.delete', {path: text(args.path, 240, false)});
    case 'packages.list':
      keys(args, []);
      return call('packages.list');
    default:
      fail('unsupported');
  }
}
