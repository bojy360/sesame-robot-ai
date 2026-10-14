// 小蛛炸网页: the page side (docs/browser-blast-protocol.md). Picks an element
// for the desk pet to shoot at, shows a crosshair on it and, when the pet's
// cannonball lands on it, blows the element away: it shatters into
// pieces of the screenshot taken when it was picked, leaves a gap and a
// scorch mark, and stays gone until the page reloads or the popup restores
// it. Effects are drawn on one canvas in a closed shadow root over the page.
(() => {
  if (window.__sesameBlast) return;
  window.__sesameBlast = true;

  const GRAVITY = 1800; // px/s²
  const RETICLE_MAX_S = 10; // a crosshair never waits longer for its shot
  // Never blown up: what the user may be typing in.
  const SKIP = 'input, textarea, select, [contenteditable=""], [contenteditable="true"]';
  // How much more often each kind of element is picked.
  const WEIGHT = {
    img: 4, picture: 4, video: 4, canvas: 4, iframe: 3, svg: 3, figure: 3, button: 3,
    h1: 3, h2: 3, h3: 2, h4: 2, blockquote: 2, pre: 2, table: 2, li: 1.5, p: 1.5, a: 1.5,
  };

  const aims = new Map(); // id -> {el, rect, zoom, shot: Promise<ImageBitmap|null>, reticle}
  const blasted = []; // {el, animations, opacity, pointerEvents}: for restore
  const marks = []; // scorch marks

  const clamp = (value, min, max) => Math.min(max, Math.max(min, value));
  const random = (min, max) => min + Math.random() * (max - min);

  chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    switch (message.type) {
      case 'aim':
        sendResponse(pickTarget(message.id, message.zoom || 1, message.offset));
        return;
      case 'lock':
        lock(message.id, message.shot);
        break;
      case 'fire':
        fire(message);
        break;
      case 'cancel':
        cancel(message.id);
        break;
      case 'restore':
        restore();
        break;
      default:
        break;
    }
    sendResponse(true);
  });

  // --- Screen and viewport ---------------------------------------------------
  // Where the viewport is on screen (points, origin at the top left of the
  // main screen, as window.screenX). Screen positions are in points and the
  // viewport in CSS pixels, which page zoom scales.
  //
  // A mouse event over the page gives both its screen and its viewport
  // position, so the last one pins the viewport down exactly, whatever
  // toolbars, side bars or vertical tabs surround it; kept relative to the
  // window, it follows the window when that moves. Every tab of a window
  // has the same surroundings, so samples also go to the background, which
  // hands the window's offset to pages the mouse has not been over yet.
  // Without either, the viewport is guessed to fill the window below its
  // toolbars.
  let pointer = null; // {screenX, screenY, clientX, clientY, windowX, windowY}
  let reported = null; // offset last sent to the background, at zoom 1

  function notePointer(event) {
    if (!event.isTrusted) return;
    pointer = {
      screenX: event.screenX, screenY: event.screenY,
      clientX: event.clientX, clientY: event.clientY,
      windowX: window.screenX, windowY: window.screenY,
    };
    // Only when the surroundings changed, not on every move.
    const left = pointer.screenX - pointer.clientX - pointer.windowX;
    const top = pointer.screenY - pointer.clientY - pointer.windowY;
    if (reported && Math.abs(reported.left - left) < 1 && Math.abs(reported.top - top) < 1) return;
    reported = { left, top };
    try {
      chrome.runtime.sendMessage({ type: 'pointer', ...pointer }).catch(() => {});
    } catch {
      // The extension was reloaded; this copy of the script is orphaned.
    }
  }
  for (const type of ['mousemove', 'mousedown', 'wheel']) {
    window.addEventListener(type, notePointer, { capture: true, passive: true });
  }

  // Only offsets that fit inside the window (a stale or odd event aside).
  const fits = (offset) => offset && offset.left >= 0 && offset.top >= 0 &&
    offset.left < window.outerWidth && offset.top < window.outerHeight;

  // `windowOffset`: the background's measurement for this window, if any.
  function viewport(zoom, windowOffset) {
    const own = pointer && {
      left: pointer.screenX - pointer.clientX * zoom - pointer.windowX,
      top: pointer.screenY - pointer.clientY * zoom - pointer.windowY,
    };
    const source = fits(own) ? '本页鼠标' : fits(windowOffset) ? '窗口鼠标' : null;
    const offset = source === '本页鼠标' ? own : windowOffset;
    if (source) return { left: window.screenX + offset.left, top: window.screenY + offset.top, zoom, source };
    const border = window.outerWidth - window.innerWidth * zoom;
    const side = border > 0 && border < 20 ? border / 2 : 0;
    return {
      left: window.screenX + side,
      top: window.screenY + window.outerHeight - window.innerHeight * zoom - side,
      zoom,
      source: '估算',
    };
  }

  function targetRect(aim) {
    return aim.el.isConnected ? aim.el.getBoundingClientRect() : aim.rect;
  }

  // --- Picking a target ------------------------------------------------------
  // Random spots on the page, each climbed to the smallest element worth a
  // cannonball; one of those, pictures and headings more often.
  function pickTarget(id, zoom, windowOffset) {
    const width = window.innerWidth;
    const height = window.innerHeight;
    if (width < 200 || height < 150) return null;
    const found = new Map();
    for (let i = 0; i < 60; i++) {
      const el = blastable(document.elementFromPoint(random(30, width - 30), random(30, height - 30)), width, height);
      if (el && !found.has(el)) found.set(el, WEIGHT[el.localName] || 1);
    }
    if (!found.size) return null;
    let roll = Math.random() * [...found.values()].reduce((sum, weight) => sum + weight, 0);
    let el = null;
    for (const [candidate, weight] of found) {
      el = candidate;
      if ((roll -= weight) <= 0) break;
    }
    const rect = el.getBoundingClientRect();
    aims.set(id, { el, rect, zoom, shot: null, reticle: null });
    const view = viewport(zoom, windowOffset);
    return {
      source: view.source,
      x: view.left + (rect.left + rect.width / 2) * zoom,
      y: view.top + (rect.top + rect.height / 2) * zoom,
    };
  }

  // The smallest element at or above `node` big enough to see go and small
  // enough not to take the page with it, mostly on screen.
  function blastable(node, width, height) {
    for (let el = node; el && el !== document.body && el !== document.documentElement; el = el.parentElement) {
      if (el === host || el.closest('[data-sesame-blasted]') || el.matches(SKIP)) return null;
      const r = el.getBoundingClientRect();
      if (r.width > width * 0.7 || r.height > height * 0.6) return null;
      if (r.width < 40 || r.height < 18 || r.width * r.height < 2500) continue;
      if (r.left < -r.width * 0.2 || r.top < -r.height * 0.2 ||
          r.right > width + r.width * 0.2 || r.bottom > height + r.height * 0.2) return null;
      if (el.contains(document.activeElement) && document.activeElement.matches(SKIP)) return null;
      return el;
    }
    return null;
  }

  function lock(id, shot) {
    const aim = aims.get(id);
    if (!aim) return;
    if (shot) aim.shot = decodeShot(shot).catch(() => null);
    aim.reticle = reticle(aim);
    add(aim.reticle);
  }

  // Decoded by hand: the page's CSP may forbid fetching data: URLs.
  function decodeShot(dataUrl) {
    const comma = dataUrl.indexOf(',');
    const type = dataUrl.slice(5, dataUrl.indexOf(';'));
    const binary = atob(dataUrl.slice(comma + 1));
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return createImageBitmap(new Blob([bytes], { type }));
  }

  // The pet draws the ball's flight over the screen; it lands now + flightMs.
  function fire({ id, flightMs }) {
    if (!aims.has(id)) return;
    setTimeout(() => explode(id), clamp(flightMs || 900, 0, 3000));
  }

  function cancel(id) {
    const aim = aims.get(id);
    if (!aim) return;
    aims.delete(id);
    if (aim.reticle) aim.reticle.done = true;
  }

  // --- Drawing layer -----------------------------------------------------------
  let host = null;
  let canvas = null;
  let ctx = null;
  let effects = []; // {step(dt) -> still alive}
  let particles = [];
  let frame = 0;
  let lastFrame = 0;

  function add(effect) {
    if (!host) {
      host = document.createElement('sesame-blast');
      host.style.cssText = 'all: initial; position: fixed; inset: 0; z-index: 2147483647; pointer-events: none;';
      const root = host.attachShadow({ mode: 'closed' });
      canvas = document.createElement('canvas');
      canvas.style.cssText = 'display: block; width: 100%; height: 100%;';
      root.appendChild(canvas);
      ctx = canvas.getContext('2d');
    }
    if (!host.isConnected) document.documentElement.appendChild(host);
    if (effect) effects.push(effect);
    if (!frame) {
      lastFrame = performance.now();
      frame = requestAnimationFrame(tick);
    }
  }

  function tick(now) {
    const dt = Math.min((now - lastFrame) / 1000, 0.05);
    lastFrame = now;
    const dpr = window.devicePixelRatio || 1;
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    if (canvas.width !== Math.round(width * dpr) || canvas.height !== Math.round(height * dpr)) {
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
    }
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, width, height);
    // Effects may add effects and particles while stepping.
    const stepping = particles;
    particles = [];
    for (const particle of stepping) if (stepParticle(particle, dt, height)) particles.push(particle);
    const current = effects;
    effects = [];
    for (const effect of current) if (effect.step(dt)) effects.push(effect);
    if (effects.length || particles.length) {
      frame = requestAnimationFrame(tick);
    } else {
      frame = 0;
      host.remove();
    }
  }

  // --- Effects -------------------------------------------------------------------
  function reticle(aim) {
    let age = 0;
    return {
      done: false,
      step(dt) {
        age += dt;
        if (this.done || age > RETICLE_MAX_S) return false;
        const r = targetRect(aim);
        const cx = r.left + r.width / 2;
        const cy = r.top + r.height / 2;
        const radius = clamp(Math.max(r.width, r.height) / 2 + 12, 28, 130) * (1 + 0.8 * Math.max(0, 1 - age * 4));
        const pulse = 0.75 + 0.25 * Math.sin(age * 10);
        ctx.fillStyle = `rgba(255, 40, 30, ${0.07 * pulse})`;
        ctx.fillRect(r.left, r.top, r.width, r.height);
        ctx.save();
        ctx.translate(cx, cy);
        ctx.rotate(age * 1.6);
        ctx.strokeStyle = `rgba(255, 60, 45, ${0.95 * pulse})`;
        ctx.lineWidth = 3;
        ctx.setLineDash([radius * 0.5, radius * 0.29]);
        ctx.beginPath();
        ctx.arc(0, 0, radius, 0, Math.PI * 2);
        ctx.stroke();
        ctx.setLineDash([]);
        ctx.lineWidth = 2;
        for (let i = 0; i < 4; i++) {
          ctx.rotate(Math.PI / 2);
          ctx.beginPath();
          ctx.moveTo(radius * 0.55, 0);
          ctx.lineTo(radius * 1.22, 0);
          ctx.stroke();
        }
        ctx.restore();
        ctx.fillStyle = `rgba(255, 60, 45, ${pulse})`;
        ctx.beginPath();
        ctx.arc(cx, cy, 3, 0, Math.PI * 2);
        ctx.fill();
        return true;
      },
    };
  }

  function flash(cx, cy, size) {
    let age = 0;
    const life = 0.2;
    return {
      step(dt) {
        age += dt;
        if (age > life) return false;
        const t = age / life;
        const radius = (size * 0.6 + 60) * (0.6 + t);
        const gradient = ctx.createRadialGradient(cx, cy, 0, cx, cy, radius);
        gradient.addColorStop(0, `rgba(255, 255, 240, ${1 - t})`);
        gradient.addColorStop(0.4, `rgba(255, 220, 120, ${0.8 * (1 - t)})`);
        gradient.addColorStop(1, 'rgba(255, 150, 50, 0)');
        ctx.fillStyle = gradient;
        ctx.fillRect(cx - radius, cy - radius, radius * 2, radius * 2);
        return true;
      },
    };
  }

  function shockwave(cx, cy, size) {
    let age = 0;
    const life = 0.45;
    const reach = size * 1.3 + 120;
    return {
      step(dt) {
        age += dt;
        if (age > life) return false;
        const t = age / life;
        const eased = 1 - (1 - t) * (1 - t);
        ctx.strokeStyle = `rgba(255, 245, 225, ${0.7 * (1 - t)})`;
        ctx.lineWidth = 6 * (1 - t) + 1;
        ctx.beginPath();
        ctx.arc(cx, cy, 10 + reach * eased, 0, Math.PI * 2);
        ctx.stroke();
        return true;
      },
    };
  }

  // Fire, sparks and smoke at the point of impact, scaled by the target.
  function burst(cx, cy, size) {
    const s = clamp(size / 120, 0.6, 2.2);
    for (let i = 0; i < 30; i++) {
      const angle = random(0, Math.PI * 2);
      const speed = random(60, 260) * s;
      particles.push({
        kind: 'fire', x: cx, y: cy, vx: Math.cos(angle) * speed, vy: Math.sin(angle) * speed,
        gravity: -120, drag: 2.5, size: random(10, 24) * s, grow: 30 * s, life: random(0.4, 0.8), age: 0,
      });
    }
    for (let i = 0; i < 28; i++) {
      const angle = random(0, Math.PI * 2);
      const speed = random(400, 950);
      particles.push({
        kind: 'spark', x: cx, y: cy, vx: Math.cos(angle) * speed, vy: Math.sin(angle) * speed - 200,
        gravity: GRAVITY * 0.6, drag: 1.2, size: 2, grow: 0, life: random(0.45, 0.9), age: 0,
      });
    }
    for (let i = 0; i < 18; i++) {
      const angle = random(0, Math.PI * 2);
      const speed = random(20, 90) * s;
      particles.push({
        kind: 'smoke', x: cx + random(-10, 10) * s, y: cy + random(-10, 10) * s,
        vx: Math.cos(angle) * speed, vy: Math.sin(angle) * speed - 30, gravity: -60, drag: 1.5,
        size: random(18, 34) * s, grow: 40 * s, life: random(1.4, 2.4), age: 0, shade: random(55, 110), alpha: 0.55,
      });
    }
  }

  // The element's pixels from the screenshot, cut along a jittered grid into
  // triangles that fly out from the impact and fall off the page.
  function shatter(bitmap, rect, cx, cy) {
    const scale = bitmap.width / window.innerWidth;
    const cols = clamp(Math.round(rect.width / 46), 2, 9);
    const rows = clamp(Math.round(rect.height / 46), 2, 8);
    const cellW = rect.width / cols;
    const cellH = rect.height / rows;
    const points = [];
    for (let row = 0; row <= rows; row++) {
      for (let col = 0; col <= cols; col++) {
        const inner = row > 0 && row < rows && col > 0 && col < cols;
        points.push({
          x: rect.left + col * cellW + (inner ? random(-0.3, 0.3) * cellW : 0),
          y: rect.top + row * cellH + (inner ? random(-0.3, 0.3) * cellH : 0),
        });
      }
    }
    const at = (row, col) => points[row * (cols + 1) + col];
    for (let row = 0; row < rows; row++) {
      for (let col = 0; col < cols; col++) {
        const a = at(row, col);
        const b = at(row, col + 1);
        const c = at(row + 1, col + 1);
        const d = at(row + 1, col);
        const halves = Math.random() < 0.5 ? [[a, b, c], [a, c, d]] : [[a, b, d], [b, c, d]];
        for (const triangle of halves) addShard(bitmap, scale, triangle, cx, cy);
      }
    }
  }

  function addShard(bitmap, scale, triangle, cx, cy) {
    const gx = (triangle[0].x + triangle[1].x + triangle[2].x) / 3;
    const gy = (triangle[0].y + triangle[1].y + triangle[2].y) / 3;
    const xs = triangle.map((p) => p.x);
    const ys = triangle.map((p) => p.y);
    const left = Math.min(...xs);
    const top = Math.min(...ys);
    const width = Math.max(...xs) - left;
    const height = Math.max(...ys) - top;
    const dx = gx - cx;
    const dy = gy - cy;
    const distance = Math.hypot(dx, dy) || 1;
    const speed = random(350, 1000);
    particles.push({
      kind: 'shard', bitmap, x: gx, y: gy,
      vx: (dx / distance) * speed + random(-120, 120),
      vy: (dy / distance) * speed - random(300, 700),
      gravity: GRAVITY, drag: 0.3, size: 0, grow: 0, life: random(2.2, 3.2), age: 0,
      angle: 0, spin: random(-10, 10),
      points: triangle.map((p) => ({ x: p.x - gx, y: p.y - gy })),
      box: { x: left - gx, y: top - gy, width, height },
      source: { x: left * scale, y: top * scale, width: width * scale, height: height * scale },
    });
  }

  function stepParticle(p, dt, height) {
    p.age += dt;
    if (p.age >= p.life || p.y > height + 300) return false;
    const drag = Math.exp(-p.drag * dt);
    p.vx *= drag;
    p.vy = p.vy * drag + p.gravity * dt;
    p.x += p.vx * dt;
    p.y += p.vy * dt;
    p.size += p.grow * dt;
    const t = p.age / p.life;
    switch (p.kind) {
      case 'smoke':
        ctx.fillStyle = `rgba(${p.shade}, ${p.shade}, ${p.shade}, ${p.alpha * (1 - t)})`;
        ctx.beginPath();
        ctx.arc(p.x, p.y, p.size, 0, Math.PI * 2);
        ctx.fill();
        break;
      case 'fire': {
        const [r, g, b] = t < 0.3 ? [255, 225, 130] : t < 0.6 ? [255, 140, 40] : [190, 50, 20];
        const gradient = ctx.createRadialGradient(p.x, p.y, 0, p.x, p.y, p.size);
        gradient.addColorStop(0, `rgba(${r}, ${g}, ${b}, ${1 - t})`);
        gradient.addColorStop(1, `rgba(${r}, ${g}, ${b}, 0)`);
        ctx.globalCompositeOperation = 'lighter';
        ctx.fillStyle = gradient;
        ctx.fillRect(p.x - p.size, p.y - p.size, p.size * 2, p.size * 2);
        ctx.globalCompositeOperation = 'source-over';
        break;
      }
      case 'spark':
        ctx.strokeStyle = `rgba(255, 220, 130, ${1 - t})`;
        ctx.lineWidth = p.size;
        ctx.beginPath();
        ctx.moveTo(p.x, p.y);
        ctx.lineTo(p.x - p.vx * 0.03, p.y - p.vy * 0.03);
        ctx.stroke();
        break;
      case 'shard': {
        p.angle += p.spin * dt;
        ctx.save();
        ctx.globalAlpha = t > 0.7 ? (1 - t) / 0.3 : 1;
        ctx.translate(p.x, p.y);
        ctx.rotate(p.angle);
        ctx.beginPath();
        ctx.moveTo(p.points[0].x, p.points[0].y);
        ctx.lineTo(p.points[1].x, p.points[1].y);
        ctx.lineTo(p.points[2].x, p.points[2].y);
        ctx.closePath();
        ctx.clip();
        const { source, box } = p;
        ctx.drawImage(p.bitmap, source.x, source.y, source.width, source.height, box.x, box.y, box.width, box.height);
        ctx.restore();
        break;
      }
      default:
        break;
    }
    return true;
  }

  // --- Impact ----------------------------------------------------------------------
  async function explode(id) {
    const aim = aims.get(id);
    if (!aim) return;
    aims.delete(id);
    if (aim.reticle) aim.reticle.done = true;
    const { el } = aim;
    const rect = targetRect(aim);
    const cx = rect.left + rect.width / 2;
    const cy = rect.top + rect.height / 2;
    const size = Math.max(rect.width, rect.height);
    boom();
    add(flash(cx, cy, size));
    add(shockwave(cx, cy, size));
    burst(cx, cy, size);
    if (!el.isConnected) return;
    scorch(cx, cy, size);
    jolt(el, cx, cy, size);
    const bitmap = aim.shot ? await aim.shot : null;
    // The screenshot only matches while the element has not moved.
    const still = ['left', 'top', 'width', 'height'].every((key) => Math.abs(rect[key] - aim.rect[key]) < 2);
    if (bitmap && still) {
      shatter(bitmap, aim.rect, cx, cy);
      add();
      hide(el, []);
    } else {
      fling(el);
    }
  }

  function hide(el, animations) {
    blasted.push({
      el,
      animations,
      opacity: [el.style.getPropertyValue('opacity'), el.style.getPropertyPriority('opacity')],
      pointerEvents: [el.style.getPropertyValue('pointer-events'), el.style.getPropertyPriority('pointer-events')],
    });
    el.setAttribute('data-sesame-blasted', '');
    // Still taking its space: a gap where it was.
    el.style.setProperty('opacity', '0', 'important');
    el.style.setProperty('pointer-events', 'none', 'important');
  }

  // Without a usable screenshot the element itself spins away (clipped by
  // any overflow-hidden parent, and still for inline elements).
  function fling(el) {
    const side = Math.random() < 0.5 ? -1 : 1;
    const options = { duration: 1000, easing: 'cubic-bezier(.2, .65, .4, 1)', fill: 'forwards' };
    const animations = [
      el.animate([
        { transform: 'translate(0px, 0px) rotate(0deg) scale(1)' },
        { transform: `translate(${side * window.innerWidth * 0.45}px, ${-window.innerHeight * 0.35}px) rotate(${side * 720}deg) scale(0.15)` },
      ], { ...options, composite: 'add' }),
      el.animate([{ opacity: 1 }, { opacity: 1, offset: 0.6 }, { opacity: 0 }], options),
    ];
    animations[1].finished.then(() => hide(el, animations), () => {});
  }

  // A burn on the page under where it was, scrolling with the page.
  function scorch(cx, cy, size) {
    const d = clamp(size * 0.9, 70, 300);
    const mark = document.createElement('sesame-scorch');
    mark.style.cssText = `all: initial; position: absolute; z-index: 2147483646; pointer-events: none;
      left: ${cx + window.scrollX - d / 2}px; top: ${cy + window.scrollY - d / 2}px;
      width: ${d}px; height: ${d}px; border-radius: 50%;
      transform: rotate(${random(0, 360)}deg); opacity: 0; transition: opacity 0.6s;
      background:
        radial-gradient(circle at 30% 35%, rgba(25, 14, 6, 0.5), transparent 30%),
        radial-gradient(circle at 70% 66%, rgba(25, 14, 6, 0.45), transparent 28%),
        radial-gradient(ellipse 50% 42% at 48% 52%, rgba(18, 10, 4, 0.82), rgba(38, 20, 8, 0.55) 45%, rgba(60, 32, 12, 0.18) 75%, transparent);`;
    document.documentElement.appendChild(mark);
    marks.push(mark);
    requestAnimationFrame(() => requestAnimationFrame(() => { mark.style.opacity = '1'; }));
  }

  // Neighbours knocked by the blast, then settling back.
  function jolt(target, cx, cy, size) {
    const radius = size * 0.6 + 60;
    const seen = new Set();
    for (let i = 0; i < 10; i++) {
      const angle = (i / 10) * Math.PI * 2;
      const el = blastable(
        document.elementFromPoint(cx + Math.cos(angle) * radius, cy + Math.sin(angle) * radius),
        window.innerWidth, window.innerHeight);
      if (!el || seen.has(el) || el.contains(target) || target.contains(el)) continue;
      seen.add(el);
      const r = el.getBoundingClientRect();
      const dx = r.left + r.width / 2 - cx;
      const dy = r.top + r.height / 2 - cy;
      const distance = Math.hypot(dx, dy) || 1;
      const push = random(8, 18);
      el.animate([
        { transform: 'translate(0px, 0px) rotate(0deg)' },
        { transform: `translate(${(dx / distance) * push}px, ${(dy / distance) * push}px) rotate(${random(-3, 3)}deg)`, offset: 0.25 },
        { transform: 'translate(0px, 0px) rotate(0deg)' },
      ], { duration: 450, easing: 'ease-out', composite: 'add' });
    }
  }

  // A synthesised boom, once the page has had a click (autoplay rules).
  let audio = null;
  function boom() {
    if (!navigator.userActivation || !navigator.userActivation.hasBeenActive) return;
    try {
      audio = audio || new AudioContext();
      if (audio.state === 'suspended') audio.resume().catch(() => {});
      const now = audio.currentTime;
      const seconds = 1.4;
      const buffer = audio.createBuffer(1, Math.round(audio.sampleRate * seconds), audio.sampleRate);
      const data = buffer.getChannelData(0);
      for (let i = 0; i < data.length; i++) data[i] = (Math.random() * 2 - 1) * Math.pow(1 - i / data.length, 3);
      const noise = audio.createBufferSource();
      noise.buffer = buffer;
      const filter = audio.createBiquadFilter();
      filter.type = 'lowpass';
      filter.frequency.setValueAtTime(1800, now);
      filter.frequency.exponentialRampToValueAtTime(90, now + 0.9);
      const noiseGain = audio.createGain();
      noiseGain.gain.setValueAtTime(0.35, now);
      noiseGain.gain.exponentialRampToValueAtTime(0.001, now + seconds);
      noise.connect(filter).connect(noiseGain).connect(audio.destination);
      noise.start(now);
      const thump = audio.createOscillator();
      thump.frequency.setValueAtTime(120, now);
      thump.frequency.exponentialRampToValueAtTime(35, now + 0.4);
      const thumpGain = audio.createGain();
      thumpGain.gain.setValueAtTime(0.45, now);
      thumpGain.gain.exponentialRampToValueAtTime(0.001, now + 0.5);
      thump.connect(thumpGain).connect(audio.destination);
      thump.start(now);
      thump.stop(now + 0.5);
    } catch {
      // No sound then.
    }
  }

  function restore() {
    for (const { el, animations, opacity, pointerEvents } of blasted.splice(0)) {
      for (const animation of animations) animation.cancel();
      el.removeAttribute('data-sesame-blasted');
      el.style.setProperty('opacity', ...opacity);
      el.style.setProperty('pointer-events', ...pointerEvents);
    }
    for (const mark of marks.splice(0)) mark.remove();
  }
})();
