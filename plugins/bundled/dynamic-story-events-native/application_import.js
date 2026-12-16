// 注册剧情事件短语导入，不依赖聊天会话或模型生成。
import {importEvents} from './model.js';

export async function activate({sdk}) {
  await sdk.extensions.registerImporter({
    id: 'story-events', label: '剧情事件短语', priority: 0,
    callback: ({bytes}) => importEvents(bytes),
  });
}
