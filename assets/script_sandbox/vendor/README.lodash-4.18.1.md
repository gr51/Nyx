# Lodash 4.18.1 browser ESM

Source: the unmodified `lodash@4.18.1` npm package from `https://registry.npmjs.org`.
The package's `dist.integrity` is
`sha512-dMInicTPVE8d1e5otfwmmjlxkZoUpiVLwyeTdUsi/Caj/gfzzblBcCE5sRHV/AsjuCmxWrte2TNGSYuCeCq+0Q==`.
License: `LICENSE.lodash-4.18.1.txt`, copied unchanged from its `LICENSE`.
The callable default export is published as the sandbox's `_` global, including
Lodash's normal chain API. It does not expose any additional native capability.

Build, without modifying package source, using `esbuild@0.25.5`:

```sh
npm install --prefix <temporary-directory> --ignore-scripts --registry=https://registry.npmjs.org --no-save --package-lock=false lodash@4.18.1 esbuild@0.25.5
node <temporary-directory>/node_modules/esbuild/bin/esbuild <temporary-directory>/node_modules/lodash/lodash.js --bundle --format=esm --platform=browser --target=es2022 --minify --legal-comments=inline --outfile=assets/compatibility/vendor/lodash-4.18.1.js
```

The output is 73164 bytes, SHA-256
`6b241bbceb019f0139a6a8ef201e8485702de6eb56553d71315a27c81cf9ee0e`.
The license is 1952 bytes, SHA-256
`f71e8ed126b46346494aad5486874cd8f0aafe95092ed67d2e3cb6110f939abc`.
Both are checked by the offline catalog; native global registration independently
checks the script digest. No CDN aliases claim byte identity with this bundle.
