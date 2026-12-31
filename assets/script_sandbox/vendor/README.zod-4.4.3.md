# Zod 4.4.3 browser ESM

The compatibility runtime's global `z` follows the version pinned by
`JS-Slash-Runner/package.json` (4.4.3). The original Zod 3.24.4 asset and its
exact CDN aliases remain available for explicit versioned imports.

Source: the unmodified `zod@4.4.3` npm package from `https://registry.npmjs.org`.
License: `LICENSE.zod-4.4.3.txt`, copied unchanged from that package's `LICENSE`.
The package is bundled, not patched, using `esbuild@0.25.5`:

```sh
npm install --prefix <temporary-directory> --ignore-scripts --registry=https://registry.npmjs.org --no-save --package-lock=false zod@4.4.3 esbuild@0.25.5
node <temporary-directory>/node_modules/esbuild/bin/esbuild <temporary-directory>/node_modules/zod/index.js --bundle --format=esm --platform=browser --target=es2022 --minify --legal-comments=inline --outfile=assets/compatibility/vendor/zod-4.4.3.js
```

The output is 330739 bytes, SHA-256
`253818b07a88cf19fa3eb732379faae025235226c95d604d125e43c8ad0a16d6`.
The license is 1072 bytes, SHA-256
`3f1189b28e3866e0d979968d466b78f813f76827cfdca1fbb124cc0a5c8841f8`.
Both are verified by the offline catalog; the native global binding independently
checks the asset digest. No CDN alias is assigned to the bundled output, since
it is not byte-identical to any individual upstream module.
