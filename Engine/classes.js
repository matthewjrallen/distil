import { ident, parse, walk } from 'css-tree';

const svgNamespace = 'http://www.w3.org/2000/svg';
const splitClasses = (value) => value.split(/[\t\n\f\r ]+/).filter(Boolean);

export function classPlugins(options, builtins, warnings) {
  const inlineStyles = builtins.find(({ name }) => name === 'inlineStyles');
  const removeAttrs = builtins.find(({ name }) => name === 'removeAttrs');
  let analysis;
  let finished = false;
  let protectStyles = false;

  function inspect(root) {
    const used = new Set();
    const elements = [];
    let uncertain = false;
    let inlineSafe = true;
    const nodes = root.children.map(node => [node, { '': svgNamespace }]);

    function inspectCSS(text, context) {
      const invalid = () => { uncertain = true; inlineSafe = false; };
      try {
        const ast = parse(text, { context, onParseError: invalid });
        walk(ast, (node) => {
          if (node.type === 'ClassSelector') used.add(ident.decode(node.name));
          if (node.type === 'AttributeSelector' &&
              ident.decode(node.name.name).split('|').at(-1)?.toLowerCase() === 'class') {
            uncertain = true;
            inlineSafe = false;
          }
          if (node.type === 'Raw') invalid();
          if (node.type === 'Atrule') {
            inlineSafe = false;
            if (['import', 'scope', 'namespace'].includes(node.name.toLowerCase())) uncertain = true;
          }
          if (['PseudoClassSelector', 'PseudoElementSelector', 'NestingSelector'].includes(node.type)) inlineSafe = false;
          if (node.type === 'NestingSelector') uncertain = true;
          if (node.type === 'Declaration' && node.property.startsWith('--')) inlineSafe = false;
          if (node.type === 'Function') {
            const name = node.name.toLowerCase();
            if (name === 'var' || name === 'attr') inlineSafe = false;
            if (name === 'attr') uncertain = true;
          }
        });
      } catch { invalid(); }
    }

    while (nodes.length) {
      const [node, inherited] = nodes.pop();
      if (node.type === 'instruction' && node.name.toLowerCase() === 'xml-stylesheet') {
        uncertain = true;
        inlineSafe = false;
      }
      if (node.type !== 'element') continue;
      const attributes = node.attributes;
      let namespaces = inherited;
      for (const [key, value] of Object.entries(attributes)) {
        if (key === 'xmlns' || key.startsWith('xmlns:')) {
          if (namespaces === inherited) namespaces = { ...inherited };
          namespaces[key === 'xmlns' ? '' : key.slice(6)] = value;
        }
        if (/^on/i.test(key) || /^(?:href|xlink:href)$/i.test(key) && /^javascript:/i.test(value.trim())) {
          uncertain = true;
          inlineSafe = false;
        }
      }
      const parts = node.name.split(':');
      const local = parts.at(-1).toLowerCase();
      const namespace = namespaces[parts.length > 1 ? parts[0] : ''];
      if (namespace === svgNamespace && Object.hasOwn(attributes, 'class')) elements.push(node);
      if (['foreignobject', 'script', 'link'].includes(local) || attributes.media) {
        uncertain = true;
        inlineSafe = false;
      }
      if (namespace === svgNamespace && local === 'style') {
        if (node.name !== 'style' || (attributes.type && attributes.type !== 'text/css')) {
          uncertain = true;
          inlineSafe = false;
        } else {
          inspectCSS(node.children.filter(child => child.type === 'text' || child.type === 'cdata')
            .map(child => child.value).join(''), 'stylesheet');
        }
      }
      if (attributes.style) inspectCSS(attributes.style, 'declarationList');
      for (const child of node.children) nodes.push([child, namespaces]);
    }
    return { used, elements, uncertain, inlineSafe };
  }

  const plugins = [{
    name: 'distil-class-analysis',
    fn(root, params, info) {
      if (finished) return;
      analysis = inspect(root);
      if (!analysis.elements.length) return;
      warnings.add('CSS classes may be used by external stylesheets, animations or scripts. Review the optimised SVG in its intended context.');
      if (options.mode === 'unused' && analysis.uncertain) {
        if (options.inlineStyles) protectStyles = true;
        warnings.add('Unused-class removal kept all classes because some selectors, scripts or stylesheets could not be checked safely.');
        return;
      }
      if (!options.inlineStyles) return;
      if (!analysis.inlineSafe) {
        protectStyles = true;
        warnings.add('Class removal kept the classes and stylesheets because Distil could not safely inline the styling.');
        return;
      }
      return inlineStyles.fn(root, {
        onlyMatchedOnce: false, removeMatchedSelectors: false, useMqs: [''], usePseudos: [''],
      }, info);
    },
  }, {
    name: 'distil-class-removal',
    fn(root, params, info) {
      if (finished) return;
      finished = true;
      if (options.inlineStyles && !analysis.inlineSafe || options.mode === 'unused' && analysis.uncertain) return;
      const keep = new Set(options.keep);
      const remove = new Set(options.remove);
      const removeAttribute = removeAttrs.fn(root, { attrs: '*:class' }, info).element.enter;
      for (const node of analysis.elements) {
        if (options.mode === 'all' && keep.size === 0) {
          if (Object.keys(node.attributes).every(key => key === 'class' || key.toLowerCase() !== 'class')) {
            removeAttribute(node);
          }
          // The SVG attribute is case sensitive, and its value can contain line breaks.
          delete node.attributes.class;
          continue;
        }
        const classes = splitClasses(node.attributes.class);
        const remaining = classes.filter(name => keep.has(name) ||
          (options.mode === 'unused' && analysis.used.has(name)) ||
          (options.mode === 'selected' && !remove.has(name)));
        if (!remaining.length) delete node.attributes.class;
        else if (remaining.length !== classes.length) node.attributes.class = remaining.join(' ');
      }
    },
  }];
  return { plugins, protectStyles: () => protectStyles };
}
