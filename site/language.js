{
  const link = document.querySelector(".lang");
  const hero = document.querySelector(".hero");
  const header = document.querySelector(".top");
  const word = hero.querySelector(".init-word");
  const actions = hero.querySelector(".actions");
  const motion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const duration = 360;
  const ease = t => t * t * (3 - 2 * t);
  const mix = (a, b, t) => a + (b - a) * t;
  const phase = (time, start, end) => ease(Math.max(0, Math.min(1, (time - start) / (end - start))));
  const lookalikes = new Map(Array.from("АВСЕНКМОРТХУаеорсух", (letter, i) => [letter, "ABCEHKMOPTXYaeopcyx"[i]]));
  const shape = letter => lookalikes.get(letter) ?? letter;
  let switching = false;

  const positionKey = "nixithos.language-position";
  const sections = [...document.querySelectorAll(".hero, main section[id], main article[id], footer")];
  const panels = [...document.querySelectorAll("main details")];
  const landmarks = "h1, h2, h3, p, pre, summary, table, dl";
  const textTargets = ".hero-title, h2, h3, p, summary, th, td, dt, dd, li, nav a, .menu, .menu-fallback, .resources a, footer > span, .init-caption";

  function rememberPosition(url) {
    const headerBottom = Math.max(0, header.getBoundingClientRect().bottom);
    const marker = Math.max(headerBottom, link.getBoundingClientRect().bottom) + 60;
    const section = Math.max(0, sections.findLastIndex(element => element.getBoundingClientRect().top <= marker));
    const elements = [...sections[section].querySelectorAll(landmarks)];
    let index = -1;
    let top = sections[section].getBoundingClientRect().top;
    let distance = Infinity;
    elements.forEach((element, candidate) => {
      const rect = element.getBoundingClientRect();
      if (!rect.height || rect.bottom < headerBottom || rect.top >= window.innerHeight) return;
      const offset = Math.abs(rect.top - marker);
      if (offset >= distance) return;
      index = candidate;
      top = rect.top;
      distance = offset;
    });
    const position = {
      url: url.href,
      time: Date.now(),
      scroll: window.scrollY,
      section,
      index,
      top,
      panels: panels.map(panel => panel.open)
    };
    try {
      sessionStorage.setItem(positionKey, JSON.stringify(position));
    } catch {
      // Storage can be disabled. The link still follows its URL and fragment.
    }
    return position;
  }

  function alignPosition(position) {
    const section = sections[position.section];
    const landmark = section?.querySelectorAll(landmarks)[position.index] || section;
    const rect = landmark?.getBoundingClientRect();
    window.scrollTo(0, position.scroll && rect?.height ? window.scrollY + rect.top - position.top : position.scroll);
  }

  function restorePosition() {
    let position;
    try {
      position = JSON.parse(sessionStorage.getItem(positionKey));
      if (position?.url !== location.href) return;
      sessionStorage.removeItem(positionKey);
    } catch {
      return;
    }
    if (Date.now() - position.time > 10000) return;
    const root = document.documentElement;
    root.classList.add("restoring-language-position");
    panels.forEach((panel, i) => { panel.open = Boolean(position.panels[i]); });
    alignPosition(position);
    window.addEventListener("pagereveal", () => alignPosition(position), { once: true });
    requestAnimationFrame(() => root.classList.remove("restoring-language-position"));
  }

  restorePosition();
  window.addEventListener("pageshow", event => {
    if (event.persisted) restorePosition();
  });

  function textElements(section) {
    return [...section.querySelectorAll(textTargets)].filter(element => !element.parentElement.closest(textTargets));
  }

  function readGlyphs(element, top) {
    const closedPanel = element.closest("details:not([open])");
    if (closedPanel && (element !== closedPanel.firstElementChild || closedPanel.parentElement.closest("details:not([open])"))) return [];
    const rect = element.getBoundingClientRect();
    if (!rect.height || rect.bottom <= top || rect.top >= window.innerHeight) return [];
    const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT, {
      acceptNode: node => node.data.trim() && !node.parentElement.closest("svg, select, [hidden]")
        ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT
    });
    const range = document.createRange();
    const glyphs = [];
    while (walker.nextNode()) {
      const node = walker.currentNode;
      const style = getComputedStyle(node.parentElement);
      const font = `${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
      let offset = 0;
      for (const character of node.data) {
        const start = offset;
        offset += character.length;
        if (!character.trim()) continue;
        range.setStart(node, start);
        range.setEnd(node, offset);
        const box = range.getBoundingClientRect();
        if (!box.height || box.bottom <= top || box.top >= window.innerHeight) continue;
        glyphs.push({
          character, font, color: style.color,
          x: box.x, y: box.y, width: box.width, height: box.height
        });
      }
    }
    return glyphs;
  }

  function pairLetters(from, to) {
    // Keep reading order so neighbouring letters never cross on the same line.
    const cols = to.length + 1;
    const scores = new Float32Array((from.length + 1) * cols);
    const moves = new Uint8Array(scores.length);
    const sourceShapes = from.map(glyph => shape(glyph.character));
    const targetShapes = to.map(glyph => shape(glyph.character));
    for (let i = from.length - 1; i >= 0; i--) {
      for (let j = to.length - 1; j >= 0; j--) {
        const index = i * cols + j;
        const skipSource = scores[index + cols];
        const skipTarget = scores[index + 1];
        scores[index] = Math.max(skipSource, skipTarget);
        moves[index] = skipSource >= skipTarget ? 1 : 2;
        if (sourceShapes[i] !== targetShapes[j]) continue;
        const a = from[i];
        const b = to[j];
        const height = Math.min(a.height, b.height);
        const dx = Math.abs(a.x - b.x) / height;
        const dy = Math.abs(a.y - b.y) / height;
        const display = height >= 32;
        if (dy > (display ? 1.5 : .6) || dx > (display ? 6 : 2.4)) continue;
        const score = scores[index + cols + 1] + 1 / (1 + dx * .12 + dy * .4);
        if (score >= scores[index]) {
          scores[index] = score;
          moves[index] = 3;
        }
      }
    }

    const shared = [];
    const skippedSource = [];
    const skippedTarget = [];
    let i = 0;
    let j = 0;
    while (i < from.length && j < to.length) {
      const move = moves[i * cols + j];
      if (move === 3) shared.push([from[i++], to[j++]]);
      else if (move === 1) skippedSource.push(from[i++]);
      else skippedTarget.push(to[j++]);
    }

    // The ordered pass leaves some matching glyphs on opposite sides of the line.
    // Give those pairs their own arcs and only dissolve the truly unmatched glyphs.
    const remaining = new Set(skippedTarget.concat(to.slice(j)));
    const outgoing = [];
    let detours = 0;
    for (const a of skippedSource.concat(from.slice(i))) {
      let closest;
      let distance = Infinity;
      for (const b of remaining) {
        if (shape(a.character) !== shape(b.character)) continue;
        const offset = Math.hypot(a.x - b.x, a.y - b.y);
        if (offset >= distance) continue;
        closest = b;
        distance = offset;
      }
      if (!closest) {
        outgoing.push(a);
        continue;
      }
      const direction = closest.x < a.x ? -1 : 1;
      const arc = direction * a.height * (.44 + (detours++ % 3) * .17);
      shared.push([a, closest, arc]);
      remaining.delete(closest);
    }
    return { shared, outgoing, incoming: [...remaining] };
  }

  const fontMetrics = new Map();
  function paintGlyph(ctx, glyph, opacity, x = glyph.x, y = glyph.y) {
    if (opacity <= 0) return;
    ctx.font = glyph.font;
    ctx.fillStyle = glyph.color;
    ctx.globalAlpha = opacity;
    if (!fontMetrics.has(glyph.font)) {
      const { fontBoundingBoxAscent: ascent, fontBoundingBoxDescent: descent } = ctx.measureText("M");
      fontMetrics.set(glyph.font, (ascent - descent) / 2);
    }
    ctx.fillText(glyph.character, x, y + glyph.height / 2 + fontMetrics.get(glyph.font));
  }

  function sampleGlyph(ctx, glyph) {
    const width = Math.ceil(glyph.width + 6);
    const height = Math.ceil(glyph.height);
    ctx.canvas.width = width;
    ctx.canvas.height = height;
    paintGlyph(ctx, glyph, 1, 3, 0);
    const pixels = ctx.getImageData(0, 0, width, height).data;
    const points = [];
    const step = Math.max(3, Math.round(height / 22));
    for (let y = 0; y < height; y += step) {
      for (let x = 0; x < width; x += step) {
        if (pixels[(y * width + x) * 4 + 3] < 128) continue;
        points.push({ x: x - 3, y, size: Math.max(1, step * .5) });
      }
    }
    return points;
  }

  function paintParticles(ctx, cloud, distance, opacity) {
    if (opacity <= 0) return;
    ctx.globalAlpha = opacity;
    ctx.fillStyle = cloud.glyph.color;
    for (const { x, y, dx, dy, size } of cloud.points) {
      ctx.fillRect(x + dx * distance, y + dy * distance, size, size);
    }
  }

  function animateLayout(element, start) {
    const end = element.getBoundingClientRect();
    element.animate([
      { transform: `translate(${start.x - end.x}px,${start.y - end.y}px)` },
      { transform: "none" }
    ], { duration, easing: "ease-in-out" });
  }

  async function morph(next, position) {
    if (motion.matches) return;
    const canvas = document.createElement("canvas");
    const ctx = canvas.getContext("2d");
    const mask = document.createElement("canvas").getContext("2d", { willReadFrequently: true });
    if (!ctx || !mask) return;
    const ratio = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = Math.round(window.innerWidth * ratio);
    canvas.height = Math.round(window.innerHeight * ratio);
    canvas.className = "language-canvas";
    canvas.setAttribute("aria-hidden", "true");
    ctx.scale(ratio, ratio);
    const headerBottom = () => Math.max(0, header.getBoundingClientRect().bottom);
    const originals = new Map();
    const oldHeaderBottom = headerBottom();
    const nextScopes = [...next.querySelectorAll(".top, .hero, main section[id], main article[id], footer")];
    const groups = [header, ...sections].flatMap((scope, i) => {
      const current = textElements(scope);
      const target = nextScopes[i] && textElements(nextScopes[i]);
      if (!target || target.length !== current.length) return [];
      return current.map((element, index) => ({
        element,
        replacement: target[index],
        inHeader: scope === header,
        from: readGlyphs(element, scope === header ? 0 : oldHeaderBottom)
      }));
    });
    const wordPosition = word.getBoundingClientRect();
    const actionsPosition = actions.getBoundingClientRect();
    for (const { element, replacement } of groups) {
      if (element.textContent.trim() === replacement.textContent.trim()) continue;
      originals.set(element, [...element.childNodes]);
      element.replaceChildren(...replacement.cloneNode(true).childNodes);
    }
    alignPosition(position);
    const scroll = window.scrollY;
    const layers = [
      { clipTop: headerBottom(), shared: [], outgoing: [], incoming: [] },
      { clipTop: 0, shared: [], outgoing: [], incoming: [] }
    ];
    const hidden = [];
    const samples = new Map();
    function particleCloud(glyph) {
      const key = `${glyph.font} ${glyph.character} ${glyph.width}`;
      if (!samples.has(key)) samples.set(key, sampleGlyph(mask, glyph));
      const points = samples.get(key).map(({ x, y, size }) => ({
        x: glyph.x + x,
        y: glyph.y + y,
        dx: (Math.random() - .5) * glyph.height * .78,
        dy: (Math.random() - .5) * glyph.height * .55,
        size
      }));
      return { glyph, points };
    }
    for (const { element, from, inHeader } of groups) {
      const layer = layers[Number(inHeader)];
      const to = readGlyphs(element, layer.clipTop);
      if (!from.length && !to.length) continue;
      if (from.length === to.length && from.every((a, i) => {
        const b = to[i];
        return a.character === b.character && Math.abs(a.x - b.x) < .25 && Math.abs(a.y - b.y) < .25 && a.font === b.font;
      })) continue;
      const { shared, outgoing, incoming } = pairLetters(from, to);
      layer.shared.push(...shared);
      layer.outgoing.push(...outgoing.map(particleCloud));
      layer.incoming.push(...incoming.map(particleCloud));
      hidden.push(element);
    }

    function paint(t) {
      ctx.clearRect(0, 0, canvas.width / ratio, canvas.height / ratio);
      const progress = phase(t, .21, .77);
      const outgoing = 1 - phase(t, 0, .24);
      const incoming = phase(t, .76, 1);
      const scatter = phase(t, .05, .6);
      const gather = phase(t, .47, .94);
      const dustOut = phase(t, 0, .15) * (1 - phase(t, .21, .61));
      const dustIn = phase(t, .42, .69) * (1 - phase(t, .74, .96));
      for (const layer of layers) {
        ctx.save();
        ctx.beginPath();
        ctx.rect(0, layer.clipTop, window.innerWidth, window.innerHeight - layer.clipTop);
        ctx.clip();
        for (const [a, b, arc = 0] of layer.shared) {
          const travel = Math.sin(Math.PI * progress);
          const x = mix(a.x, b.x, progress);
          const y = mix(a.y, b.y, progress) + arc * travel;
          paintGlyph(ctx, progress < .5 ? a : b, mix(1, arc ? .72 : .9, travel), x, y);
        }
        for (const cloud of layer.outgoing) {
          const { glyph } = cloud;
          paintGlyph(ctx, glyph, outgoing, glyph.x, glyph.y - glyph.height * .28 * (1 - outgoing));
          paintParticles(ctx, cloud, scatter, dustOut * .44);
        }
        for (const cloud of layer.incoming) {
          const { glyph } = cloud;
          paintParticles(ctx, cloud, 1 - gather, dustIn * .48);
          paintGlyph(ctx, glyph, incoming, glyph.x, glyph.y + glyph.height * .28 * (1 - incoming));
        }
        ctx.restore();
      }
    }

    window.addEventListener("pageshow", event => {
      if (!event.persisted) return;
      for (const [element, children] of originals) element.replaceChildren(...children);
      alignPosition(position);
      switching = false;
    }, { once: true });
    hidden.forEach(element => element.classList.add("language-glyphs"));
    document.body.append(canvas);
    paint(0);
    if (position.scroll < 64) {
      animateLayout(word, wordPosition);
      animateLayout(actions, actionsPosition);
    }
    await new Promise(resolve => {
      const start = performance.now();
      let frame;
      function scrollChanged() {
        if (window.scrollY !== scroll) stop();
      }
      function stop() {
        cancelAnimationFrame(frame);
        window.removeEventListener("resize", stop);
        window.removeEventListener("scroll", scrollChanged);
        document.removeEventListener("visibilitychange", stop);
        motion.removeEventListener("change", stop);
        resolve();
      }
      function draw(now) {
        const t = Math.min(1, (now - start) / duration);
        paint(t);
        if (t >= 1) stop();
        else frame = requestAnimationFrame(draw);
      }
      window.addEventListener("resize", stop);
      window.addEventListener("scroll", scrollChanged);
      document.addEventListener("visibilitychange", stop);
      motion.addEventListener("change", stop);
      frame = requestAnimationFrame(draw);
    });
    canvas.remove();
    hidden.forEach(element => element.classList.remove("language-glyphs"));
  }

  link.addEventListener("click", async event => {
    if (event.defaultPrevented || event.button || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    if (switching) {
      event.preventDefault();
      return;
    }
    const url = new URL(link.href);
    if (url.origin !== location.origin) return;
    if (motion.matches) {
      rememberPosition(url);
      return;
    }
    event.preventDefault();
    switching = true;
    try {
      const response = await fetch(url, { signal: AbortSignal.timeout(250) });
      if (!response.ok) throw new Error(`Language preview returned ${response.status}`);
      const next = new DOMParser().parseFromString(await response.text(), "text/html");
      const sample = next.querySelector("h1").textContent;
      const font = getComputedStyle(hero.querySelector("h1")).fontFamily;
      const fonts = [400, 600].map(weight => document.fonts.load(`${weight} 20px ${font}`, sample));
      await Promise.race([Promise.all(fonts), new Promise(resolve => setTimeout(resolve, 110))]);
      await morph(next, rememberPosition(url));
    } catch {
      // The language link still works if the preview or animation cannot load.
      rememberPosition(url);
    }
    location.assign(url);
  });
}
