// 通过公开 SDK 注册酒馆聊天记录导出。
import {encodeChat} from './chat.js';
export {importResources} from './application_import.js';

export async function activate({sdk: nyx}) {
  if (!nyx) throw new Error('sdk_unavailable');
  await nyx.ui.register({id: 'settings', slot: 'pluginSettings', label: '酒馆格式设置', iconName: 'settings'});
  await nyx.extensions.registerExporter({
    id: 'st-chat-jsonl', label: '导出为酒馆聊天记录',
    fileName: 'chat.jsonl', mimeType: 'application/json', includeConversation: true,
    callback: async ({conversation}) => encodeChat(conversation, await nyx.settings.read()),
  });
}
