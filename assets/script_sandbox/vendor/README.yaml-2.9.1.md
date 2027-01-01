<!-- 记录离线 YAML 运行库的官方来源、许可证、可复现构建方式与完整性摘要。 -->
# YAML 2.9.1

全局 `YAML` 使用与 JS-Slash-Runner 相同的 npm `yaml` 包，而不是 `js-yaml` 的方法别名。官方实现提供 `parseDocument`、`Document`、merge、锚点、错误诊断及跨文档对象序列化；没有改写第三方源码。`js-yaml` 已登记的精确 URL 仍使用原有独立版本。

- 官方包：`https://registry.npmjs.org/yaml/-/yaml-2.9.1.tgz`
- 包 SHA-256：`4ef6c54cf559b8a207b7b518378230805a1c84af239b14960e8c67c7d59de5d3`
- 许可证：ISC；原文位于 `LICENSE.yaml-2.9.1.txt`
- 入口：官方包 `browser/index.js`
- 固定构建器：esbuild 0.25.5

在仓库外解包官方 npm 归档后构建：

```sh
npm exec --yes --package=esbuild@0.25.5 -- esbuild package/browser/index.js \
  --bundle --format=esm --platform=browser --minify --legal-comments=eof \
  --outfile=yaml-2.9.1.js
```

| 文件 | 字节 | SHA-256 |
| --- | ---: | --- |
| `yaml-2.9.1.js` | 103860 | `f2703002fda7bee0a10aa1b91ec594fb94024be8fa071bba4ef115ba1b77291b` |
| `LICENSE.yaml-2.9.1.txt` | 738 | `5bba27375d93e9119f76c1015f7672cf9ad5f70952296e0842fb2243d6376869` |

打包产物不登记 CDN 原始响应别名，避免把单文件构建冒充未打包 ESM。宿主只按清单中的精确文件名及摘要发布该模块。
