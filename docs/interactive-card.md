# Nyx 卡片：回复、续写和离线素材

在 Android 聊天页点「卡片」，可查看当前会话最近的完整 HTML 文档（也可以是 HTML 代码围栏）。卡片脚本不会执行。卡片作者可在 HTML 中声明用户动作：

```html
<!doctype html>
<html lang="zh-CN">
<body>
  <button type="button" data-nyx-reply="我举起灯，往桥下看。">查看桥下</button>
  <button type="button" data-nyx-action="continue">续写</button>
</body>
</html>
```

- **回复**：点选后在 Nyx 的原生确认框查看或编辑正文，再点「发送」。提案最多 2048 个 UTF-16 代码单元；发送使用当前会话的模型、资源及生成流程。
- **续写**：只作用于最后一条可续写的角色回复，点选后仍需确认。
- **结果**：确认后回到正文，使用普通流式回复、停止、重试和会话保存。不向卡片脚本返回 Promise 或模型密钥。切换会话、回复版本或修改来源文档后，旧提案不能发送。

少量旧卡的字面量用法可以点选：例如 `onclick="triggerSlash('/send 我推开门 | /trigger')"` 和 `onclick="TavernHelper.generate({user_input: '我推开门'})"`。Nyx 只提取其中的字面回复，仍需原生确认；不会执行 `onclick`、斜杠命令、表达式、带插值的模板或脚本文件。此入口不是通用 TavernHelper 或 SillyTavern 扩展宿主。

## 只读变量

卡片文本节点可使用 `{{get_chat_variable::path}}`、`{{get_global_variable::path}}`、`{{get_character_variable::path}}` 和 `{{get_message_variable::path}}`。消息变量只读取产生该卡片的消息及当前选中版本；未提供的作用域不借用其他数据。支持嵌套键、数字下标和反斜杠转义的点。变量值只填入文本，不当作 HTML 或脚本执行。

## 包内素材

CHARX 导入时保留符合限制的声明素材：静态 PNG、JPEG、WebP、GIF 和 WOFF/WOFF2。卡片可在 `<img>` 中引用图片，或在 CSS `url(...)` 中引用图片及 `@font-face` 字体。可用包内相对路径（如 `assets/background/bridge.png`）或 `embeded://assets/background/bridge.png`；`embedded://` 和 `__asset:` 也可用。未被包内声明占用且配额允许时，`portrait.png` 指当前角色的托管头像。

只读取当前角色的托管素材，不扫描目录、不打开文件 URI、不下载远程资源。未登记的素材保持未加载。