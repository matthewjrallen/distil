import { build } from 'esbuild';
import { readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const resources = new URL('../Sources/OptimiserCore/Resources/', import.meta.url);
const result = await build({
  absWorkingDir: new URL('.', import.meta.url).pathname,
  entryPoints: ['bridge.js'],
  // Bundle the pinned browser entry from source so both policies share css-tree.
  alias: { 'svgo/browser': fileURLToPath(new URL('node_modules/svgo/lib/svgo.js', import.meta.url)) },
  bundle: true,
  minify: true,
  format: 'iife',
  target: 'safari18',
  legalComments: 'inline',
  write: false,
});

const licenses = [
  ['svgo', 'LICENSE'],
  ['css-select', 'LICENSE'],
  ['css-what', 'LICENSE'],
  ['boolbase', '../../licenses/boolbase.txt'],
  ['domhandler', 'LICENSE'],
  ['domutils', 'LICENSE'],
  ['dom-serializer', 'LICENSE'],
  ['domelementtype', 'LICENSE'],
  ['entities', 'LICENSE'],
  ['nth-check', 'LICENSE'],
  ['css-tree', 'LICENSE'],
  ['mdn-data', 'LICENSE'],
  ['source-map-js', 'LICENSE'],
  ['csso', 'LICENSE'],
  ['csso/node_modules/css-tree', 'LICENSE'],
  ['csso/node_modules/mdn-data', 'LICENSE'],
  ['sax', 'LICENSE.md'],
];
const notices = [];
for (const [name, license] of licenses) {
  const root = new URL(`node_modules/${name}/`, import.meta.url);
  const { version } = JSON.parse(await readFile(new URL('package.json', root), 'utf8'));
  notices.push(`--- ${name} ${version} ---\n${await readFile(new URL(license, root), 'utf8')}`);
}
const outputs = [
  ['svgo.js', result.outputFiles[0].text],
  ['SVGO-Licenses.txt', notices.join('\n')],
];
for (const [name, contents] of outputs) {
  const output = new URL(name, resources);
  if (process.argv.includes('--verify')) {
    if (await readFile(output, 'utf8') !== contents) throw new Error(`Outdated resource: ${name}`);
  } else {
    await writeFile(output, contents);
  }
}
