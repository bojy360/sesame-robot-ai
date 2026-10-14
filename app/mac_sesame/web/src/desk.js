// The Sesame robot as a desktop pet, rendered into the transparent pet window
// of the macOS app.
//
// Swift -> JS:  window.desk.poke()          // the user clicked the robot
//               window.desk.play('wave')    // play a firmware motion
//               window.desk.setActive(bool) // pause rendering while hidden
//               window.desk.setBrain(phase, mood)  // the phone's shallow brain
//               window.desk.showThought(text, mood)
//               window.desk.showNotice(title, text, bitmapBase64, wave)  // WeChat
//               window.desk.clearBrain()    // the phone disconnected
//               window.desk.setRoaming(bool)  // walk about and do tricks alone
//               window.desk.setDragging(bool) // the user is dragging the window
//               window.desk.setScreen(left, top, right, bottom)  // visible screen, window px
//               window.desk.blocked(edge)     // a walk reached a screen edge
//               window.desk.setBlasting(bool) // a browser extension is linked to shoot at
//               window.desk.blastTarget(id, x, y)  // its target, window px; no x: none
// JS -> Swift:  webkit.messageHandlers.desk.postMessage(
//                 {type: 'ready'} | {type: 'error', message} |
//                 {type: 'bounds', x, y, width, height} |  // robot rect, CSS px
//                 {type: 'walk', vx, vy} |  // move the window, pt/s, y up; 0 stops
//                 {type: 'blastAim', id} |  // ask the browser for a target
//                 {type: 'blastFire', id, x, y, flightMs} |  // muzzle, window px
//                 {type: 'blastCancel', id})
//
// The model, joint and OLED handling follow the Flutter App's viewer
// (app/flutter_sesame/web_viewer/src/viewer.js); the model, faces.json and
// motions.json are the App's own assets, bundled by the Xcode project, and
// the thought bubble is the App's bubble.js. Brain messages follow
// docs/desk-pet-protocol.md, browser blasting docs/browser-blast-protocol.md.
import {
  ACESFilmicToneMapping, AdditiveBlending, Box3, CanvasTexture, Color, CylinderGeometry,
  DirectionalLight, HemisphereLight, LinearMipmapLinearFilter, Matrix4, Mesh,
  MeshBasicMaterial, MeshStandardMaterial, Group, NearestFilter, Object3D, PMREMGenerator,
  PerspectiveCamera, PlaneGeometry, Quaternion, Scene, SphereGeometry, Sprite, SpriteMaterial,
  SRGBColorSpace, TorusGeometry, Vector3, WebGLRenderer,
} from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { createBubble } from '../../../flutter_sesame/web_viewer/src/bubble.js';

// SG90 no-load speed is about 0.1 s / 60 degrees.
const SERVO_DEGREES_PER_SECOND = 600;
const JOINT_AXIS = new Vector3(0, 1, 0);
// Motions the robot does when clicked.
const POKE_MOTIONS = ['wave', 'cute', 'dance', 'shrug', 'bow', 'shake'];
// Seen from the front-right and a little above (glTF -Z is the robot's front).
const VIEW_DIRECTION = new Vector3(0.55, 0.5, -1).normalize();
const IDLE_FPS = 30;
const MOTION_FPS = 60;

// Visible glass of the OLED module in its mesh's local CAD millimetres; see
// the App viewer for how these were measured.
const SCREEN = {
  right: new Vector3(0, 1, 0),
  up: new Vector3(0.342, 0, -0.9397),
  normal: new Vector3(-0.9397, 0, -0.342),
  depth: 20.55,
  center: [2.36, 38.2],
  size: [21.74, 10.86],
};
const OLED_COLOR = '#9fe8ff';
// Face looped while the phone's brain is thinking (as on the real robot).
const THINKING_FACE = 'brainstorm';
// How long a WeChat message stays on the OLED (firmware notice.show default).
const NOTICE_MS = 10000;

function post(message) {
  const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.desk;
  if (handler) handler.postMessage(message);
}

function postError(error) {
  post({ type: 'error', message: String(error && error.message ? error.message : error) });
}

const renderer = new WebGLRenderer({ antialias: true, alpha: true, premultipliedAlpha: true });
renderer.setClearColor(0x000000, 0);
renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
renderer.outputColorSpace = SRGBColorSpace;
renderer.toneMapping = ACESFilmicToneMapping;
renderer.toneMappingExposure = 0.95;
document.body.appendChild(renderer.domElement);

const scene = new Scene();
scene.environment = new PMREMGenerator(renderer).fromScene(new RoomEnvironment(), 0.04).texture;
scene.add(new HemisphereLight(0xffffff, 0x444444, 0.6));
const sun = new DirectionalLight(0xffffff, 1.2);
sun.position.set(0.3, 0.6, 0.4);
scene.add(sun);

const camera = new PerspectiveCamera(30, 1, 0.005, 5);
let framing = null; // {center, radius} once the model is loaded
// The model inside a pivot at its centre, so it can turn to face where it
// walks; the shadow turns with it.
let robot = null;
let robotModel = null; // the model alone, for its on-screen rectangle
const headLocal = new Vector3(); // top of the head (above the OLED), in robot space
const headAnchor = new Vector3();

function frame() {
  if (!framing) return;
  const vertical = (camera.fov * Math.PI) / 180;
  const horizontal = 2 * Math.atan(Math.tan(vertical / 2) * camera.aspect);
  const distance = framing.radius / Math.sin(Math.min(vertical, horizontal) / 2);
  camera.position.copy(framing.center).addScaledVector(VIEW_DIRECTION, distance);
  camera.lookAt(framing.center);
  // Projections (hit area, walk planning) may run before the next render.
  camera.updateMatrixWorld();
}

function resize() {
  const { clientWidth: width, clientHeight: height } = renderer.domElement;
  renderer.setSize(width, height, false);
  camera.aspect = width / Math.max(height, 1);
  camera.updateProjectionMatrix();
  frame();
  lastBounds = null;
}
window.addEventListener('resize', resize);

// --- Joints ----------------------------------------------------------------
// Joint nodes carry glTF extras sesame_joint, sesame_stand and sesame_sign; a
// joint at logical angle `a` turns about its local +Y by sign * (a - stand).
const joints = {}; // name -> {node, base, sign, stand, current, target}

function applyJoint(joint) {
  const radians = (joint.sign * (joint.current - joint.stand) * Math.PI) / 180;
  joint.node.quaternion.copy(joint.base).multiply(
    new Quaternion().setFromAxisAngle(JOINT_AXIS, radians));
}

function stepJoints(dt) {
  const step = SERVO_DEGREES_PER_SECOND * dt;
  for (const joint of Object.values(joints)) {
    if (joint.current === joint.target) continue;
    const delta = joint.target - joint.current;
    joint.current = Math.abs(delta) <= step ? joint.target : joint.current + Math.sign(delta) * step;
    applyJoint(joint);
  }
}

// --- Simulated OLED --------------------------------------------------------
// Mirrors firmware FaceController: frames loop at the face's rate and the
// idle face blinks every 2-5 s.
const screenCanvas = document.createElement('canvas');
screenCanvas.width = 128;
screenCanvas.height = 64;
const screenContext = screenCanvas.getContext('2d');
const screenTexture = new CanvasTexture(screenCanvas);
screenTexture.colorSpace = SRGBColorSpace;
screenTexture.magFilter = NearestFilter;
screenTexture.minFilter = LinearMipmapLinearFilter;
screenTexture.anisotropy = 4;
let faceBitmaps = null; // name -> {fps, frames: [ImageData]}
const faceState = { requested: 'idle', face: null, frame: 0, nextFrame: 0, nextBlink: 0, blinking: false };

// image2cpp layout (row-major, MSB first, 1 = lit), base64-encoded.
function decodeBitmap(encoded, width, height) {
  const bytes = Uint8Array.from(atob(encoded), (c) => c.charCodeAt(0));
  if (bytes.length < (width / 8) * height) return null;
  const color = new Color(OLED_COLOR);
  const on = [color.r * 255, color.g * 255, color.b * 255];
  const image = screenContext.createImageData(width, height);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const lit = bytes[y * (width / 8) + (x >> 3)] & (0x80 >> (x & 7));
      const i = (y * width + x) * 4;
      if (lit) [image.data[i], image.data[i + 1], image.data[i + 2]] = on;
      image.data[i + 3] = 255;
    }
  }
  return image;
}

function decodeFaces(data) {
  screenCanvas.width = data.width;
  screenCanvas.height = data.height;
  const faces = {};
  for (const [name, face] of Object.entries(data.faces)) {
    faces[name] = {
      fps: Math.max(1, face.fps),
      frames: face.frames.map((encoded) => decodeBitmap(encoded, data.width, data.height)),
    };
  }
  return faces;
}

function findFace(name) {
  const lookup = { default: 'rest', defualt: 'rest', stand: 'idle' }[name] || name;
  return faceBitmaps[lookup] ? lookup : null;
}

function showFace(name, now) {
  faceState.face = name;
  faceState.frame = 0;
  faceState.nextFrame = now + 1000 / faceBitmaps[name].fps;
  screenContext.putImageData(faceBitmaps[name].frames[0], 0, 0);
  screenTexture.needsUpdate = true;
}

// A WeChat message on the screen until this time (performance.now()).
let noticeUntil = 0;
const noticeShowing = () => noticeUntil > performance.now();

// Like the firmware, a face request replaces a notice on the screen.
function setFace(name) {
  noticeUntil = 0;
  faceState.requested = name || 'idle';
  if (!faceBitmaps) return;
  const now = performance.now();
  faceState.blinking = false;
  faceState.nextBlink = now + 2000 + Math.random() * 3000;
  showFace(findFace(faceState.requested) || findFace('rest') || 'idle', now);
}

function stepFace(now) {
  if (noticeUntil) {
    if (now < noticeUntil) return;
    setFace(playing ? faceState.requested : brainFace());
  }
  if (!faceBitmaps || !faceState.face) return;
  if (faceState.face === 'idle' && !faceState.blinking &&
      faceBitmaps.idle_blink && now >= faceState.nextBlink) {
    faceState.blinking = true;
    showFace('idle_blink', now);
    return;
  }
  if (now < faceState.nextFrame) return;
  const face = faceBitmaps[faceState.face];
  faceState.nextFrame = now + 1000 / face.fps;
  if (face.frames.length <= 1) return;
  if (faceState.blinking && faceState.frame + 1 >= face.frames.length) {
    faceState.blinking = false;
    faceState.nextBlink = now + 2000 + Math.random() * 3000;
    showFace('idle', now);
    return;
  }
  faceState.frame = (faceState.frame + 1) % face.frames.length;
  screenContext.putImageData(face.frames[faceState.frame], 0, 0);
  screenTexture.needsUpdate = true;
}

function addScreen(oled) {
  const panel = new Mesh(
    new PlaneGeometry(SCREEN.size[0], SCREEN.size[1]),
    new MeshBasicMaterial({ map: screenTexture, toneMapped: false }));
  const { right, up, normal } = SCREEN;
  panel.quaternion.setFromRotationMatrix(new Matrix4().makeBasis(right, up, normal));
  panel.position.copy(normal).multiplyScalar(SCREEN.depth)
    .addScaledVector(right, SCREEN.center[0])
    .addScaledVector(up, SCREEN.center[1]);
  oled.add(panel);
}

// --- Contact shadow --------------------------------------------------------
// A soft ellipse under the feet so the robot stands on the desktop.
function addShadow(box) {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 128;
  const context = canvas.getContext('2d');
  const gradient = context.createRadialGradient(64, 64, 0, 64, 64, 64);
  gradient.addColorStop(0, 'rgba(0, 0, 0, 0.45)');
  gradient.addColorStop(0.6, 'rgba(0, 0, 0, 0.18)');
  gradient.addColorStop(1, 'rgba(0, 0, 0, 0)');
  context.fillStyle = gradient;
  context.fillRect(0, 0, 128, 128);
  const size = box.getSize(new Vector3());
  const shadow = new Mesh(
    new PlaneGeometry(size.x * 1.25, size.z * 1.25),
    new MeshBasicMaterial({ map: new CanvasTexture(canvas), transparent: true, depthWrite: false }));
  shadow.rotation.x = -Math.PI / 2;
  shadow.position.set(0, box.min.y + 0.0005, 0);
  shadow.renderOrder = -1;
  return shadow;
}

// --- Motions ---------------------------------------------------------------
// Firmware motion timelines (motions.json): servo events [ms, joint index,
// angle or -1 when disabled] and face events [ms, face].
let motions = null; // {joints: [names], motions: {name: {durationMs, servo, face}}}
let playing = null; // {name, motion, start, servo, face, loop, rate}

// `rate` plays the timeline faster (the servos keep up proportionally).
function play(name, loop = false, rate = 1) {
  const motion = motions && motions.motions[name];
  if (!motion) return false;
  playing = { name, motion, start: performance.now(), servo: 0, face: 0, loop, rate };
  return true;
}

function stepMotion(now) {
  if (!playing) return;
  const { motion } = playing;
  const elapsed = (now - playing.start) * playing.rate;
  while (playing.servo < motion.servo.length && motion.servo[playing.servo][0] <= elapsed) {
    const [, index, angle] = motion.servo[playing.servo++];
    const joint = joints[motions.joints[index]];
    if (joint && angle >= 0) joint.target = Math.max(0, Math.min(180, angle));
  }
  // A motion started with a notice leaves the notice on the screen, like
  // the firmware's notice.show with a command.
  while (playing.face < motion.face.length && motion.face[playing.face][0] <= elapsed) {
    const face = motion.face[playing.face++][1];
    if (noticeShowing()) faceState.requested = face;
    else setFace(face);
  }
  if (elapsed >= motion.durationMs) {
    if (playing.loop) {
      Object.assign(playing, { start: now, servo: 0, face: 0 });
      return;
    }
    playing = null;
    if (!noticeShowing()) setFace(brainFace());
  }
}

const pick = (list) => list[Math.floor(Math.random() * list.length)];

function poke() {
  if (roam.state !== 'idle') stopRoaming();
  else if (playing) return;
  play(pick(POKE_MOTIONS));
  scheduleRoam(performance.now(), 8000, 15000);
}

// --- Roaming ---------------------------------------------------------------
// Left alone, the robot roams the whole screen: it picks a spot anywhere on
// the visible screen, turns in place towards it with the firmware's turning
// gait and walks there with its forward gait while the window moves; then it
// pauses, often sets off again, and now and then turns to face the viewer
// for a trick. The desktop is the floor: the robot faces the way its ground
// motion, seen through the camera, moves on screen (walking up the screen is
// walking away), and goes a little slower up and down than sideways. Swift
// reports the visible screen area; it also stops a walk at an edge as a
// safeguard.
// The pet runs its gaits faster than the real robot so it can get across
// the screen; the floor speed scales with the gait so the feet do not slide.
const GAIT_RATE = 1.7;
const WALK_SPEED = 0.03 * GAIT_RATE; // m/s on the floor (real robot: ~0.03)
const TURN_SPEED = ((30 * Math.PI) / 180) * GAIT_RATE; // rad/s while turning
const MIN_TRIP = 250; // pt: trips go somewhere noticeably different
const TRICKS = ['cute', 'shrug', 'bow', 'wave', 'dance', 'shake', 'point', 'swim', 'pushup', 'crab'];
const EDGE_MARGIN = 40; // pt kept from the screen edge (turning widens the robot)
const roam = {
  enabled: false,
  dragging: false,
  state: 'idle', // idle | turning | walking | blasting
  yaw: 0,
  turn: null, // {target, then}
  walk: null, // {vx, vy, until}
  nextAt: 0,
  bout: 0, // walks in a row
  screen: null, // visible screen in window coordinates {left, top, right, bottom}
};

function scheduleRoam(now, min, max) {
  roam.nextAt = now + min + Math.random() * (max - min);
}

const normalizeAngle = (angle) => Math.atan2(Math.sin(angle), Math.cos(angle));

// Yaw at which the robot's front (-Z) faces the camera.
function faceViewerYaw() {
  return Math.atan2(-VIEW_DIRECTION.x, -VIEW_DIRECTION.z);
}

// Window velocity (pt/s, y up) for walking forward at `yaw`: the robot's
// ground motion projected through the camera at the robot's position.
const groundStart = new Vector3();
const groundEnd = new Vector3();
function screenVelocity(yaw) {
  const { clientWidth: width, clientHeight: height } = renderer.domElement;
  const step = 0.01; // m
  groundStart.copy(framing.center).project(camera);
  groundEnd.set(-Math.sin(yaw), 0, -Math.cos(yaw)).multiplyScalar(step).add(framing.center).project(camera);
  const scale = WALK_SPEED / step;
  return {
    vx: ((groundEnd.x - groundStart.x) / 2) * width * scale,
    vy: ((groundEnd.y - groundStart.y) / 2) * height * scale,
  };
}

// The yaw whose walk moves the window most nearly along (dx, dy) (y up).
function yawToward(dx, dy) {
  const length = Math.hypot(dx, dy);
  let best = null;
  for (let i = 0; i < 120; i++) {
    const yaw = (i / 120) * Math.PI * 2 - Math.PI;
    const { vx, vy } = screenVelocity(yaw);
    const match = (vx * dx + vy * dy) / (Math.hypot(vx, vy) * length);
    if (!best || match > best.match) best = { yaw, speed: Math.hypot(vx, vy), match };
  }
  return best;
}

// A trip to a random spot on the visible screen, at least MIN_TRIP away
// when there is room for that. Without the screen yet, a short stroll.
function planWalk() {
  const screen = roam.screen;
  let dx;
  let dy;
  if (screen && lastBounds) {
    // How far the window may move (pt, y up) with the robot staying on screen.
    const minX = screen.left + EDGE_MARGIN - lastBounds.x;
    const maxX = screen.right - EDGE_MARGIN - (lastBounds.x + lastBounds.width);
    const minY = -(screen.bottom - EDGE_MARGIN - (lastBounds.y + lastBounds.height));
    const maxY = lastBounds.y - (screen.top + EDGE_MARGIN);
    if (maxX < minX || maxY < minY) return null;
    let best = null;
    for (let i = 0; i < 12; i++) {
      const x = minX + Math.random() * (maxX - minX);
      // Mostly near the bottom half, where windows leave the desk free.
      const y = minY + Math.pow(Math.random(), 1.6) * (maxY - minY);
      const length = Math.hypot(x, y);
      if (!best || (best.length < MIN_TRIP && length > best.length)) best = { x, y, length };
      if (length >= MIN_TRIP) break;
    }
    if (best.length < 40) return null;
    ({ x: dx, y: dy } = best);
  } else {
    const angle = Math.random() < 0.5 ? 0 : Math.PI;
    dx = Math.cos(angle) * 120;
    dy = 0;
  }
  const { yaw, speed } = yawToward(dx, dy);
  const length = Math.hypot(dx, dy);
  // Go exactly towards the spot at the speed the facing direction gives.
  return { yaw, vx: (dx / length) * speed, vy: (dy / length) * speed, seconds: length / speed };
}

// Turns in place (with the turning gait) to `yaw`, then `then()`.
function turnTo(yaw, then) {
  const delta = normalizeAngle(yaw - roam.yaw);
  if (Math.abs(delta) < 0.15) {
    roam.yaw = yaw;
    then();
    return;
  }
  roam.state = 'turning';
  roam.turn = { target: yaw, direction: Math.sign(delta), then };
  // Turning left is counter-clockwise from above, a positive yaw.
  play(delta > 0 ? 'left' : 'right', true, GAIT_RATE);
}

function startWalk(now, plan) {
  roam.state = 'walking';
  roam.walk = { vx: plan.vx, vy: plan.vy, until: now + plan.seconds * 1000 };
  play('forward', true, GAIT_RATE);
  post({ type: 'walk', vx: plan.vx, vy: plan.vy });
}

function endWalk() {
  if (!roam.walk) return;
  roam.walk = null;
  post({ type: 'walk', vx: 0, vy: 0 });
}

// Back to standing still, wherever it was in a turn or walk.
function stopRoaming() {
  cancelBlast();
  endWalk();
  roam.turn = null;
  if (roam.state !== 'idle') play('stand');
  roam.state = 'idle';
  roam.bout = 0;
}

function decide(now) {
  const sleepy = brain.mood === 'sleepy';
  // Blasting stands in for roaming: shot after shot, and between tries
  // (browser not in front) it waits where it is.
  if (blast.enabled && cannon) {
    if (now >= blast.nextAt) requestBlast(now);
    else roam.nextAt = blast.nextAt;
    return;
  }
  const chance = Math.random();
  // Mostly on the move: after a trip, often set off again after a pause.
  if (!sleepy && (roam.bout > 0 ? chance < 0.6 : chance < 0.75)) {
    const plan = planWalk();
    if (plan) {
      roam.bout++;
      turnTo(plan.yaw, () => startWalk(performance.now(), plan));
      return;
    }
  }
  roam.bout = 0;
  if (sleepy) {
    if (chance < 0.3) play('rest');
  } else if (chance < 0.85) {
    turnTo(faceViewerYaw(), () => {
      roam.state = 'idle';
      play(pick(TRICKS));
    });
  } else {
    turnTo(faceViewerYaw(), () => {
      roam.state = 'idle';
      play('stand');
    });
  }
  scheduleRoam(now, 4000, 10000);
}

function stepRoam(now, dt) {
  if (!robot || !motions || !framing) return;
  const active = roam.enabled || blast.enabled;
  if (roam.state !== 'idle' && (!active || roam.dragging)) {
    stopRoaming();
    scheduleRoam(now, 6000, 12000);
    return;
  }
  if (roam.state === 'turning') {
    const { target, direction, then } = roam.turn;
    const left = normalizeAngle(target - roam.yaw) * direction;
    const step = TURN_SPEED * dt;
    if (left <= step) {
      roam.yaw = target;
      roam.turn = null;
      then();
    } else {
      roam.yaw = normalizeAngle(roam.yaw + direction * step);
    }
    robot.rotation.y = roam.yaw;
    return;
  }
  if (roam.state === 'walking') {
    if (now >= roam.walk.until) {
      endWalk();
      play('stand');
      roam.state = 'idle';
      // A breather at the destination.
      scheduleRoam(now, 1500, 5000);
    }
    return;
  }
  if (roam.state === 'blasting') {
    stepBlast(now, dt);
    return;
  }
  if (!active || roam.dragging) return;
  // Busy (a motion, a message or a thought on show): look again later.
  if (playing || noticeShowing() || brain.speaking) {
    roam.nextAt = Math.max(roam.nextAt, now + 2000);
    return;
  }
  if (now >= roam.nextAt) decide(now);
}

function setRoaming(on) {
  roam.enabled = Boolean(on);
  if (roam.enabled) scheduleRoam(performance.now(), 2000, 4000);
  else if (!blast.enabled) stopRoaming();
}

function setDragging(on) {
  roam.dragging = Boolean(on);
  if (roam.dragging) stopRoaming();
  else scheduleRoam(performance.now(), 6000, 12000);
}

// The visible screen area in window coordinates (y down), from Swift after
// the window moved.
function setScreen(left, top, right, bottom) {
  roam.screen = { left, top, right, bottom };
}

function blocked() {
  if (roam.state !== 'walking') return;
  roam.walk = null; // Swift already stopped the window
  play('stand');
  roam.state = 'idle';
  roam.bout = 0;
  scheduleRoam(performance.now(), 1500, 4000);
}

// --- Browser blasting ------------------------------------------------------
// Switched on in the menu with the 小蛛炸网页 browser extension linked
// (Swift says so), the robot stops roaming and shoots at the page the user
// is looking at, one shot after another: it asks for a target (Swift asks
// the focused browser), turns to face it, raises a cannon from its back,
// charges and fires. The browser flies the ball in from the muzzle and blows
// the element up; the robot cheers, stows the cannon and goes again. No
// target (browser not in front, nothing to hit) and it asks again shortly.
const BLAST_RETRY_MS = 3000; // after the browser had no target
const BLAST_WAIT_MS = 4000; // for the browser to name a target
const CANNON_MS = { deploy: 500, charge: 900, recoil: 300, stow: 450 };
const CANNON_PITCH = 0.45; // rad, the barrel raised for a lob
const CHEERS = ['dance', 'cute', 'point'];
const blast = {
  enabled: false,
  nextAt: 0,
  id: 0,
  phase: null, // null | waiting | turning | firing
  waitUntil: 0,
  target: null, // {x, y}, window px
  start: 0, // the cannon started rising
  firedAt: 0,
  hitAt: 0,
  cheered: false,
};
let cannon = null; // {mount, pivot, barrel, muzzle, glow, flash, size, puffs}

function softTexture() {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 64;
  const context = canvas.getContext('2d');
  const gradient = context.createRadialGradient(32, 32, 0, 32, 32, 32);
  gradient.addColorStop(0, 'rgba(255, 255, 255, 1)');
  gradient.addColorStop(0.4, 'rgba(255, 255, 255, 0.6)');
  gradient.addColorStop(1, 'rgba(255, 255, 255, 0)');
  context.fillStyle = gradient;
  context.fillRect(0, 0, 64, 64);
  return new CanvasTexture(canvas);
}

// A small cannon on the robot's back, barrel to the front (-Z), hidden
// until a shot. Sized by the robot.
function addCannon(box) {
  const dimensions = box.getSize(new Vector3());
  const size = Math.max(dimensions.x, dimensions.z);
  const metal = new MeshStandardMaterial({ color: 0x2b2f36, metalness: 0.8, roughness: 0.35 });
  const brass = new MeshStandardMaterial({ color: 0xc9a24a, metalness: 0.9, roughness: 0.3 });
  const base = new Mesh(new CylinderGeometry(size * 0.16, size * 0.2, size * 0.06, 24), metal);
  base.position.y = size * 0.03;
  const trunnion = new Mesh(new CylinderGeometry(size * 0.03, size * 0.03, size * 0.26, 12), brass);
  trunnion.rotation.z = Math.PI / 2;
  const tube = new Mesh(new CylinderGeometry(size * 0.06, size * 0.085, size * 0.7, 24), metal);
  tube.rotation.x = -Math.PI / 2;
  tube.position.z = -size * 0.22;
  const lip = new Mesh(new TorusGeometry(size * 0.065, size * 0.018, 10, 24), brass);
  lip.position.z = -size * 0.57;
  const band = new Mesh(new TorusGeometry(size * 0.085, size * 0.014, 8, 24), brass);
  band.position.z = size * 0.05;
  const breech = new Mesh(new SphereGeometry(size * 0.1, 20, 14), metal);
  breech.position.z = size * 0.13;
  const muzzle = new Object3D();
  muzzle.position.z = -size * 0.6;
  const texture = softTexture();
  const glow = new Sprite(new SpriteMaterial({
    map: texture, color: 0xff9a30, blending: AdditiveBlending, transparent: true, depthWrite: false,
  }));
  const flash = new Sprite(new SpriteMaterial({
    map: texture, color: 0xffe2a0, blending: AdditiveBlending, transparent: true, depthWrite: false,
  }));
  glow.visible = flash.visible = false;
  muzzle.add(glow, flash);
  const barrel = new Group();
  barrel.add(tube, lip, band, breech, muzzle);
  const pivot = new Group();
  pivot.position.y = size * 0.12;
  pivot.add(barrel, trunnion);
  const mount = new Group();
  // On top of the body, a little behind its middle (+Z is the back).
  mount.position.set(0, box.max.y, size * 0.1);
  mount.add(base, pivot);
  mount.visible = false;
  robot.add(mount);
  cannon = { mount, pivot, barrel, muzzle, glow, flash, size, texture, puffs: [] };
}

function setCannonScale(scale) {
  cannon.mount.visible = scale > 0.001;
  cannon.mount.scale.setScalar(Math.max(scale, 0.001));
}

const easeOutBack = (t) => 1 + 2.7 * Math.pow(t - 1, 3) + 1.7 * Math.pow(t - 1, 2);
const smoothstep = (t) => t * t * (3 - 2 * t);
const clamp01 = (t) => Math.min(1, Math.max(0, t));

// A point in the scene in window px.
const projectedPoint = new Vector3();
function windowPoint(world) {
  const canvas = renderer.domElement.getBoundingClientRect();
  projectedPoint.copy(world).project(camera);
  return {
    x: canvas.left + ((projectedPoint.x + 1) / 2) * canvas.width,
    y: canvas.top + ((1 - projectedPoint.y) / 2) * canvas.height,
  };
}

function requestBlast(now) {
  blast.id += 1;
  blast.phase = 'waiting';
  blast.waitUntil = now + BLAST_WAIT_MS;
  blast.nextAt = now + BLAST_RETRY_MS;
  roam.state = 'blasting';
  post({ type: 'blastAim', id: blast.id });
}

// The browser's answer: its target in window px, or none.
function blastTarget(id, x, y) {
  if (id !== blast.id || blast.phase !== 'waiting') {
    // Too late: take the crosshair off the page again.
    if (x != null) post({ type: 'blastCancel', id });
    return;
  }
  if (x == null || y == null) {
    endBlast();
    roam.state = 'idle';
    scheduleRoam(performance.now(), 1500, 4000);
    return;
  }
  const from = windowPoint(framing.center);
  const dx = x - from.x;
  const dy = from.y - y; // y up
  blast.target = { x, y };
  blast.phase = 'turning';
  turnTo(Math.hypot(dx, dy) < 1 ? faceViewerYaw() : yawToward(dx, dy).yaw, () => {
    roam.state = 'blasting';
    blast.phase = 'firing';
    blast.start = performance.now();
    play('stand');
  });
}

function fireCannon(now) {
  blast.firedAt = now;
  const muzzle = windowPoint(cannon.muzzle.getWorldPosition(new Vector3()));
  const distance = Math.hypot(blast.target.x - muzzle.x, blast.target.y - muzzle.y);
  const flightMs = Math.round(Math.min(1800, Math.max(700, 500 + distance * 0.6)));
  blast.hitAt = now + flightMs;
  post({ type: 'blastFire', id: blast.id, x: Math.round(muzzle.x), y: Math.round(muzzle.y), flightMs });
  const origin = cannon.muzzle.getWorldPosition(new Vector3());
  for (let i = 0; i < 6; i++) {
    const puff = new Sprite(new SpriteMaterial({
      map: cannon.texture, color: 0x9a9a9a, transparent: true, opacity: 0.7, depthWrite: false,
    }));
    puff.position.copy(origin);
    puff.scale.setScalar(cannon.size * 0.12);
    scene.add(puff);
    cannon.puffs.push({
      sprite: puff,
      born: now,
      velocity: new Vector3(Math.random() - 0.5, 0.6 + Math.random(), Math.random() - 0.5).multiplyScalar(cannon.size * 0.5),
    });
  }
}

function stepPuffs(now, dt) {
  cannon.puffs = cannon.puffs.filter((puff) => {
    const t = (now - puff.born) / 1000;
    if (t >= 1) {
      scene.remove(puff.sprite);
      puff.sprite.material.dispose();
      return false;
    }
    puff.sprite.position.addScaledVector(puff.velocity, dt);
    puff.sprite.scale.setScalar(cannon.size * (0.12 + 0.35 * t));
    puff.sprite.material.opacity = 0.7 * (1 - t);
    return true;
  });
}

function stepBlast(now, dt) {
  if (blast.phase === 'waiting') {
    if (now >= blast.waitUntil) {
      endBlast();
      roam.state = 'idle';
      scheduleRoam(now, 1500, 4000);
    }
    return;
  }
  stepPuffs(now, dt);
  const { size, pivot, barrel, glow, flash } = cannon;
  const t = now - blast.start;
  const face = blast.firedAt ? 'excited' : 'angry';
  if (!playing && !noticeShowing() && faceState.requested !== face) setFace(face);
  if (!blast.firedAt) {
    setCannonScale(easeOutBack(clamp01(t / CANNON_MS.deploy)));
    pivot.rotation.x = CANNON_PITCH * smoothstep(clamp01((t - CANNON_MS.deploy * 0.6) / 300));
    const charge = clamp01((t - CANNON_MS.deploy) / CANNON_MS.charge);
    glow.visible = charge > 0;
    glow.scale.setScalar(size * 0.3 * charge * (0.85 + 0.15 * Math.sin(now / 35)));
    if (charge >= 1) fireCannon(now);
    return;
  }
  const since = now - blast.firedAt;
  glow.visible = false;
  const kick = since < 60 ? since / 60 : Math.max(0, 1 - (since - 60) / CANNON_MS.recoil);
  barrel.position.z = size * 0.18 * kick;
  flash.visible = since < 160;
  flash.scale.setScalar(size * 1.1 * (1 - since / 160));
  if (!blast.cheered && now >= blast.hitAt + 150) {
    blast.cheered = true;
    play(pick(CHEERS));
  }
  const stow = clamp01((now - blast.hitAt - 400) / CANNON_MS.stow);
  if (stow > 0) {
    pivot.rotation.x = CANNON_PITCH * (1 - stow);
    setCannonScale(1 - smoothstep(stow));
  }
  if (stow >= 1) {
    endBlast();
    roam.state = 'idle';
    if (!playing) setFace(brainFace());
    blast.nextAt = 0;
    scheduleRoam(now, 1000, 2500);
  }
}

function endBlast() {
  blast.phase = null;
  blast.target = null;
  blast.firedAt = 0;
  blast.cheered = false;
  if (!cannon) return;
  setCannonScale(0);
  cannon.glow.visible = cannon.flash.visible = false;
  cannon.barrel.position.z = 0;
  cannon.pivot.rotation.x = 0;
  for (const puff of cannon.puffs) {
    scene.remove(puff.sprite);
    puff.sprite.material.dispose();
  }
  cannon.puffs = [];
}

// Interrupted (a click, a drag, a message): put the cannon away; a shot not
// yet fired takes its crosshair off the page.
function cancelBlast() {
  if (!blast.phase) return;
  if (!blast.firedAt) post({ type: 'blastCancel', id: blast.id });
  endBlast();
  if (!playing) setFace(brainFace());
}

// Starts shooting straight away; off puts the cannon away and goes back
// to roaming (if that is on).
function setBlasting(on) {
  if (blast.enabled === Boolean(on)) return;
  blast.enabled = Boolean(on);
  stopRoaming();
  blast.nextAt = 0;
  scheduleRoam(performance.now(), 300, 800);
}

// --- Hit area --------------------------------------------------------------
// The window ignores the mouse outside the robot's on-screen rectangle, so
// the desktop under the transparent corners stays clickable.
const robotBox = new Box3();
const corner = new Vector3();
let lastBounds = null;
let nextBoundsCheck = 0;

function updateBounds(now) {
  if (!robot || now < nextBoundsCheck) return;
  nextBoundsCheck = now + 200;
  robotBox.setFromObject(robotModel);
  const canvas = renderer.domElement.getBoundingClientRect();
  const { width, height } = canvas;
  let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
  for (let i = 0; i < 8; i++) {
    corner.set(
      i & 1 ? robotBox.max.x : robotBox.min.x,
      i & 2 ? robotBox.max.y : robotBox.min.y,
      i & 4 ? robotBox.max.z : robotBox.min.z).project(camera);
    const x = ((corner.x + 1) / 2) * width;
    const y = ((1 - corner.y) / 2) * height;
    left = Math.min(left, x); right = Math.max(right, x);
    top = Math.min(top, y); bottom = Math.max(bottom, y);
  }
  const bounds = {
    x: Math.round(canvas.left + Math.max(0, left)),
    y: Math.round(canvas.top + Math.max(0, top)),
    width: Math.round(Math.min(width, right) - Math.max(0, left)),
    height: Math.round(Math.min(height, bottom) - Math.max(0, top)),
  };
  if (lastBounds && ['x', 'y', 'width', 'height'].every((key) => lastBounds[key] === bounds[key])) return;
  lastBounds = bounds;
  post({ type: 'bounds', ...bounds });
}

// --- Phone's shallow brain -------------------------------------------------
// The face follows the brain like the real robot's: the thinking animation
// while a thought is generated, the mood's talking face while the bubble
// types it out, then the mood. A motion's own faces win while it plays.
const brain = { phase: 'off', mood: 'idle', speaking: false };
const bubble = createBubble(document.body, () => {
  brain.speaking = false;
  if (!noticeShowing()) showBrainFace();
});

function brainFace() {
  if (brain.speaking) return brain.mood === 'idle' ? 'idle' : `talk_${brain.mood}`;
  if (brain.phase === 'thinking') return THINKING_FACE;
  return brain.mood;
}

function showBrainFace() {
  if (!playing) setFace(brainFace());
}

function setBrain(phase, mood) {
  brain.phase = phase || 'off';
  brain.mood = mood || 'idle';
  bubble.setThinking(brain.phase === 'thinking');
  showBrainFace();
}

function showThought(text, mood) {
  brain.mood = mood || brain.mood;
  brain.speaking = true;
  bubble.show(text, null);
  showBrainFace();
}

// A WeChat message: its OLED rendering on the screen for NOTICE_MS, the
// text in the bubble, and a wave unless the robot is already moving.
function showNotice(title, text, bitmap, wave) {
  const image = bitmap && decodeBitmap(bitmap, screenCanvas.width, screenCanvas.height);
  if (image) {
    screenContext.putImageData(image, 0, 0);
    screenTexture.needsUpdate = true;
    noticeUntil = performance.now() + NOTICE_MS;
  }
  if (wave) {
    stopRoaming();
    if (!playing || playing.name === 'stand') play('wave');
  }
  const message = title ? `${title}：${text}` : text;
  if (message) {
    brain.speaking = false;
    bubble.show(message, null);
  }
}

function clearBrain() {
  brain.phase = 'off';
  brain.mood = 'idle';
  brain.speaking = false;
  bubble.hide();
  showBrainFace();
}

const projected = new Vector3();
function updateBubble(now) {
  if (!robot) return;
  const canvas = renderer.domElement.getBoundingClientRect();
  robot.localToWorld(headAnchor.copy(headLocal));
  projected.copy(headAnchor).project(camera);
  const head = {
    x: canvas.left + ((projected.x + 1) / 2) * canvas.width,
    y: canvas.top + ((1 - projected.y) / 2) * canvas.height,
  };
  // No brain beside the head here, so the bubble leans right of it.
  bubble.update(head, head.x, document.body.clientWidth, now);
}

// --- Loop ------------------------------------------------------------------
let lastFrame = performance.now();

function renderFrame(now) {
  const fps = playing || blast.phase ? MOTION_FPS : IDLE_FPS;
  if (now - lastFrame < 1000 / fps - 2) return;
  const dt = Math.min((now - lastFrame) / 1000, 0.1);
  lastFrame = now;
  stepRoam(now, dt);
  stepMotion(now);
  stepJoints(dt * (playing ? playing.rate : 1));
  stepFace(now);
  updateBounds(now);
  updateBubble(now);
  renderer.render(scene, camera);
}

function setActive(active) {
  // Paused, the robot could not stop a walk the window is still doing.
  if (!active) stopRoaming();
  renderer.setAnimationLoop(active ? renderFrame : null);
  if (active) lastFrame = performance.now();
}

window.desk = {
  poke, play, setActive, setBrain, showThought, showNotice, clearBrain,
  setRoaming, setDragging, setScreen, blocked, setBlasting, blastTarget,
};

// --- Loading ---------------------------------------------------------------
const facesLoaded = fetch('faces.json')
  .then((response) => response.json())
  .then((data) => {
    faceBitmaps = decodeFaces(data);
    setFace(faceState.requested);
  });
const motionsLoaded = fetch('motions.json')
  .then((response) => response.json())
  .then((data) => { motions = data; });
const modelLoaded = new GLTFLoader().loadAsync('sesame_robot.glb').then((gltf) => {
  const model = gltf.scene;
  let oled = null;
  model.traverse((node) => {
    const data = node.userData || {};
    if (data.sesame_joint) {
      joints[data.sesame_joint] = {
        node,
        base: node.quaternion.clone(),
        sign: data.sesame_sign,
        stand: data.sesame_stand,
        current: data.sesame_stand,
        target: data.sesame_stand,
      };
    }
    if (node.isMesh && /Display_OLED/.test(data.source || '')) oled = node;
  });
  if (oled) addScreen(oled);
  // Joints start at their stand angles, so the box is the standing pose.
  for (const joint of Object.values(joints)) applyJoint(joint);
  const box = new Box3().setFromObject(model);
  const center = box.getCenter(new Vector3());
  robot = new Group();
  robot.position.set(center.x, 0, center.z);
  model.position.set(-center.x, 0, -center.z);
  robot.add(model, addShadow(box));
  robotModel = model;
  addCannon(box);
  roam.yaw = robot.rotation.y = faceViewerYaw();
  scene.add(robot);
  const top = oled ? oled.getWorldPosition(new Vector3()) : center;
  headLocal.set(top.x - center.x, box.max.y, top.z - center.z);
  // Motions sweep the legs further out than the standing pose; keep room.
  framing = { center, radius: box.getSize(new Vector3()).length() * 0.6 };
  resize();
});

Promise.all([facesLoaded, motionsLoaded, modelLoaded])
  .then(() => post({ type: 'ready' }))
  .catch(postError);

resize();
setActive(true);
