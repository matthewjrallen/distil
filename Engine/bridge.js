import { optimize, VERSION, builtinPlugins } from 'svgo/browser';

globalThis.svgOptimiser = Object.freeze({
  version: VERSION,
  plugins: builtinPlugins.map(({ name }) => name),
  optimize(source, configuration) {
    return optimize(source, JSON.parse(configuration)).data;
  },
});
