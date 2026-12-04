// This code is injected from the app bundle into an isolated WebKit content world.
enum PathEditorScript {
    static let page = """
    <!doctype html><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
    <style>
      html,body{margin:0;width:100%;height:100%;overflow:hidden}
      #stage{position:absolute;left:50%;top:50%;isolation:isolate}
      #outlines{position:absolute;inset:0;width:100%;height:100%;pointer-events:none;overflow:hidden}
    </style>
    <div id="stage"></div><svg id="outlines" aria-hidden="true"></svg>
    """

    static let bridge = #"""
    (() => {
        const ns = 'http://www.w3.org/2000/svg';
        const shapes = new Set(['path', 'rect', 'circle', 'ellipse', 'line', 'polygon', 'polyline', 'g']);
        const containers = new Set(['svg', 'a', 'switch', 'g']);
        const blocked = new Set(['script', 'foreignObject', 'animate', 'animateColor', 'animateMotion',
                                 'animateTransform', 'set', 'discard', 'handler', 'listener']);
        const properties = ['fill', 'stroke', 'stroke-width', 'opacity', 'fill-opacity', 'stroke-opacity', 'visibility'];
        const geometry = {
            path: ['d'], rect: ['x', 'y', 'width', 'height', 'rx', 'ry'], circle: ['cx', 'cy', 'r'],
            ellipse: ['cx', 'cy', 'rx', 'ry'], line: ['x1', 'y1', 'x2', 'y2'],
            polygon: ['points'], polyline: ['points']
        };
        const stage = document.getElementById('stage');
        const shadow = stage.attachShadow({mode: 'closed'});
        const mount = document.createElement('div');
        const base = document.createElement('style');
        const outlines = document.getElementById('outlines');
        const probe = '--distil-' + Math.random().toString(36).slice(2) + '-';
        base.textContent = ':where(*){' + properties.map(key => probe + key + ':initial').join(';') +
            '} div > svg {width:100% !important;height:100% !important;display:block !important}' +
            ' * { animation:none !important;transition:none !important }';
        shadow.append(base, mount);

        let nodes = new Map(), ids = new WeakMap(), root, token, selected = new Set(), hover = null;
        let zoom = 1, pan = [0, 0], aspect = 1, drag, frame;
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 1;
        const ctx = canvas.getContext('2d', {willReadFrequently: true});
        const hexColours = new Map();

        function index(parent, prefix = '', group = null) {
            let order = 0;
            for (const element of parent.children) {
                const type = element.localName;
                if (element.namespaceURI !== ns || (!shapes.has(type) && !containers.has(type))) continue;
                const id = prefix ? prefix + '.' + order++ : String(order++);
                if (shapes.has(type)) {
                    nodes.set(id, {element, parent: group});
                    ids.set(element, id);
                }
                if (containers.has(type)) index(element, id, type === 'g' ? id : group);
            }
        }

        function scrub(element) {
            for (const child of Array.from(element.children)) {
                if (child.namespaceURI !== ns || blocked.has(child.localName)) child.remove();
                else scrub(child);
            }
            for (const attribute of Array.from(element.attributes)) {
                const name = attribute.localName.toLowerCase();
                const value = attribute.value.trim();
                const imageData = element.localName === 'image' &&
                    /^data:image\/(?:png|jpeg|gif|webp|avif);base64,/i.test(value);
                if (name.startsWith('on') || ['src', 'srcset', 'base', 'target', 'data'].includes(name) ||
                    (name === 'href' && !value.startsWith('#') && !imageData)) {
                    element.removeAttributeNode(attribute);
                }
            }
        }

        function markers(style, source) {
            if (!style) return;
            for (const property of properties) {
                const value = style.getPropertyValue(property);
                if (value) {
                    const encoded = encodeURIComponent(value).replace(/[!'()*]/g, ch => '%' + ch.charCodeAt(0).toString(16));
                    style.setProperty(probe + property, source + ':' + encoded, style.getPropertyPriority(property));
                }
            }
        }

        function markRules(rules) {
            for (const rule of rules) {
                markers(rule.style, 'css');
                if (rule.cssRules) markRules(rule.cssRules);
            }
        }

        function solid(value) {
            if (hexColours.has(value)) return hexColours.get(value);
            if (!ctx || !CSS.supports('color', value)) return null;
            ctx.clearRect(0, 0, 1, 1);
            ctx.fillStyle = value;
            const canonical = ctx.fillStyle;
            if (/^#[0-9a-f]{6}$/i.test(canonical)) {
                const hex = canonical.toUpperCase();
                hexColours.set(value, hex);
                return hex;
            }
            const match = canonical.match(/^rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?\)$/);
            let rgba;
            if (match) {
                rgba = [Number(match[1]), Number(match[2]), Number(match[3]), Math.round(Number(match[4] ?? 1) * 255)];
            } else {
                ctx.fillRect(0, 0, 1, 1);
                rgba = Array.from(ctx.getImageData(0, 0, 1, 1).data);
            }
            if (rgba[3] === 255) rgba.pop();
            const hex = '#' + rgba.map(byte => byte.toString(16).padStart(2, '0')).join('').toUpperCase();
            hexColours.set(value, hex);
            return hex;
        }

        function entry(element, style, key) {
            const value = style.getPropertyValue(key).trim();
            const marker = style.getPropertyValue(probe + key).trim();
            const cut = marker.indexOf(':');
            const raw = (cut < 0 ? element.getAttribute(key) : decodeURIComponent(marker.slice(cut + 1))) || '';
            const inherited = !raw || /^(inherit|unset)$/i.test(raw.trim());
            let origin = inherited ? 'Inherited / default' :
                cut < 0 ? 'Attribute' : marker.slice(0, cut) === 'inline' ? 'Inline CSS' : 'Stylesheet';
            if (/\bvar\(/i.test(raw)) origin += ' · CSS variable';
            const paint = key === 'fill' || key === 'stroke';
            let hex = null, kind = 'value';
            if (paint) {
                if (/\burl\(/i.test(value) || /\burl\(/i.test(raw)) kind = 'reference';
                else if (/^currentcolor$/i.test(raw.trim())) kind = 'currentColor';
                else if (value === 'none') kind = 'none';
                else if (hex = solid(value)) kind = 'solid';
                else kind = 'other';
            }
            return {value, raw, origin, hex, kind};
        }

        function snapshot() {
            const displayed = new WeakMap();
            function hasDisplay(element) {
                if (!(element instanceof SVGElement)) return true;
                if (displayed.has(element)) return displayed.get(element);
                const visible = getComputedStyle(element).display !== 'none' && hasDisplay(element.parentElement);
                displayed.set(element, visible);
                return visible;
            }
            return Array.from(nodes, ([id, node]) => {
                const {element, parent} = node;
                const style = getComputedStyle(element);
                const visible = style.visibility === 'visible' && hasDisplay(element);
                return {id, parent, type: element.localName, name: element.id ||
                            Array.from(element.children).find(child => child.localName === 'title')?.textContent?.trim() ||
                            element.getAttribute('aria-label') || '',
                        visible, classes: Array.from(element.classList), properties: Object.fromEntries(properties.map(key => [key, entry(element, style, key)]))};
            });
        }

        function size() {
            const w = Math.max(1, innerWidth - 24), h = Math.max(1, innerHeight - 24);
            const width = Math.min(w, h * aspect), height = width / aspect;
            stage.style.width = width + 'px';
            stage.style.height = height + 'px';
            mount.style.height = '100%';
            stage.style.transform = 'translate(-50%,-50%) translate(' + pan[0] + 'px,' + pan[1] + 'px) scale(' + zoom + ')';
            redraw();
        }

        function draw(id, stroke, width) {
            const node = nodes.get(id)?.element;
            if (!node?.getScreenCTM || !node.getBBox) return;
            try {
                const matrix = node.getScreenCTM();
                if (!matrix) return;
                let outline;
                const fields = geometry[node.localName];
                if (fields) {
                    outline = document.createElementNS(ns, node.localName);
                    const css = getComputedStyle(node);
                    for (const field of fields) {
                        let value = css.getPropertyValue(field).trim() || node.getAttribute(field);
                        if (field === 'd' && value?.startsWith('path(')) value = value.slice(6, -2);
                        if (value && value !== 'auto' && value !== 'none') outline.setAttribute(field, value);
                    }
                } else {
                    const box = node.getBBox();
                    if (!box.width && !box.height) return;
                    outline = document.createElementNS(ns, 'rect');
                    for (const field of ['x','y','width','height']) outline.setAttribute(field, box[field]);
                }
                outline.setAttribute('transform', 'matrix(' + [matrix.a,matrix.b,matrix.c,matrix.d,matrix.e,matrix.f].join(' ') + ')');
                outline.setAttribute('fill', 'none');
                outline.setAttribute('stroke', stroke);
                outline.setAttribute('stroke-width', width);
                outline.setAttribute('vector-effect', 'non-scaling-stroke');
                outlines.append(outline);
            } catch { /* Some hidden or empty SVG elements have no usable geometry. */ }
        }

        function redraw() {
            if (frame) cancelAnimationFrame(frame);
            frame = requestAnimationFrame(() => {
                frame = null;
                outlines.replaceChildren();
                for (const id of selected) draw(id, '#398AF3', 1.8);
                if (hover && !selected.has(hover)) draw(hover, '#78AEF2', 1.1);
            });
        }

        function hitAt(x, y) {
            const hit = shadow.elementFromPoint(x, y);
            for (let element = hit; element instanceof SVGElement; element = element.parentElement) {
                if (ids.has(element)) return ids.get(element);
            }
            return null;
        }

        function tell(id, additive) {
            window.webkit.messageHandlers.pathSelection.postMessage({token, id: id || '', additive});
        }

        document.addEventListener('pointermove', event => {
            if (drag) {
                pan = [drag.pan[0] + event.clientX - drag.x, drag.pan[1] + event.clientY - drag.y];
                size();
                return;
            }
            const next = hitAt(event.clientX, event.clientY);
            if (next !== hover) { hover = next; redraw(); }
        });
        document.addEventListener('pointerleave', () => { hover = null; redraw(); });
        document.addEventListener('pointerdown', event => {
            if (event.altKey || event.button === 1) {
                drag = {x:event.clientX, y:event.clientY, pan:pan};
                event.target.setPointerCapture(event.pointerId);
                event.preventDefault();
            }
        });
        document.addEventListener('pointerup', event => {
            if (drag) { drag = null; return; }
            if (event.button === 0 && token) tell(hitAt(event.clientX, event.clientY), event.metaKey);
        });
        document.addEventListener('pointercancel', () => { drag = null; });
        document.addEventListener('click', event => event.preventDefault());
        document.addEventListener('wheel', event => {
            event.preventDefault();
            pan = [pan[0] - event.deltaX, pan[1] - event.deltaY];
            size();
        }, {passive:false});
        new ResizeObserver(size).observe(document.body);

        function install(source) {
            root = new DOMParser().parseFromString(source, 'image/svg+xml').documentElement;
            if (root.localName !== 'svg' || root.namespaceURI !== ns) throw Error('Invalid SVG');
            const obscured = root.querySelector('animate, animateMotion, animateTransform, animateColor, set, foreignObject, switch, script');
            scrub(root);
            mount.replaceChildren(root);
            return obscured;
        }

        function measure(source) {
            const obscured = install(source);
            stage.style.width = '480px';
            stage.style.height = '360px';
            mount.style.height = '100%';
            const unsupported = message => JSON.stringify({box:null, message});
            if (obscured) return unsupported('Animation, scripting, conditional artwork or embedded HTML can change the painted bounds. Define the viewBox manually.');
            // Geometry tied to a viewport can move when its viewBox changes.
            const relative = /(?:%|[0-9](?:em|rem|ex|ch|vw|vh|vmin|vmax)\b)/i;
            const geometryNames = new Set(['x','y','x1','x2','y1','y2','width','height','rx','ry','r','cx','cy','stroke-width']);
            const cssGeometry = /(?:^|[;{])\s*(?:x|y|x1|x2|y1|y2|width|height|rx|ry|r|cx|cy|stroke-width|transform)\s*:[^;}]*?(?:%|[0-9](?:em|rem|ex|ch|vw|vh|vmin|vmax)\b|var\s*\()/i;
            if (Array.from(root.querySelectorAll('style')).some(style =>
                cssGeometry.test(style.textContent) || /@(?:media|container|import)\b/i.test(style.textContent))) {
                return unsupported('Responsive stylesheet geometry can change with the viewport. Automatic artwork fitting is unavailable.');
            }
            const envelope = [Infinity, Infinity, -Infinity, -Infinity];
            let conservative = false;
            let coarseClipping = false;
            let reason;
            const inverse = root.getScreenCTM()?.inverse();
            if (!inverse || !Number.isFinite(inverse.a)) return unsupported('The SVG root transform cannot be measured.');
            const todo = [root];
            while (todo.length && !reason) {
                const element = todo.pop();
                const kind = element.localName;
                if (['defs','clipPath','mask','marker','pattern','linearGradient','radialGradient','filter',
                     'symbol','style','title','desc','metadata'].includes(kind)) continue;
                const style = getComputedStyle(element);
                if (style.display === 'none' || Number(style.opacity) === 0) continue;
                const applied = key => {
                    const value = style.getPropertyValue(key);
                    return value && value !== 'none';
                };
                if (['filter','marker-start','marker-mid','marker-end'].some(applied)) {
                    reason = 'Filter effects and markers can extend beyond the measured geometry. Automatic artwork fitting is unavailable.';
                    break;
                }
                if (element !== root && (Array.from(element.attributes).some(attribute =>
                    geometryNames.has(attribute.localName) && relative.test(attribute.value)) ||
                    cssGeometry.test(element.getAttribute('style') || ''))) {
                    reason = 'Relative geometry can move when the viewBox changes. Automatic artwork fitting is unavailable.';
                    break;
                }
                if (applied('clip-path') || applied('mask-image') ||
                    (kind === 'svg' && element !== root && style.overflow !== 'visible')) coarseClipping = true;
                if (containers.has(kind)) {
                    for (const child of element.children) todo.push(child);
                    continue;
                }
                if (style.visibility !== 'visible') continue;
                if (!(shapes.has(kind) || kind === 'image')) {
                    reason = kind === 'use' || kind === 'text'
                        ? 'Referenced artwork and text can have renderer-dependent extents. Automatic artwork fitting is unavailable.'
                        : 'Some SVG elements cannot be bounded safely. Use the starting canvas or define a viewBox manually.';
                    break;
                }
                if (kind === 'image' && !element.getAttribute('href') && !element.getAttributeNS('http://www.w3.org/1999/xlink','href')) {
                    reason = 'The embedded image could not be measured. Automatic artwork fitting is unavailable.';
                    break;
                }
                const hasStroke = kind !== 'image' && style.stroke !== 'none' && Number(style.strokeOpacity) > 0;
                const hasFill = kind !== 'line' && style.fill !== 'none' && Number(style.fillOpacity) > 0;
                if (kind !== 'image' && !hasStroke && !hasFill) continue;
                let outset = 0;
                if (hasStroke) {
                    if (style.vectorEffect === 'non-scaling-stroke' || !/^(?:[0-9.]+)(?:px)?$/.test(style.strokeWidth)) {
                        reason = 'A non-scaling or relative stroke could change its bounds when the viewport changes.';
                        break;
                    }
                    let multiplier = style.strokeLinecap === 'square' ? Math.SQRT2 : 1;
                    if (['path','polyline','polygon'].includes(kind) && style.strokeLinejoin.startsWith('miter')) {
                        multiplier = Math.max(multiplier, Number(style.strokeMiterlimit));
                    }
                    outset = parseFloat(style.strokeWidth) * multiplier / 2;
                    if (multiplier > 1) conservative = true;
                }
                try {
                    const box = element.getBBox();
                    const matrix = inverse.multiply(element.getScreenCTM());
                    if (Math.abs(matrix.b) > 1e-10 || Math.abs(matrix.c) > 1e-10) conservative = true;
                    for (const x of [box.x - outset, box.x + box.width + outset]) {
                        for (const y of [box.y - outset, box.y + box.height + outset]) {
                            const point = new DOMPoint(x, y).matrixTransform(matrix);
                            envelope[0] = Math.min(envelope[0], point.x);
                            envelope[1] = Math.min(envelope[1], point.y);
                            envelope[2] = Math.max(envelope[2], point.x);
                            envelope[3] = Math.max(envelope[3], point.y);
                        }
                    }
                } catch {
                    reason = 'Some geometry could not be measured. Automatic artwork fitting is unavailable.';
                }
            }
            if (reason) return unsupported(reason);
            const [x,y,right,bottom] = envelope;
            if (!envelope.every(Number.isFinite) || right <= x || bottom <= y) {
                return unsupported('The SVG has no measurable painted area.');
            }
            // Round outwards only, to avoid clipping at a fractional renderer boundary.
            const step = 1e6;
            const left = Math.floor(x * step) / step, top = Math.floor(y * step) / step;
            const width = Math.ceil(right * step) / step - left, height = Math.ceil(bottom * step) / step - top;
            if (![left,top,width,height].every(Number.isFinite)) return unsupported('Artwork bounds exceed the supported numeric range.');
            const message = coarseClipping
                ? 'Bounds contain the underlying artwork before clipping or masking, so fitting may leave extra space.'
                : conservative ? 'Bounds include a conservative margin for transforms or stroke joins.' : null;
            return JSON.stringify({box:{x:left,y:top,width,height},message});
        }

        globalThis.distilPaths = {
            load(source, revision) {
                install(source);
                token = revision;
                nodes = new Map();
                ids = new WeakMap();
                hexColours.clear();
                hover = null;
                index(root);
                const box = root.viewBox.baseVal;
                const width = root.width.baseVal.value, height = root.height.baseVal.value;
                const hasSize = root.hasAttribute('width') && root.hasAttribute('height') &&
                    ![root.width.baseVal.unitType, root.height.baseVal.unitType].includes(2) && width > 0 && height > 0;
                const ratio = hasSize ? width / height : box.width > 0 && box.height > 0 ? box.width / box.height : 1;
                aspect = Math.min(1000, Math.max(0.001, ratio));
                for (const style of root.querySelectorAll('style')) if (style.sheet) markRules(style.sheet.cssRules);
                for (const element of [root, ...root.querySelectorAll('[style]')]) {
                    if (element.hasAttribute('style')) markers(element.style, 'inline');
                }
                size();
                return JSON.stringify(snapshot());
            },
            measure,
            update(ids, nextZoom, reset) {
                selected = new Set(ids);
                zoom = nextZoom;
                if (reset) pan = [0, 0];
                size();
            },
            hitAt
        };
    })();
    """#
}
