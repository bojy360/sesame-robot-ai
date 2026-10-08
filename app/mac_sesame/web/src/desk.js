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
// JS -> Swift:  webkit.messageHandlers.desk.postMessage(
//                 {type: 'ready'} | {type: 'error', message} |
//                 {type: 'bounds', x, y, width, height})  // robot rect, CSS px
//
// The model, joint and OLED handling follow the Flutter App's viewer
// (app/flutter_sesame/web_viewer/src/viewer.js); the model, faces.json and
// motions.json are the App's own assets, bundled by the Xcode project, and
// the thought bubble is the App's bubble.js. Brain messages follow
// docs/desk-pet-protocol.md.
import {
  ACESFilmicToneMapping, Box3, CanvasTexture, Color, DirectionalLight,
  HemisphereLight, LinearMipmapLinearFilter, Matrix4, Mesh, MeshBasicMaterial,
  NearestFilter, PMREMGenerator, PerspectiveCamera, PlaneGeometry, Quaternion,
  Scene, SRGBColorSpace, Vector3, WebGLRenderer,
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
let robot = null;
const headAnchor = new Vector3(); // top of the head, above the OLED

function frame() {
  if (!framing) return;
  const vertical = (camera.fov * Math.PI) / 180;
  const horizontal = 2 * Math.atan(Math.tan(vertical / 2) * camera.aspect);
  const distance = framing.radius / Math.sin(Math.min(vertical, horizontal) / 2);
  camera.position.copy(framing.center).addScaledVector(VIEW_DIRECTION, distance);
  camera.lookAt(framing.center);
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
  const center = box.getCenter(new Vector3());
  shadow.position.set(center.x, box.min.y + 0.0005, center.z);
  shadow.renderOrder = -1;
  scene.add(shadow);
}

// --- Motions ---------------------------------------------------------------
// Firmware motion timelines (motions.json): servo events [ms, joint index,
// angle or -1 when disabled] and face events [ms, face].
let motions = null; // {joints: [names], motions: {name: {durationMs, servo, face}}}
let playing = null; // {motion, start, servo, face}

function play(name) {
  const motion = motions && motions.motions[name];
  if (!motion) return false;
  playing = { motion, start: performance.now(), servo: 0, face: 0 };
  return true;
}

function stepMotion(now) {
  if (!playing) return;
  const { motion } = playing;
  const elapsed = now - playing.start;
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
    playing = null;
    if (!noticeShowing()) setFace(brainFace());
  }
}

function poke() {
  if (playing) return;
  play(POKE_MOTIONS[Math.floor(Math.random() * POKE_MOTIONS.length)]);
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
  robotBox.setFromObject(robot);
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
  if (wave && !playing) play('wave');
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
  const fps = playing ? MOTION_FPS : IDLE_FPS;
  if (now - lastFrame < 1000 / fps - 2) return;
  const dt = Math.min((now - lastFrame) / 1000, 0.1);
  lastFrame = now;
  stepMotion(now);
  stepJoints(dt);
  stepFace(now);
  updateBounds(now);
  updateBubble(now);
  renderer.render(scene, camera);
}

function setActive(active) {
  renderer.setAnimationLoop(active ? renderFrame : null);
  if (active) lastFrame = performance.now();
}

window.desk = { poke, play, setActive, setBrain, showThought, showNotice, clearBrain };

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
  scene.add(model);
  robot = model;
  const box = new Box3().setFromObject(model);
  addShadow(box);
  const top = oled ? oled.getWorldPosition(new Vector3()) : box.getCenter(new Vector3());
  headAnchor.set(top.x, box.max.y, top.z);
  // Motions sweep the legs further out than the standing pose; keep room.
  framing = { center: box.getCenter(new Vector3()), radius: box.getSize(new Vector3()).length() * 0.6 };
  resize();
});

Promise.all([facesLoaded, motionsLoaded, modelLoaded])
  .then(() => post({ type: 'ready' }))
  .catch(postError);

resize();
setActive(true);
