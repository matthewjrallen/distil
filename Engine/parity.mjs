import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
import { optimize, VERSION } from 'svgo';

const bridge = new URL('../Sources/OptimiserCore/Resources/svgo.js', import.meta.url);
const fixtures = await Promise.all(['accessible.svg', 'interactive.svg', 'geometry.svg'].map((name) =>
  readFile(new URL('../Tests/Fixtures/' + name, import.meta.url), 'utf8')));
const sandbox = vm.createContext({});
vm.runInContext(await readFile(bridge, 'utf8'), sandbox);
assert.equal(sandbox.svgOptimiser.version, VERSION);
const settings = [
  {plugins: ['removeComments', 'removeDimensions', 'convertPathData'], floatPrecision: 2, multipass: true},
  {plugins: [{name: 'prefixIds', params: {prefix: 'fixture'}}], js2svg: {pretty: true, indent: '\t', finalNewline: true}},
  {plugins: [{name: 'cleanupIds', params: {preserve: ['title', 'description']}}]},
  {plugins: ['removeStyleElement'], multipass: true},
];
const jsc = process.argv[2];
for (const source of fixtures) {
  for (const config of settings) {
    const expected = optimize(source, config).data;
    assert.equal(sandbox.svgOptimiser.optimize(source, JSON.stringify(config)), expected);
    if (jsc) assert.equal(execFileSync(jsc, [bridge.pathname, JSON.stringify(config)], {input: source, encoding: 'utf8'}), expected);
  }
}
const malformed = await readFile(new URL('../Tests/Fixtures/malformed.svg', import.meta.url), 'utf8');
assert.throws(() => optimize(malformed, settings[0]));
assert.throws(() => sandbox.svgOptimiser.optimize(malformed, JSON.stringify(settings[0])));
if (jsc) assert.throws(() => execFileSync(jsc, [bridge.pathname, JSON.stringify(settings[0])], {input: malformed, stdio: 'pipe'}));
console.log(`SVGO ${VERSION} parity verified (${settings.length * fixtures.length} comparisons and invalid input${jsc ? ', including JavaScriptCore' : ''})`);
