import { optimize, VERSION, builtinPlugins } from 'svgo/browser';
import { classPlugins } from './classes.js';

function run(source, configuration) {
  const { distilClasses, ...config } = JSON.parse(configuration);
  const warnings = new Set();
  if (distilClasses && distilClasses.mode !== 'preserve') {
    const policy = classPlugins(distilClasses, builtinPlugins, warnings);
    config.plugins = [...policy.plugins, ...config.plugins.map(plugin => {
      const name = typeof plugin === 'string' ? plugin : plugin.name;
      if (name !== 'removeStyleElement' && name !== 'inlineStyles') return plugin;
      const builtin = builtinPlugins.find(entry => entry.name === name);
      return {
        name: 'distil-checked-' + name,
        fn(root, params, info) {
          if (!policy.protectStyles()) return builtin.fn(root, { ...plugin.params, ...params }, info);
        },
      };
    })];
  }
  return { data: optimize(source, config).data, warnings: [...warnings] };
}

globalThis.svgOptimiser = Object.freeze({
  version: VERSION,
  plugins: builtinPlugins.map(({ name }) => name),
  optimize(source, configuration) {
    return run(source, configuration).data;
  },
  optimizeDetailed(source, configuration) {
    return JSON.stringify(run(source, configuration));
  },
});
