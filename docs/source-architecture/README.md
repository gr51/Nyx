# 全源码文件级架构图

打开 [index.html](index.html) 查看可缩放、可搜索的完整架构图。页面内嵌全部图数据、样式与交互代码，同时携带 SVG、CSV 和 JSON 的完整下载字节，单独复制 HTML 后仍可查看和下载。

- 每个源码或插件工件文件对应一个节点，展示职责、行数或字节数和主要声明。点击可展开具名声明、源码行号及入向和出向关系。
- 目录筛选可跳到模块，也可按路径、职责、类名、方法名检索。
- 右侧提供主要调度链。选中文件后会突出相关文件和关系。
- 完整 SVG 包含全部文件节点和文件关系，可放大查看或用于排版。[architecture.svg](architecture.svg)
- CSV 保存文件清单与原始字节 SHA-256，JSON 保存节点、声明、关系及提取依据。[files.csv](files.csv) · [architecture.json](architecture.json)

## 范围

覆盖 `lib/`、Android 生产与构建源码、`assets/` 随包 JavaScript、`pigeons/`、`tool/` 和非测试开发脚本，包含生成源码及第三方脚本文件。插件范围纳入 `plugins/bundled/` 的 ESM 源码、八项 `manifest.json`、可信 `catalog.json`，以及 `assets/plugins/bundled/` 的八项 TPG 安装工件。

排除 `test/`、`androidTest/`、测试脚本、普通构建输出、缓存、图片等二进制素材与说明文档。图以生成时的磁盘源码和 TPG 为快照，包含当时的未提交改动。

## 关系含义

箭头由引用或调用方指向目标定义文件。

| 关系 | 提取依据 |
| --- | --- |
| 导入、导出、库分片 | Dart AST 指令及原始 URI |
| 静态调用、构造、函数引用 | Dart analyzer 解析得到的目标元素与源码行号 |
| 继承、实现、类型及符号引用 | Dart 类型解析，Kotlin/Java 唯一类型名匹配标为符号引用 |
| JavaScript 模块导入 | 预装插件 ESM 的相对 import 路径 |
| 插件入口与依赖 | manifest 的 entry、applicationImportEntry 与 dependencies |
| TPG 成员 | 安装工件 ZIP 中的实际文件与对应 bundled 源码 |
| 平台通道、生成、事件、装配绑定 | 核对过的生成配置、端口注册与回调代码 |
| 资源、文件路径引用 | 源码中明确的本地路径字面量 |

接口调用指向接口声明，具体实现通过装配关系补充。函数引用表示可传递或注册的函数，调用次数记录源码出现次数。执行顺序由右侧调度链和相关源码说明。

文件说明优先读取源码首部的职责注释。生成文件、第三方库、manifest 和 TPG 各自标明身份。所有文件都进入文件表和图节点，包括没有跨文件关系的文件。声明详情包含类、函数、构造器、方法、字段、枚举和类型别名，不展开函数局部变量。每个文件的 SHA-256 均按磁盘原始字节计算。

## 更新

在项目根目录使用已有依赖执行以下命令。

```powershell
python -I tool/source_architecture/build.py --dart 'E:/Program Files/flutter-sdk/flutter/bin/dart.bat'
```

生成器由 `tool/source_architecture/` 中的源码构成，图中也包含这些工具文件。`verified_links.json` 保存人工核对的跨语言与动态装配关系，使用源码锚点在生成时定位行号。锚点失效时生成会停止，相关源码变化后应重新核对绑定。
