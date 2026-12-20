// Procedural colour faces ported from firmware/espidf/main/color_face.cpp.
// Renders the 240x240 TFT face coordinates directly to a Canvas ImageData.

export const SCREEN_SIZE = 240;
const CENTRE = SCREEN_SIZE / 2;
const EYE_SPACING = 50;
const GLOW = 14;
const MARGIN = GLOW + 3;
const TAU = Math.PI * 2;

const M_BLINK = 1 << 0;
const M_SACCADE = 1 << 1;
const M_BREATHE = 1 << 2;
const M_BOB = 1 << 3;
const M_BOUNCE = 1 << 4;
const M_SHAKE = 1 << 5;
const M_JITTER = 1 << 6;
const M_SWAY = 1 << 7;
const M_PULSE = 1 << 8;
const M_RAINBOW = 1 << 9;
const M_SQUASH = 1 << 10;
const M_SLOW_BLINK = 1 << 11;

const X_BLUSH = 1 << 0;
const X_TEAR = 1 << 1;
const X_ZZZ = 1 << 2;
const X_SWEAT = 1 << 3;
const X_SPARKLE = 1 << 4;
const X_MOUTH = 1 << 5;
const X_OMOUTH = 1 << 6;
const X_DOTS = 1 << 7;
const X_ORBIT = 1 << 8;
const X_BUBBLES = 1 << 9;

const S_ROUND = 0;
const S_HEART = 1;
const S_CROSS = 2;
const S_ARC_UP = 3;
const S_ARC_DOWN = 4;
const S_STAR = 5;

const E = (w, h, radius, lidTop = 0, lidSlope = 0, lidBottom = 0, dx = 0, dy = 0) => ({
  w, h, radius, lidTop, lidSlope, lidBottom, dx, dy,
});

const L = (name, shape, left, right, top, bottom, motion, extras = 0, gazeX = 0, gazeY = 0, speed = 1, highlight = false) => ({
  name, shape, left, right, top, bottom, motion, extras, gazeX, gazeY, speed, highlight,
});

const Talk = (look, name) => ({
  ...look,
  name,
  extras: (look.extras | X_MOUTH) & ~X_OMOUTH,
});

const DEFAULT_EYE = E(62, 78, 0.34);
const CYAN_TOP = 0x5AF0FF;
const CYAN_BOTTOM = 0x1C8CFF;

const IDLE = L('idle', S_ROUND, DEFAULT_EYE, DEFAULT_EYE, CYAN_TOP, CYAN_BOTTOM, M_BLINK | M_SACCADE | M_BREATHE);
const HAPPY = L('happy', S_ROUND, E(64, 74, 0.38, 0, 0, 0.55), E(64, 74, 0.38, 0, 0, 0.55), 0xFFF07A, 0xFFAA1E, M_BOB | M_BLINK, X_BLUSH, 0, -2, 0.45);
const SAD = L('sad', S_ROUND, E(60, 66, 0.34, 0.3, -0.45, 0, 0, 8), E(60, 66, 0.34, 0.3, -0.45, 0, 0, 8), 0x8CB8FF, 0x3A5BFF, M_BLINK, X_TEAR, 0, 6, 1);
const ANGRY = L('angry', S_ROUND, E(62, 64, 0.3, 0.34, 0.55), E(62, 64, 0.3, 0.34, 0.55), 0xFF6A50, 0xD81E1E, M_JITTER | M_BLINK);
const SURPRISED = L('surprised', S_ROUND, E(72, 86, 0.5), E(72, 86, 0.5), 0xF2FDFF, 0x7FD6FF, M_BLINK, X_OMOUTH, 0, -4, 1, true);
const SLEEPY = L('sleepy', S_ROUND, E(62, 70, 0.34, 0.55, -0.1), E(62, 70, 0.34, 0.55, -0.1), 0x8FA6FF, 0x4A5CC8, M_SLOW_BLINK | M_BREATHE, X_ZZZ, 0, 6, 0.6);
const LOVE = L('love', S_HEART, E(68, 62, 0), E(68, 62, 0), 0xFF8CC0, 0xFF2E72, M_PULSE, X_BLUSH | X_SPARKLE);
const EXCITED = L('excited', S_STAR, E(74, 74, 0), E(74, 74, 0), 0xFFE066, 0xFF7A00, M_BOUNCE, X_SPARKLE, 0, 0, 1.3);
const CONFUSED = L('confused', S_ROUND, E(60, 80, 0.34), E(54, 56, 0.34, 0.2, -0.3, 0, 0, -6), 0xC4AEFF, 0x7656FF, M_BLINK | M_SACCADE, X_SWEAT);
const THINKING = L('thinking', S_ROUND, E(60, 72, 0.34, 0.22, -0.15), E(60, 72, 0.34, 0.22, -0.15), 0x7CF5D8, 0x18A99A, M_BLINK, X_DOTS, 14, -12);

const LOOKS = [
  IDLE,
  HAPPY, Talk(HAPPY, 'talk_happy'),
  SAD, Talk(SAD, 'talk_sad'),
  ANGRY, Talk(ANGRY, 'talk_angry'),
  SURPRISED, Talk(SURPRISED, 'talk_surprised'),
  SLEEPY, Talk(SLEEPY, 'talk_sleepy'),
  LOVE, Talk(LOVE, 'talk_love'),
  EXCITED, Talk(EXCITED, 'talk_excited'),
  CONFUSED, Talk(CONFUSED, 'talk_confused'),
  THINKING, Talk(THINKING, 'talk_thinking'),
  L('brainstorm', S_ROUND, E(60, 72, 0.34, 0.22, -0.15), E(60, 72, 0.34, 0.22, -0.15), 0x7CF5D8, 0x18A99A, M_BLINK, X_ORBIT, 10, -10),
  L('cute', S_ROUND, E(72, 86, 0.42), E(72, 86, 0.42), 0x9CF6FF, 0x40A8FF, M_BLINK | M_SACCADE | M_BREATHE, X_BLUSH | X_SPARKLE, 0, 0, 1, true),
  L('rest', S_ARC_DOWN, E(58, 40, 0), E(58, 40, 0), 0x7C93FF, 0x3E52BE, M_BREATHE, X_ZZZ, 0, 6, 0.6),
  L('walk', S_ROUND, E(62, 74, 0.34, 0.12), E(62, 74, 0.34, 0.12), CYAN_TOP, CYAN_BOTTOM, M_BOB | M_BLINK),
  L('swim', S_ROUND, E(60, 70, 0.4), E(60, 70, 0.4), 0x6AF7EA, 0x1E7DFF, M_SWAY | M_BOB | M_BLINK, X_BUBBLES, 0, 0, 0.7),
  L('dance', S_ARC_UP, E(64, 50, 0), E(64, 50, 0), 0xFF6AD5, 0x7A5CFF, M_BOUNCE | M_RAINBOW, X_SPARKLE),
  L('wave', S_ROUND, E(62, 76, 0.36), E(64, 74, 0.38, 0, 0, 0.6), 0xFFF07A, 0xFFAA1E, M_BOB, X_BLUSH, 0, 0, 0.6),
  L('point', S_ROUND, E(58, 74, 0.34, 0.1), E(58, 74, 0.34, 0.1), CYAN_TOP, CYAN_BOTTOM, M_BLINK, 0, 24, -2),
  L('pushup', S_ROUND, E(66, 52, 0.3, 0.25, 0.35), E(66, 52, 0.3, 0.25, 0.35), 0xFFC14D, 0xFF6A13, M_SQUASH | M_BLINK),
  L('freaky', S_ROUND, E(78, 92, 0.5), E(40, 48, 0.5, 0, 0, 0, 0, -6), 0xD6FF4A, 0x5FC800, M_JITTER | M_SACCADE, 0, 0, 0, 1.4),
  L('bow', S_ARC_UP, E(58, 40, 0), E(58, 40, 0), 0xFFF07A, 0xFFAA1E, M_BOB, X_BLUSH, 0, 14, 0.4),
  L('worm', S_ROUND, E(54, 66, 0.5), E(54, 66, 0.5), 0xF09CFF, 0x9B4BE0, M_SWAY | M_BLINK, 0, 0, 0, 1.3),
  L('shake', S_ROUND, E(50, 50, 0.5), E(50, 50, 0.5), 0xF2FDFF, 0x88D8FF, M_SHAKE, X_SWEAT),
  L('shrug', S_ROUND, E(60, 70, 0.34, 0.28, -0.2), DEFAULT_EYE, 0xC4AEFF, 0x7656FF, M_BLINK, X_SWEAT, 0, -6),
  L('dead', S_CROSS, E(58, 58, 0), E(58, 58, 0), 0xD2D9E2, 0x7C8796, 0),
  L('crab', S_ROUND, E(70, 44, 0.45), E(70, 44, 0.45), 0xFF9566, 0xFF3A2A, M_SWAY | M_BLINK, 0, 0, 0, 2.2),
];

const LOOK_BY_NAME = Object.fromEntries(LOOKS.map((l) => [l.name, l]));

export function findColorLook(name) {
  if (!name) return null;
  const key = String(name).toLowerCase();
  const alias = { default: 'rest', defualt: 'rest', stand: 'idle', idle_blink: 'idle' }[key] || key;
  return LOOK_BY_NAME[alias] || null;
}

const clamp01 = (v) => (v < 0 ? 0 : v > 1 ? 1 : v);
const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);
const smooth = (v) => {
  const c = clamp01(v);
  return c * c * (3 - 2 * c);
};
const approach = (cur, target, k) => cur + (target - cur) * k;
const fromHex = (hex) => [(hex >> 16) & 0xff, (hex >> 8) & 0xff, hex & 0xff];
const mix = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];

function hsv(h, s, v) {
  h = (h - Math.floor(h)) * 6;
  const i = Math.floor(h);
  const f = h - i;
  const p = v * (1 - s);
  const q = v * (1 - s * f);
  const t = v * (1 - s * (1 - f));
  let r, g, b;
  switch (i % 6) {
    case 0: r = v; g = t; b = p; break;
    case 1: r = q; g = v; b = p; break;
    case 2: r = p; g = v; b = t; break;
    case 3: r = p; g = q; b = v; break;
    case 4: r = t; g = p; b = v; break;
    default: r = v; g = p; b = q; break;
  }
  return [r * 255, g * 255, b * 255];
}

function sdSegment(px, py, ax, ay, bx, by) {
  const pax = px - ax;
  const pay = py - ay;
  const bax = bx - ax;
  const bay = by - ay;
  const h = clamp01((pax * bax + pay * bay) / (bax * bax + bay * bay));
  return Math.hypot(pax - bax * h, pay - bay * h);
}

function sdHeart(x, y) {
  x = Math.abs(x);
  if (y + x > 1) return Math.hypot(x - 0.25, y - 0.75) - 0.35355339;
  const m = 0.5 * Math.max(x + y, 0);
  const d = Math.min(x * x + (y - 1) * (y - 1), (x - m) * (x - m) + (y - m) * (y - m));
  return Math.sqrt(d) * (x - y > 0 ? 1 : -1);
}

function sdStar5(x, y, r, rf) {
  const k1x = 0.809016994;
  const k1y = -0.587785252;
  const k2x = -k1x;
  const k2y = k1y;
  x = Math.abs(x);
  let d1 = Math.max(k1x * x + k1y * y, 0);
  x -= 2 * d1 * k1x;
  y -= 2 * d1 * k1y;
  let d2 = Math.max(k2x * x + k2y * y, 0);
  x -= 2 * d2 * k2x;
  y -= 2 * d2 * k2y;
  x = Math.abs(x);
  y -= r;
  const bax = rf * -k1y;
  const bay = rf * k1x - 1;
  const h = clamp((x * bax + y * bay) / (bax * bax + bay * bay), 0, r);
  const side = y * bax - x * bay;
  return Math.hypot(x - bax * h, y - bay * h) * (side > 0 ? 1 : -1);
}

function sdDrop(x, y, r1, r2, h) {
  x = Math.abs(x);
  const b = (r1 - r2) / h;
  const a = Math.sqrt(1 - b * b);
  const k = -b * x + a * y;
  if (k < 0) return Math.hypot(x, y) - r1;
  if (k > a * h) return Math.hypot(x, y - h) - r2;
  return a * x + b * y - r1;
}

function sdRhombus(x, y, bx, by) {
  x = Math.abs(x);
  y = Math.abs(y);
  const h = clamp(((bx - 2 * x) * bx - (by - 2 * y) * by) / (bx * bx + by * by), -1, 1);
  const d = Math.hypot(x - 0.5 * bx * (1 - h), y - 0.5 * by * (1 + h));
  return d * (x * by + y * bx - bx * by > 0 ? 1 : -1);
}

function sdRoundBox(x, y, hw, hh, r) {
  const qx = Math.abs(x) - hw + r;
  const qy = Math.abs(y) - hh + r;
  return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
}

function heartbeat(t) {
  const p = t - Math.floor(t);
  const bump = (at) => {
    const d = (p - at) / 0.06;
    return Math.exp(-d * d);
  };
  return bump(0.08) + 0.6 * bump(0.3);
}

const BG_TOP = [9, 13, 26];
const BG_BOTTOM = [2, 4, 10];
const WHITE = [255, 255, 255];

export class ColorFaceAnimator {
  constructor() {
    this.look = null;
    this.time = 0;
    this.eyes = [
      { w: 62, h: 78, radius: 0.34, lidTop: 0, lidSlope: 0, lidBottom: 0, dx: 0, dy: 0 },
      { w: 62, h: 78, radius: 0.34, lidTop: 0, lidSlope: 0, lidBottom: 0, dx: 0, dy: 0 },
    ];
    this.top = fromHex(CYAN_TOP);
    this.bottom = fromHex(CYAN_BOTTOM);
    this.extras = new Float32Array(10);
    this.shape = S_ROUND;
    this.swap = 1;
    this.swapping = false;
    this.blink = 1;
    this.blinkClock = 0;
    this.nextBlink = 2;
    this.blinking = false;
    this.doubleBlink = false;
    this.blinkSpeed = 1;
    this.gazeX = 0;
    this.gazeY = 0;
    this.gazeTargetX = 0;
    this.gazeTargetY = 0;
    this.nextSaccade = 1;
    this.mouth = 0;
    this.mouthTarget = 0;
    this.nextSyllable = 0;
    this.scene = [{}, {}];
    this.items = [];
    this.highlight = false;
    this.setLook('idle');
  }

  setLook(name) {
    const look = typeof name === 'string' ? findColorLook(name) : name;
    if (!look || look === this.look) return false;
    const first = !this.look;
    if (look.shape !== this.shape) {
      this.swapping = !first;
      if (first) this.shape = look.shape;
    } else {
      this.swapping = false;
    }
    this.look = look;
    if ((look.motion & M_SACCADE) === 0) {
      this.gazeTargetX = 0;
      this.gazeTargetY = 0;
    }
    if (first) {
      const specs = [look.left, look.right];
      for (let i = 0; i < 2; i++) {
        const s = specs[i];
        this.eyes[i] = {
          w: s.w, h: s.h, radius: s.radius,
          lidTop: s.lidTop, lidSlope: s.lidSlope, lidBottom: s.lidBottom,
          dx: s.dx + look.gazeX, dy: s.dy + look.gazeY,
        };
      }
      this.top = fromHex(look.top);
      this.bottom = fromHex(look.bottom);
      for (let i = 0; i < 10; i++) this.extras[i] = ((look.extras >> i) & 1) ? 1 : 0;
      this.step(0);
    }
    return true;
  }

  step(dt) {
    const look = this.look;
    if (!look) return;
    dt = clamp(dt, 0, 0.1);
    this.time += dt;

    const k = 1 - Math.exp(-dt / 0.09);
    const specs = [look.left, look.right];
    for (let i = 0; i < 2; i++) {
      const s = specs[i];
      const e = this.eyes[i];
      e.w = approach(e.w, s.w, k);
      e.h = approach(e.h, s.h, k);
      e.radius = approach(e.radius, s.radius, k);
      e.lidTop = approach(e.lidTop, s.lidTop, k);
      e.lidSlope = approach(e.lidSlope, s.lidSlope, k);
      e.lidBottom = approach(e.lidBottom, s.lidBottom, k);
      e.dx = approach(e.dx, s.dx + look.gazeX, k);
      e.dy = approach(e.dy, s.dy + look.gazeY, k);
    }

    let top = fromHex(look.top);
    let bottom = fromHex(look.bottom);
    if (look.motion & M_RAINBOW) {
      top = hsv(this.time * 0.15, 0.55, 1);
      bottom = hsv(this.time * 0.15 + 0.12, 0.85, 1);
    }
    const kc = 1 - Math.exp(-dt / 0.15);
    this.top = mix(this.top, top, kc);
    this.bottom = mix(this.bottom, bottom, kc);

    const ke = 1 - Math.exp(-dt / 0.2);
    for (let i = 0; i < 10; i++) {
      this.extras[i] = approach(this.extras[i], ((look.extras >> i) & 1) ? 1 : 0, ke);
    }

    if (this.swapping) {
      this.swap -= dt / 0.09;
      if (this.swap <= 0) {
        this.swap = 0;
        this.shape = look.shape;
        this.swapping = false;
      }
    } else {
      this.swap = Math.min(1, this.swap + dt / 0.13);
    }

    // Blink
    const slow = (look.motion & M_SLOW_BLINK) !== 0;
    const canBlink = (look.motion & (M_BLINK | M_SLOW_BLINK)) !== 0 &&
      this.shape !== S_ARC_UP && this.shape !== S_ARC_DOWN && this.shape !== S_CROSS;
    if (!this.blinking) {
      this.blink = Math.min(1, this.blink + dt * 8);
      this.nextBlink -= dt;
      if (canBlink && this.nextBlink <= 0) {
        this.blinking = true;
        this.blinkClock = 0;
        this.blinkSpeed = slow ? 0.25 : 1;
      }
    } else {
      this.blinkClock += dt * this.blinkSpeed;
      const t = this.blinkClock;
      if (t < 0.07) this.blink = 1 - smooth(t / 0.07);
      else if (t < 0.11) this.blink = 0;
      else if (t < 0.22) this.blink = smooth((t - 0.11) / 0.11);
      else {
        this.blink = 1;
        this.blinking = false;
        if (this.doubleBlink) {
          this.doubleBlink = false;
          this.nextBlink = 0.12;
        } else {
          this.nextBlink = slow ? 3 + 3 * Math.random() : 2.2 + 3.3 * Math.random();
          this.doubleBlink = !slow && Math.random() < 0.18;
        }
      }
    }

    // Gaze
    if (look.motion & M_SACCADE) {
      this.nextSaccade -= dt;
      if (this.nextSaccade <= 0) {
        if (Math.random() < 0.3) {
          this.gazeTargetX = 0;
          this.gazeTargetY = 0;
        } else {
          this.gazeTargetX = (Math.random() * 2 - 1) * 16;
          this.gazeTargetY = (Math.random() * 2 - 1) * 9;
        }
        this.nextSaccade = 0.7 + 2.6 * Math.random();
      }
    }
    const kg = 1 - Math.exp(-dt / 0.05);
    this.gazeX = approach(this.gazeX, this.gazeTargetX, kg);
    this.gazeY = approach(this.gazeY, this.gazeTargetY, kg);

    // Talking mouth
    if (look.extras & X_MOUTH) {
      this.nextSyllable -= dt;
      if (this.nextSyllable <= 0) {
        this.mouthTarget = Math.random() < 0.2 ? 0 : 0.35 + 0.65 * Math.random();
        this.nextSyllable = 0.08 + 0.1 * Math.random();
      }
    } else {
      this.mouthTarget = 0;
    }
    this.mouth = approach(this.mouth, this.mouthTarget, 1 - Math.exp(-dt / 0.035));

    this._buildEyes();
    this._buildExtras();
  }

  _buildEyes() {
    const motion = this.look.motion;
    const t = this.time * this.look.speed;
    let dx = 0, dy = 0, scale = 1, squash = 1;
    if (motion & M_BREATHE) scale *= 1 + 0.018 * Math.sin(TAU * t / 3.2);
    if (motion & M_BOB) dy += 5 * Math.sin(TAU * 1.8 * t);
    if (motion & M_BOUNCE) dy += 5 - 12 * Math.abs(Math.sin(Math.PI * 2.2 * t));
    if (motion & M_SHAKE) dx += 9 * Math.sin(TAU * 4.5 * t);
    if (motion & M_JITTER) {
      dx += 1.6 * Math.sin(TAU * 13 * t) + 0.8 * Math.sin(TAU * 29 * t);
      dy += 1.2 * Math.sin(TAU * 17 * t);
    }
    if (motion & M_SWAY) dx += 14 * Math.sin(TAU * 0.7 * t);
    if (motion & M_PULSE) scale *= 1 + 0.12 * heartbeat(t * 1.15);
    if (motion & M_SQUASH) {
      const s = 0.5 + 0.5 * Math.sin(TAU * 0.9 * t);
      squash *= 1 - 0.25 * s;
      dy += 9 * s;
    }
    const open = Math.max(0.08, this.blink * this.swap);

    for (let i = 0; i < 2; i++) {
      const e = this.eyes[i];
      const side = i === 0 ? -1 : 1;
      const h = e.h * scale * squash;
      const w = e.w * scale;
      const sy = this.shape === S_ROUND ? 1 : open;
      const finalH = this.shape === S_ROUND ? h * open : h;
      const cx = CENTRE + side * EYE_SPACING + e.dx + this.gazeX + dx;
      const cy = CENTRE + e.dy + this.gazeY + dy;
      const reach = Math.max(w, finalH) * 0.62 + MARGIN;
      this.scene[i] = {
        cx, cy, w, h: finalH, radius: e.radius,
        lidTop: e.lidTop, lidSlope: e.lidSlope, lidBottom: e.lidBottom,
        side, sy,
        x0: cx - reach, y0: cy - reach, x1: cx + reach, y1: cy + reach,
      };
    }
    this.highlight = this.look.highlight && this.shape === S_ROUND;
  }

  _buildExtras() {
    const items = [];
    this.items = items;
    const t = this.time;
    const left = this.scene[0];
    const right = this.scene[1];
    const halfH = Math.max(this.eyes[0].h, this.eyes[1].h) / 2;
    const eyesY = (left.cy + right.cy) / 2;

    if (this.extras[0] > 0.01) {
      const a = 0.78 * this.extras[0];
      for (const e of [left, right]) {
        items.push({ type: 'ellipse', ax: e.cx + e.side * 6, ay: e.cy + halfH + 12, rx: 20, ry: 9, color: [255, 110, 165], alpha: a });
      }
    }
    if (this.extras[1] > 0.01) {
      const p = (t * 0.55) % 1;
      const fade = p < 0.1 ? p / 0.1 : 1 - (p - 0.1) / 0.9;
      items.push({ type: 'drop', ax: right.cx + right.w * 0.36, ay: right.cy + halfH - 2 + 46 * p * p, r: 5.5, h: 11, color: [120, 200, 255], alpha: this.extras[1] * fade });
    }
    if (this.extras[2] > 0.01) {
      for (let k = 0; k < 3; k++) {
        const p = (t * 0.33 + k / 3) % 1;
        const s = 6 + 8 * p;
        const x = 176 + 34 * p;
        const y = 80 - 58 * p;
        const w = 1.6 + 0.8 * p;
        const a = this.extras[2] * Math.sin(Math.PI * p);
        const c = [175, 188, 255];
        items.push({ type: 'cap', ax: x - s, ay: y - s, bx: x + s, by: y - s, r: w, color: c, alpha: a });
        items.push({ type: 'cap', ax: x + s, ay: y - s, bx: x - s, by: y + s, r: w, color: c, alpha: a });
        items.push({ type: 'cap', ax: x - s, ay: y + s, bx: x + s, by: y + s, r: w, color: c, alpha: a });
      }
    }
    if (this.extras[3] > 0.01) {
      items.push({ type: 'drop', ax: right.cx + right.w / 2 + 9, ay: right.cy - halfH + 2 + 3 * Math.sin(TAU * 0.8 * t), r: 6, h: 12, color: [150, 225, 255], alpha: 0.9 * this.extras[3] });
    }
    if (this.extras[4] > 0.01) {
      const spots = [[34, 60], [208, 66], [202, 188]];
      for (let k = 0; k < 3; k++) {
        const tw = 0.5 + 0.5 * Math.sin(TAU * (t * 0.9 + k * 0.37));
        items.push({ type: 'sparkle', ax: spots[k][0], ay: spots[k][1], s: 6 + 5 * tw, color: mix(WHITE, this.top, 0.3), alpha: this.extras[4] * (0.35 + 0.65 * tw) });
      }
    }
    const mouthY = eyesY + halfH + 22;
    if (this.extras[5] > 0.01) {
      const hh = 2.5 + 8 * this.mouth;
      items.push({ type: 'rbox', ax: (left.cx + right.cx) / 2, ay: mouthY, hw: 15, hh, r: Math.min(15, hh), color: mix(this.top, this.bottom, 0.4), alpha: this.extras[5] });
    }
    if (this.extras[6] > 0.01) {
      items.push({ type: 'ring', ax: (left.cx + right.cx) / 2, ay: mouthY, r: 8, w: 2.6, color: this.top, alpha: this.extras[6] });
    }
    if (this.extras[7] > 0.01) {
      for (let k = 0; k < 3; k++) {
        const v = 0.5 + 0.5 * Math.sin(TAU * t - k * 1.2);
        items.push({ type: 'disc', ax: 180 + 15 * k, ay: 46, r: 4.5, color: this.top, alpha: this.extras[7] * (0.3 + 0.7 * v) });
      }
    }
    if (this.extras[8] > 0.01) {
      for (let k = 0; k < 3; k++) {
        const ang = t * 2.2 + k * TAU / 3;
        const c = hsv(k / 3 + t * 0.1, 0.6, 1);
        items.push({ type: 'disc', ax: CENTRE + 104 * Math.cos(ang), ay: CENTRE + 96 * Math.sin(ang), r: 5.5, color: c, alpha: this.extras[8] });
        items.push({ type: 'disc', ax: CENTRE + 104 * Math.cos(ang - 0.28), ay: CENTRE + 96 * Math.sin(ang - 0.28), r: 3, color: c, alpha: 0.5 * this.extras[8] });
      }
    }
    if (this.extras[9] > 0.01) {
      for (let k = 0; k < 3; k++) {
        const p = (t * 0.4 + k / 3) % 1;
        items.push({ type: 'ring', ax: 36 + k * 84 + 8 * Math.sin(TAU * (p * 1.5 + k * 0.3)), ay: 228 - 150 * p, r: 4 + 4 * p, w: 1.4, color: [150, 235, 255], alpha: this.extras[9] * 0.8 * Math.sin(Math.PI * p) });
      }
    }
  }

  _eyeDistance(e, x, y) {
    const px = x - e.cx;
    let py = y - e.cy;
    if (this.shape === S_ROUND) {
      const hw = e.w / 2;
      const hh = e.h / 2;
      const r = Math.min(e.radius * Math.min(e.w, e.h), Math.min(hw, hh));
      let d = sdRoundBox(px, py, hw, hh, r);
      const lidY = -hh + e.lidTop * e.h + e.lidSlope * px * -e.side;
      d = Math.max(d, (lidY - py) / Math.sqrt(1 + e.lidSlope * e.lidSlope));
      if (e.lidBottom > 0.001) {
        const rc = e.w * 0.85;
        const ccy = hh - e.lidBottom * e.h + rc;
        d = Math.max(d, rc - Math.hypot(px, py - ccy));
        const tipY = ccy - Math.sqrt(Math.max(rc * rc - hw * hw, 0));
        d = Math.max(d, py - tipY);
      }
      return d;
    }
    py /= e.sy;
    let d = 1e6;
    if (this.shape === S_HEART) {
      const s = e.h / 1.104;
      d = sdHeart(px / s, (e.h / 2 - py) / s) * s;
    } else if (this.shape === S_CROSS) {
      const l = Math.min(e.w, e.h) * 0.36;
      const t = Math.min(e.w, e.h) * 0.1;
      d = Math.min(sdSegment(px, py, -l, -l, l, l), sdSegment(px, py, -l, l, l, -l)) - t;
    } else if (this.shape === S_ARC_UP || this.shape === S_ARC_DOWN) {
      const r = e.w * 0.42;
      const t = Math.max(4, e.w * 0.075);
      const dir = this.shape === S_ARC_UP ? 1 : -1;
      const cy = dir * r * 0.35;
      if ((py - cy) * dir <= 0) d = Math.abs(Math.hypot(px, py - cy) - r) - t;
      else d = Math.min(Math.hypot(px - r, py - cy), Math.hypot(px + r, py - cy)) - t;
    } else if (this.shape === S_STAR) {
      const s = Math.min(e.w, e.h) * 0.5;
      d = sdStar5(px, -py + s * 0.08, s * 0.92, 0.48) - s * 0.08;
    }
    return d * Math.min(1, e.sy);
  }

  renderToImageData(imageData) {
    const { width, height, data } = imageData;
    const scale = SCREEN_SIZE / width;
    const midX = (this.scene[0].cx + this.scene[1].cx) / 2;
    const glowMid = mix(this.top, this.bottom, 0.5);
    const items = this.items;
    const topC = this.top;
    const botC = this.bottom;

    for (let y = 0; y < height; y++) {
      const fy = (y + 0.5) * scale;
      const bt = fy / (SCREEN_SIZE - 1);
      const br = BG_TOP[0] + (BG_BOTTOM[0] - BG_TOP[0]) * bt;
      const bg = BG_TOP[1] + (BG_BOTTOM[1] - BG_TOP[1]) * bt;
      const bb = BG_TOP[2] + (BG_BOTTOM[2] - BG_TOP[2]) * bt;

      for (let x = 0; x < width; x++) {
        const fx = (x + 0.5) * scale;
        let r = br, g = bg, b = bb;
        const e = fx < midX ? this.scene[0] : this.scene[1];
        if (fx >= e.x0 && fx <= e.x1 && fy >= e.y0 && fy <= e.y1) {
          const d = this._eyeDistance(e, fx, fy);
          if (d < GLOW) {
            let gw = 1 - Math.max(d, 0) / GLOW;
            gw = gw * gw * 0.275;
            r += glowMid[0] * gw;
            g += glowMid[1] * gw;
            b += glowMid[2] * gw;
          }
          if (d < 0.5) {
            const topY = e.cy - e.h * e.sy / 2;
            const gt = clamp01((fy - topY) / Math.max(1, e.h));
            let fr = topC[0] + (botC[0] - topC[0]) * gt;
            let fg = topC[1] + (botC[1] - topC[1]) * gt;
            let fb = topC[2] + (botC[2] - topC[2]) * gt;
            if (this.highlight) {
              const m = Math.min(e.w, e.h);
              const h1 = Math.hypot(fx - (e.cx - e.w * 0.2), fy - (e.cy - e.h * 0.22)) - m * 0.14;
              const h2 = Math.hypot(fx - (e.cx + e.w * 0.14), fy - (e.cy + e.h * 0.2)) - m * 0.06;
              const a1 = clamp01(0.5 - h1) * 0.9;
              const a2 = clamp01(0.5 - h2) * 0.6;
              fr += (255 - fr) * a1; fg += (255 - fg) * a1; fb += (255 - fb) * a1;
              fr += (255 - fr) * a2; fg += (255 - fg) * a2; fb += (255 - fb) * a2;
            }
            const cov = clamp01(0.5 - d);
            r += (fr - r) * cov;
            g += (fg - g) * cov;
            b += (fb - b) * cov;
          }
        }

        for (let i = 0; i < items.length; i++) {
          const it = items[i];
          let cov = 0;
          if (it.type === 'disc') {
            cov = clamp01(0.5 - (Math.hypot(fx - it.ax, fy - it.ay) - it.r));
          } else if (it.type === 'ellipse') {
            const qx = (fx - it.ax) / it.rx;
            const qy = (fy - it.ay) / it.ry;
            cov = clamp01((1 - (qx * qx + qy * qy)) * 1.6);
          } else if (it.type === 'cap') {
            cov = clamp01(0.5 - (sdSegment(fx, fy, it.ax, it.ay, it.bx, it.by) - it.r));
          } else if (it.type === 'drop') {
            cov = clamp01(0.5 - sdDrop(fx - it.ax, it.ay - fy, it.r, 0.5, it.h));
          } else if (it.type === 'ring') {
            cov = clamp01(0.5 - (Math.abs(Math.hypot(fx - it.ax, fy - it.ay) - it.r) - it.w));
          } else if (it.type === 'sparkle') {
            const s = it.s;
            const sd = Math.min(sdRhombus(fx - it.ax, fy - it.ay, s, s * 0.22), sdRhombus(fx - it.ax, fy - it.ay, s * 0.22, s));
            cov = clamp01(0.5 - sd);
          } else if (it.type === 'rbox') {
            cov = clamp01(0.5 - sdRoundBox(fx - it.ax, fy - it.ay, it.hw, it.hh, it.r));
          }
          if (cov > 0) {
            const a = cov * it.alpha;
            r += (it.color[0] - r) * a;
            g += (it.color[1] - g) * a;
            b += (it.color[2] - b) * a;
          }
        }

        const idx = (y * width + x) * 4;
        data[idx] = r > 255 ? 255 : r;
        data[idx + 1] = g > 255 ? 255 : g;
        data[idx + 2] = b > 255 ? 255 : b;
        data[idx + 3] = 255;
      }
    }
  }
}
