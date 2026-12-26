// Articulated Sesame robot viewer embedded in the Flutter App.
//
// Flutter -> JS:  window.sesame.setJointAngles({R1: 135, ...}, instant)
//                 window.sesame.setServoStates({R1: 'ok' | 'fault' | 'testing'})
//                 window.sesame.setFace('happy')
//                 window.sesame.setBrain('off' | 'loading' | 'idle' | 'thinking' | 'speaking' | 'drawing')
//                 window.sesame.showThought('text', holdMs)  // null hides
//                 window.sesame.setUrge(0.4)  // urge to think, quickens idle sparks
//                 window.sesame.setPaint({parts: {top: {color: '#rrggbb', finish: 'gloss'}, ...},
//                                         decals: [{id, mesh, p, n, size, angle, sticker}]})
//                 window.sesame.setPaintMode('off' | 'parts' | 'decals')  // brain hidden unless off
//                 window.sesame.flashPart('top')
//                 window.sesame.selectDecal(id)  // null clears
//                 window.sesame.setExplode(true)  // repair mode: exploded view in the stand pose
//                 window.sesame.setSpin(true)  // keeps turning; a tap pauses it, a drag turns it off
// JS -> Flutter:  SesameViewer.postMessage('ready' | 'tap:<joint>' | 'tap:screen' |
//                                          'tap:brain' | 'longpress:brain' |
//                                          'part:<part>' (parts mode) |
//                                          'decal:<id>' | 'decal:' (decals mode: picked
//                                          a decal / missed) | 'place:{mesh, p, n}' |
//                                          'piece:<piece>' (exploded: e.g. 'servo:L1') |
//                                          'spin:off' (dragged while spinning) |
//                                          'thought:done' | 'error:<text>')
//
// Joint nodes carry glTF extras from tool/export_model.py: sesame_joint,
// sesame_stand and sesame_sign. A joint at logical angle `a` is rotated about
// its local +Y (Blender's local +Z) by sign * (a - stand) degrees.
import {
  ACESFilmicToneMapping, Box3, CanvasTexture, Clock, Color, DirectionalLight, Euler,
  HemisphereLight, LinearMipmapLinearFilter, Matrix4, Mesh, MeshBasicMaterial, MeshStandardMaterial,
  NearestFilter, Object3D, PMREMGenerator,
  PerspectiveCamera, PlaneGeometry, Quaternion, Raycaster, Scene, SRGBColorSpace,
  Vector2, Vector3, WebGLRenderer,
} from 'three';
import { DecalGeometry } from 'three/examples/jsm/geometries/DecalGeometry.js';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { createBrain } from './brain.js';
import { createBubble } from './bubble.js';
import { ColorFaceAnimator, findColorLook } from './color_face.js';
import { buildHouse } from './house.js';

// SG90 no-load speed is about 0.1 s / 60 degrees.
const SERVO_DEGREES_PER_SECOND = 600;
const STATE_COLORS = {
  ok: new Color(0.1, 0.75, 0.25),
  fault: new Color(0.9, 0.08, 0.08),
  testing: new Color(1.0, 0.65, 0.0),
};
const JOINT_AXIS = new Vector3(0, 1, 0);

// Paintable parts. Printed parts are found by their glTF extras
// `source_stl`; the servos by their Servo_* materials.
const PART_STL = [
  [/^Top-Cover/, 'top'],
  [/^Bottom-Cover/, 'bottom'],
  [/^Internal-Frame/, 'frame'],
  [/^[LR][12]-/, 'thigh'],
  [/^[LR][34]-/, 'shin'],
];
const FINISHES = {
  matte: { roughness: 0.85, metalness: 0, glow: 0 },
  gloss: { roughness: 0.18, metalness: 0, glow: 0 },
  metal: { roughness: 0.32, metalness: 0.9, glow: 0 },
  glow: { roughness: 0.5, metalness: 0, glow: 0.55 },
};
const FLASH_SECONDS = 0.6;
const EXPLODE_SECONDS = 0.8;
// Decal sizes are in metres, the model's world units.
const DECAL_SIZE = [0.006, 0.04];
const STICKER_FONT = '-apple-system, "PingFang SC", "Noto Sans CJK SC", sans-serif';
const EMOJI_FONT = '"Apple Color Emoji", "Noto Color Emoji", "Segoe UI Emoji", sans-serif';

// Visible active glass of the 1.3" 240x240 ST7789 TFT module (measured from
// AIMech Sesame小蛛机器人-PCB.aimech `part_1989`). In glTF metres (Y-up, -Z-front).
const TFT_SCREEN = {
  right: new Vector3(-1, 0, 0),
  up: new Vector3(0, 0.9397, 0.3420),
  normal: new Vector3(0, 0.3420, -0.9397),
  position: new Vector3(0, 0.07402, -0.03452),
  size: [0.0234, 0.0234],
};
const OLED_COLOR = '#9fe8ff';

// Default framing: sphere radius as a share of the robot's bounding-box
// diagonal, and how far (in brain sizes) to lift the view for the brain.
const FRAME_RADIUS = window.__frameRadius || 0.44;
const FRAME_LIFT = window.__frameLift || 0.6;
// The fixed scenes (room, forest, lake) open this much closer than their
// whole extent, so the robot reads well on a narrow phone screen.
const SCENE_ZOOM = 0.7;

function post(message) {
  if (window.SesameViewer) window.SesameViewer.postMessage(message);
}

const renderer = new WebGLRenderer({ antialias: true, alpha: true });
renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
renderer.outputColorSpace = SRGBColorSpace;
renderer.toneMapping = ACESFilmicToneMapping;
renderer.toneMappingExposure = 0.9;
document.body.appendChild(renderer.domElement);

const scene = new Scene();
scene.environment = new PMREMGenerator(renderer).fromScene(new RoomEnvironment(), 0.04).texture;
scene.add(new HemisphereLight(0xffffff, 0x444444, 0.6));
const sun = new DirectionalLight(0xffffff, 1.2);
sun.position.set(0.3, 0.6, 0.4);
scene.add(sun);

const camera = new PerspectiveCamera(35, 1, 0.005, 5);

// The robot's "mind", floating above it, and its thought bubble.
const brain = createBrain();
brain.group.visible = false; // until placed over the loaded robot
scene.add(brain.group);
scene.add(brain.beam);
const bubble = createBubble(document.body, () => post('thought:done'));
const headAnchor = new Vector3();
const controls = new OrbitControls(camera, renderer.domElement);
controls.enablePan = false;
controls.enableDamping = true;
controls.autoRotate = true;
controls.autoRotateSpeed = 1.2;
controls.addEventListener('start', () => {
  controls.autoRotate = false;
  userMovedCamera = true;
});
// With spin on (for demos) the robot turns again after a tap; a drag ends it.
let spin = false;
controls.addEventListener('end', () => {
  if (spin) controls.autoRotate = true;
});

// Fits the robot in both the vertical and the (narrower on phones)
// horizontal field of view, keeping the current viewing direction.
function frame() {
  if (!framing) return;
  const vertical = (camera.fov * Math.PI) / 180;
  const horizontal = 2 * Math.atan(Math.tan(vertical / 2) * camera.aspect);
  const distance = (framing.radius / Math.sin(Math.min(vertical, horizontal) / 2)) * 1.05;
  const direction = camera.position.clone().sub(controls.target);
  if (direction.lengthSq() === 0) direction.set(0.9, 0.55, -1.1);
  controls.target.copy(framing.center);
  camera.position.copy(framing.center).add(direction.normalize().multiplyScalar(distance));
  controls.minDistance = distance * 0.4;
  controls.maxDistance = distance * 2.5;
  controls.update();
}

const joints = {};        // name -> {node, base, sign, stand, current, target}
const servoMaterials = {}; // name -> {material, color, emissive}
// part -> [{material, servo, color, emissive, roughness, metalness}], the
// last four as loaded from the model.
const paintParts = {};
let paint = {};
let paintMode = 'off';
const decalTargets = {}; // glTF node name -> paintable mesh
const decals = {}; // id -> {key, mesh}
const stickerTextures = {}; // sticker JSON -> CanvasTexture
let selectedDecal = null;
let flash = null; // {materials: [{material, emissive}], start}
let servoMeshes = [];
let pendingAngles = null;
let pendingStates = {};
let framing = null; // {center, radius} once the model is loaded
let userMovedCamera = false;
// Exploded view: [{node, base, offset}] with offsets in parent space.
const pieces = [];
let explode = { on: false, t: 0 };
let lastAngles = {};
let house = null, houseData = null, houseKey = '', robotFraming = null, robotBox = null;
function setHome(data) {
  houseData = data;
  if (!robotBox) return;
  const key = data ? JSON.stringify({ ...data, collected: undefined }) : '';
  if (key !== houseKey) {
    house?.dispose(); house = null; houseKey = key;
    if (data) {
      const size = robotBox.getSize(new Vector3());
      const radius = Math.max(size.x, size.z) * 1.5;
      house = buildHouse(data, radius, robotBox.min.y);
      scene.add(house.group);
      // The lake reaches below the robot's feet, so it is framed by its bounds.
      if (data.version === 2 || data.scene === 'lake') {
        const bounds = new Box3().setFromObject(house.group).union(robotBox);
        framing = {center: bounds.getCenter(new Vector3()),radius: bounds.getSize(new Vector3()).length()*0.56};
      } else {
        framing = { center: new Vector3(0, robotBox.min.y + radius * 0.27, 0), radius: radius * 1.52 };
      }
      if (data.version !== 2) framing.radius *= SCENE_ZOOM;
      controls.autoRotate = spin;
      camera.position.copy(framing.center).add(data.version === 2 ? new Vector3(1, 0.8, 1.2) : new Vector3(1, 1.05, -1.5));
      camera.far = Math.max(5, framing.radius * 30); camera.updateProjectionMatrix();
      renderer.shadowMap.enabled = true;
      sun.castShadow = true;
      sun.shadow.mapSize.set(1024, 1024);
      sun.shadow.camera.left = sun.shadow.camera.bottom = -radius * 2;
      sun.shadow.camera.right = sun.shadow.camera.top = radius * 2;
      sun.shadow.camera.near = 0.01; sun.shadow.camera.far = 10;
      sun.shadow.bias = -0.0003;
    } else {
      framing = robotFraming;
      renderer.shadowMap.enabled = false;
      camera.position.set(0.9, 0.55, -1.1);
    }
    if (explode.on) {
      explode.saved = framing;
      framing = explode.framing;
    }
    userMovedCamera = false; frame();
  }
  if (house) house.stars.forEach((star, i) => { star.visible = !(data.collected || []).includes(i); });
}

function resize() {
  const { clientWidth: width, clientHeight: height } = document.body;
  renderer.setSize(width, height, false);
  camera.aspect = width / Math.max(height, 1);
  camera.updateProjectionMatrix();
  const bufferHeight = height * renderer.getPixelRatio();
  brain.setScale(bufferHeight / (2 * Math.tan((camera.fov * Math.PI) / 360)));
  if (!userMovedCamera) frame();
}
window.addEventListener('resize', resize);
resize();

function applyJoint(joint) {
  const radians = (joint.sign * (joint.current - joint.stand) * Math.PI) / 180;
  const axis = joint.axis || JOINT_AXIS;
  joint.node.quaternion.copy(joint.base).multiply(
    new Quaternion().setFromAxisAngle(axis, radians));
}

function setJointAngles(angles, instant) {
  if (!Object.keys(joints).length) {
    pendingAngles = { angles, instant };
    return;
  }
  Object.assign(lastAngles, angles);
  // The exploded parts are laid out in the stand pose.
  if (explode.on) return;
  for (const [name, angle] of Object.entries(angles || {})) {
    const joint = joints[name];
    if (!joint || typeof angle !== 'number') continue;
    joint.target = Math.max(0, Math.min(180, angle));
    if (instant) {
      joint.current = joint.target;
      applyJoint(joint);
    }
  }
}

function setServoStates(states) {
  endFlash();
  pendingStates = states || {};
  for (const [name, entry] of Object.entries(servoMaterials)) {
    const color = STATE_COLORS[pendingStates[name]];
    entry.material.color.copy(color || entry.color);
    entry.material.emissive.copy(color ? color.clone().multiplyScalar(0.7) : entry.emissive);
  }
}

// Hidden views (e.g. an inactive tab) stop rendering to save power.
function setActive(active) {
  renderer.setAnimationLoop(active ? renderFrame : null);
  if (active) clock.getDelta();
}

// --- Simulated 1.3" 240x240 colour TFT screen (with bitmap fallback) -------
// Uses the procedural 240x240 colour faces from firmware/espidf/main/color_face.cpp
// drawn full-bleed 1:1 on the square TFT active area.
const COLOR_FRAME_SIZE = 160;
const screenCanvas = document.createElement('canvas');
screenCanvas.width = COLOR_FRAME_SIZE;
screenCanvas.height = COLOR_FRAME_SIZE;
const screenContext = screenCanvas.getContext('2d');
const colorImage = screenContext.createImageData(COLOR_FRAME_SIZE, COLOR_FRAME_SIZE);
const colorAnimator = new ColorFaceAnimator();
let useColorFace = true;
let lastColorDraw = 0;

const screenTexture = new CanvasTexture(screenCanvas);
screenTexture.colorSpace = SRGBColorSpace;
screenTexture.magFilter = NearestFilter;
screenTexture.minFilter = LinearMipmapLinearFilter;
screenTexture.anisotropy = 4;
let faceBitmaps = null; // name -> {fps, frames: [ImageData]}
const faceState = { requested: 'idle', face: null, frame: 0, nextFrame: 0, nextBlink: 0, blinking: false };

function drawColorFrame(now) {
  const dt = lastColorDraw ? Math.min((now - lastColorDraw) / 1000, 0.1) : 0;
  lastColorDraw = now;
  colorAnimator.step(dt);
  colorAnimator.renderToImageData(colorImage);
  screenContext.putImageData(colorImage, 0, 0);
  screenTexture.needsUpdate = true;
}

function decodeFaces(data) {
  const color = new Color(OLED_COLOR);
  const on = [color.r * 255, color.g * 255, color.b * 255];
  const faces = {};
  for (const [name, face] of Object.entries(data.faces)) {
    faces[name] = {
      width: data.width,
      height: data.height,
      fps: Math.max(1, face.fps),
      frames: face.frames.map((encoded) => {
        const bytes = Uint8Array.from(atob(encoded), (c) => c.charCodeAt(0));
        const image = screenContext.createImageData(data.width, data.height);
        for (let y = 0; y < data.height; y++) {
          for (let x = 0; x < data.width; x++) {
            const lit = bytes[y * (data.width / 8) + (x >> 3)] & (0x80 >> (x & 7));
            const i = (y * data.width + x) * 4;
            if (lit) [image.data[i], image.data[i + 1], image.data[i + 2]] = on;
            image.data[i + 3] = 255;
          }
        }
        return image;
      }),
    };
  }
  return faces;
}

function drawBitmapFrame(face, index) {
  const tmp = document.createElement('canvas');
  tmp.width = face.width;
  tmp.height = face.height;
  tmp.getContext('2d').putImageData(face.frames[index], 0, 0);
  const w = screenCanvas.width;
  const h = screenCanvas.height;
  const drawH = (w * face.height) / face.width;
  screenContext.fillStyle = '#000';
  screenContext.fillRect(0, 0, w, h);
  screenContext.drawImage(tmp, 0, (h - drawH) / 2, w, drawH);
  screenTexture.needsUpdate = true;
}

function findFace(name) {
  const lookup = { default: 'rest', defualt: 'rest', stand: 'idle' }[name] || name;
  return faceBitmaps && faceBitmaps[lookup] ? lookup : null;
}

function showFace(name, now) {
  faceState.face = name;
  faceState.frame = 0;
  faceState.nextFrame = now + 1000 / faceBitmaps[name].fps;
  drawBitmapFrame(faceBitmaps[name], 0);
}

function setFace(name) {
  faceState.requested = name || 'idle';
  const now = performance.now();
  if (findColorLook(faceState.requested)) {
    useColorFace = true;
    colorAnimator.setLook(faceState.requested);
    drawColorFrame(now);
    return;
  }
  useColorFace = false;
  if (!faceBitmaps) return;
  faceState.blinking = false;
  faceState.nextBlink = now + 2000 + Math.random() * 3000;
  showFace(findFace(faceState.requested) || findFace('rest') || 'idle', now);
}

function stepFace(now) {
  if (useColorFace) {
    if (now - lastColorDraw < 33) return;
    drawColorFrame(now);
    return;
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
  drawBitmapFrame(face, faceState.frame);
}

function addScreen(oled) {
  const panel = new Mesh(
    new PlaneGeometry(TFT_SCREEN.size[0], TFT_SCREEN.size[1]),
    // Unlit and not tone mapped: a TFT emits its own light.
    new MeshBasicMaterial({ map: screenTexture, toneMapped: false }));
  const { right, up, normal, position } = TFT_SCREEN;
  panel.quaternion.setFromRotationMatrix(new Matrix4().makeBasis(right, up, normal));
  panel.position.copy(position);
  panel.userData.screen = true;
  oled.userData.screen = true;
  oled.parent.add(panel);
}

// Render the initial colour face immediately while faces.json loads as fallback.
drawColorFrame(performance.now());

fetch('faces.json')
  .then((response) => response.json())
  .then((data) => {
    faceBitmaps = decodeFaces(data);
    if (!useColorFace) setFace(faceState.requested);
  })
  .catch((error) => post(`error:faces ${error && error.message ? error.message : error}`));

// --- Paint ------------------------------------------------------------------
function setPaint(scheme) {
  endFlash();
  paint = scheme || {};
  const parts = paint.parts || {};
  for (const [part, entries] of Object.entries(paintParts)) {
    const spec = parts[part];
    const finish = spec && FINISHES[spec.finish];
    for (const entry of entries) {
      const { material } = entry;
      if (finish && typeof spec.color === 'string') {
        material.color.set(spec.color);
        material.roughness = finish.roughness;
        material.metalness = finish.metalness;
        material.emissive.copy(material.color).multiplyScalar(finish.glow);
      } else {
        material.color.copy(entry.color);
        material.roughness = entry.roughness;
        material.metalness = entry.metalness;
        material.emissive.copy(entry.emissive);
      }
      // Servo state colors override the paint; it is their resting look.
      if (entry.servo) {
        servoMaterials[entry.servo].color.copy(material.color);
        servoMaterials[entry.servo].emissive.copy(material.emissive);
      }
    }
  }
  setServoStates(pendingStates);
  syncDecals(Array.isArray(paint.decals) ? paint.decals : []);
}

function setPaintMode(mode) {
  paintMode = mode === 'parts' || mode === 'decals' ? mode : 'off';
  const painting = paintMode !== 'off';
  const showBrain = !painting && !explode.on && brainState !== 'hidden';
  brain.group.visible = showBrain && Boolean(robot);
  brain.beam.visible = showBrain;
  if (painting) bubble.hide();
}

// --- Decals -----------------------------------------------------------------
// A decal is projected onto one mesh (DecalGeometry, so the model needs no
// UVs) and parented to it, so it follows that leg. Its point and normal are
// stored in the mesh's local space.
function stickerTexture(sticker) {
  const key = JSON.stringify(sticker);
  if (stickerTextures[key]) return stickerTextures[key];
  const canvas = document.createElement('canvas');
  const context = canvas.getContext('2d');
  let texture;
  if (sticker.kind === 'pixels') {
    canvas.width = 16;
    canvas.height = 16;
    (sticker.rows || []).forEach((row, y) => [...row].forEach((symbol, x) => {
      const color = (sticker.palette || {})[symbol];
      if (!color) return;
      context.fillStyle = color;
      context.fillRect(x, y, 1, 1);
    }));
    texture = new CanvasTexture(canvas);
    texture.magFilter = NearestFilter;
    texture.minFilter = NearestFilter;
    texture.generateMipmaps = false;
  } else {
    canvas.width = 256;
    canvas.height = 256;
    context.textAlign = 'center';
    context.textBaseline = 'middle';
    const value = String(sticker.value || '');
    if (sticker.kind === 'emoji') {
      context.font = `200px ${EMOJI_FONT}`;
      context.fillText(value, 128, 140);
    } else {
      let size = 200;
      context.font = `bold ${size}px ${STICKER_FONT}`;
      const width = context.measureText(value).width;
      if (width > 232) size = Math.floor((size * 232) / width);
      context.font = `bold ${size}px ${STICKER_FONT}`;
      context.lineJoin = 'round';
      context.lineWidth = Math.max(4, size * 0.1);
      context.strokeStyle = 'rgba(0, 0, 0, 0.55)';
      context.strokeText(value, 128, 132);
      context.fillStyle = sticker.color || '#ffffff';
      context.fillText(value, 128, 132);
    }
    texture = new CanvasTexture(canvas);
    texture.anisotropy = 4;
  }
  texture.colorSpace = SRGBColorSpace;
  stickerTextures[key] = texture;
  return texture;
}

const decalHelper = new Object3D();
const decalSpin = new Quaternion();
const DECAL_AXIS = new Vector3(0, 0, 1);
function buildDecal(spec) {
  const target = decalTargets[spec.mesh];
  if (!target || !Array.isArray(spec.p) || !Array.isArray(spec.n)) return null;
  target.updateWorldMatrix(true, false);
  const position = new Vector3().fromArray(spec.p).applyMatrix4(target.matrixWorld);
  const normal = new Vector3().fromArray(spec.n).transformDirection(target.matrixWorld);
  decalHelper.position.copy(position);
  decalHelper.lookAt(position.clone().add(normal));
  decalHelper.quaternion.multiply(
    decalSpin.setFromAxisAngle(DECAL_AXIS, ((spec.angle || 0) * Math.PI) / 180));
  const size = Math.max(DECAL_SIZE[0], Math.min(DECAL_SIZE[1], spec.size || 0.016));
  const geometry = new DecalGeometry(target, position,
    new Euler().setFromQuaternion(decalHelper.quaternion), new Vector3(size, size, size));
  // DecalGeometry is in world space; the decal lives in its mesh's.
  geometry.applyMatrix4(target.matrixWorld.clone().invert());
  const mesh = new Mesh(geometry, new MeshStandardMaterial({
    map: stickerTexture(spec.sticker || {}),
    transparent: true,
    depthWrite: false,
    polygonOffset: true,
    polygonOffsetFactor: -4,
    roughness: 0.55,
  }));
  mesh.userData.decal = spec.id;
  target.add(mesh);
  return mesh;
}

function removeDecal(id) {
  const { mesh } = decals[id];
  mesh.removeFromParent();
  mesh.geometry.dispose();
  mesh.material.dispose();
  delete decals[id];
}

function syncDecals(specs) {
  if (!robot) return;
  const wanted = new Set();
  for (const spec of specs) {
    if (!spec || typeof spec.id !== 'string') continue;
    wanted.add(spec.id);
    const key = JSON.stringify(spec);
    if (decals[spec.id] && decals[spec.id].key === key) continue;
    if (decals[spec.id]) removeDecal(spec.id);
    const mesh = buildDecal(spec);
    if (mesh) decals[spec.id] = { key, mesh };
  }
  for (const id of Object.keys(decals)) if (!wanted.has(id)) removeDecal(id);
  // Drop textures no decal shows any more.
  const used = new Set(specs.map((spec) => spec && JSON.stringify(spec.sticker || {})));
  for (const [key, texture] of Object.entries(stickerTextures)) {
    if (used.has(key)) continue;
    texture.dispose();
    delete stickerTextures[key];
  }
  selectDecal(selectedDecal);
}

function selectDecal(id) {
  for (const entry of Object.values(decals)) entry.mesh.material.opacity = 1;
  selectedDecal = id && decals[id] ? id : null;
}

// The selected decal breathes so it is clear what the sliders change.
function stepDecalSelection(now) {
  if (!selectedDecal) return;
  decals[selectedDecal].mesh.material.opacity = 0.55 + 0.45 * Math.cos(now / 220) ** 2;
}

// Briefly brightens a part so a pick on the model or in the list is seen.
function flashPart(part) {
  endFlash();
  const entries = paintParts[part];
  if (!entries) return;
  flash = {
    materials: entries.map(({ material }) => ({ material, emissive: material.emissive.clone() })),
    start: performance.now(),
  };
}

function endFlash() {
  if (!flash) return;
  for (const { material, emissive } of flash.materials) material.emissive.copy(emissive);
  flash = null;
}

const flashColor = new Color();
function stepFlash(now) {
  if (!flash) return;
  const t = (now - flash.start) / 1000 / FLASH_SECONDS;
  if (t >= 1) {
    endFlash();
    return;
  }
  const level = 0.45 * Math.sin(t * Math.PI);
  for (const { material, emissive } of flash.materials) {
    material.emissive.copy(emissive).add(flashColor.setScalar(level));
  }
}

// --- Exploded view ---------------------------------------------------------
// Covers lift off, the frame stays, servos and legs slide outward from the
// body. Offsets are measured once in the stand pose, the pose the model was
// exported in, and each is relative to its (already moved) parent.
function piece(id, node, offset) {
  node.updateWorldMatrix(true, false);
  const target = node.getWorldPosition(new Vector3()).add(offset);
  const local = node.parent.worldToLocal(target).sub(node.position);
  pieces.push({ node, base: node.position.clone(), offset: local });
  node.traverse((child) => {
    if (child.isMesh && !child.userData.piece) child.userData.piece = id;
  });
}

function buildPieces(model, box) {
  const size = box.getSize(new Vector3()).length();
  const center = box.getCenter(new Vector3());
  const outward = (node, distance, lift = 0) => {
    const at = new Box3().setFromObject(node).getCenter(new Vector3());
    const direction = at.sub(center).setY(0).normalize();
    return direction.multiplyScalar(distance * size).setY(lift * size);
  };
  const byName = {};
  model.traverse((node) => { byName[node.name] = node; });
  const find = (pattern) => Object.values(byName).filter((node) => pattern.test(node.name));
  // Innermost first: a mesh belongs to the first piece that contains it.
  for (const node of find(/^Servo_[LR][34]$/)) piece(`servo:${node.name.substring(6)}`, node, outward(node, 0.12, 0.1));
  for (const node of find(/^Joint_[LR][34]$/)) piece(`shin:${node.userData.sesame_joint}`, node, outward(node, 0.18));
  for (const node of find(/^Joint_[LR][12]$/)) piece(`thigh:${node.userData.sesame_joint}`, node, outward(node, 0.28, 0.08));
  for (const node of find(/^Servo_[LR][12]$/)) piece(`servo:${node.name.substring(6)}`, node, outward(node, 0.1, 0.22));
  for (const node of find(/^Top-Cover/)) piece('top', node, new Vector3(0, 0.5, 0).multiplyScalar(size));
  for (const node of find(/Display_OLED/)) piece('oled', node, new Vector3(0, 0.36, -0.3).multiplyScalar(size));
  for (const node of find(/^Bottom-Cover/)) piece('bottom', node, new Vector3(0, -0.24, 0).multiplyScalar(size));
  for (const node of find(/^Internal-Frame/)) piece('frame', node, new Vector3());
  explode.framing = {
    center: center.clone().add(new Vector3(0, 0.12 * size, 0)),
    radius: size * 0.95,
  };
}

function setExplode(on) {
  on = Boolean(on);
  if (on === explode.on) return;
  explode.on = on;
  endFlash();
  for (const [name, joint] of Object.entries(joints)) {
    const angle = lastAngles[name];
    joint.target = on || typeof angle !== 'number' ? joint.stand : Math.max(0, Math.min(180, angle));
  }
  const calm = paintMode === 'off' && !on && brainState !== 'hidden';
  brain.group.visible = calm && Boolean(robot);
  brain.beam.visible = calm;
  // The exploded view stays clean: no thought bubble while it is open.
  if (on) {
    bubble.hide();
    post('thought:done');
  }
  bubble.setThinking(brainState === 'thinking' && !on);
  if (explode.framing) {
    if (on) explode.saved = framing;
    framing = on ? explode.framing : explode.saved || robotFraming;
    frame();
  }
}

function stepExplode(dt) {
  const goal = explode.on ? 1 : 0;
  if (explode.t === goal) return;
  // The legs settle into the stand pose before the parts move apart.
  if (explode.on && Object.values(joints).some((joint) => joint.current !== joint.target)) return;
  const step = dt / EXPLODE_SECONDS;
  explode.t = Math.abs(goal - explode.t) <= step ? goal : explode.t + Math.sign(goal - explode.t) * step;
  const eased = explode.t * explode.t * (3 - 2 * explode.t);
  for (const { node, base, offset } of pieces) node.position.copy(base).addScaledVector(offset, eased);
}

// Flashes the meshes of one exploded piece.
function flashPiece(id) {
  endFlash();
  const materials = [];
  robot.traverse((node) => {
    if (node.isMesh && node.userData.piece === id && node.material.emissive && !materials.some((entry) => entry.material === node.material)) {
      materials.push({ material: node.material, emissive: node.material.emissive.clone() });
    }
  });
  if (materials.length) flash = { materials, start: performance.now() };
}

let brainState = 'off';

function setSpin(on) {
  spin = Boolean(on);
  controls.autoRotate = spin;
}

function setBrain(state) {
  brainState = state;
  const visible = paintMode === 'off' && !explode.on && state !== 'hidden';
  brain.group.visible = visible && Boolean(robot);
  brain.beam.visible = visible;
  // Drawing storms like thinking, but the picture is the only bubble then.
  brain.setState(state === 'drawing' ? 'thinking' : state === 'hidden' ? 'off' : state);
  if (state === 'drawing' || state === 'hidden') {
    bubble.hide();
    post('thought:done');
  }
  bubble.setThinking(state === 'thinking' && !explode.on);
}

function showThought(text, holdMs) {
  if (text && (explode.on || brainState === 'drawing')) post('thought:done');
  else if (text) bubble.show(text, holdMs);
  else bubble.hide();
}

const gimbalState = { pan: null, tilt: null, panAngle: 90, tiltAngle: 90 };
function setGimbal(pan, tilt) {
  if (typeof pan === 'number' && pan >= 0) gimbalState.panAngle = Math.max(0, Math.min(180, pan));
  if (typeof tilt === 'number' && tilt >= 0) gimbalState.tiltAngle = Math.max(0, Math.min(180, tilt));
  if (gimbalState.pan) gimbalState.pan.rotation.y = ((gimbalState.panAngle - 90) * Math.PI) / 180;
  if (gimbalState.tilt) gimbalState.tilt.rotation.x = ((gimbalState.tiltAngle - 90) * Math.PI) / 180;
}

window.sesame = {
  setJointAngles, setServoStates, setActive, setFace, setBrain, showThought,
  setUrge: brain.setUrge, setPaint, setPaintMode, flashPart, selectDecal, setHome, setExplode, setSpin,
  setGimbal,
};

new GLTFLoader().load('sesame_robot_gimbal.glb', (gltf) => {
  const model = gltf.scene;
  model.traverse((node) => {
    if (node.isMesh) {
      if (node.geometry && !node.geometry.attributes.normal) {
        node.geometry.computeVertexNormals();
      }
      node.castShadow = true;
      node.receiveShadow = true;
    }
    const data = node.userData || {};
    if (data.sesame_joint) {
      const axis = Array.isArray(data.sesame_axis)
        ? new Vector3(data.sesame_axis[0], data.sesame_axis[1], data.sesame_axis[2]).normalize()
        : JOINT_AXIS;
      joints[data.sesame_joint] = {
        node,
        base: node.quaternion.clone(),
        axis,
        sign: data.sesame_sign,
        stand: data.sesame_stand,
        current: data.sesame_stand,
        target: data.sesame_stand,
      };
    }
    if (data.gimbal_axis === 'pan') gimbalState.pan = node;
    if (data.gimbal_axis === 'tilt') gimbalState.tilt = node;
    if (node.isMesh && node.material && node.material.name.startsWith('Servo_')) {
      const name = node.material.name.substring(6);
      node.material = node.material.clone();
      servoMaterials[name] = {
        material: node.material,
        color: node.material.color.clone(),
        emissive: node.material.emissive.clone(),
      };
      node.userData.servo = name;
      servoMeshes.push(node);
    }
    const stl = data.source_stl || '';
    const stlPart = PART_STL.find(([pattern]) => pattern.test(stl));
    const part = node.userData.servo ? 'servo' : stlPart && stlPart[1];
    if (node.isMesh && part) {
      decalTargets[node.name] = node;
      // Printed parts share one material; each gets its own to paint.
      if (!node.userData.servo) node.material = node.material.clone();
      const { material } = node;
      node.userData.part = part;
      (paintParts[part] = paintParts[part] || []).push({
        material,
        servo: node.userData.servo,
        color: material.color.clone(),
        emissive: material.emissive.clone(),
        roughness: material.roughness,
        metalness: material.metalness,
      });
    }
  });
  let oled = null;
  model.traverse((node) => {
    if (node.isMesh && /Display_TFT_130|Display_OLED/.test(node.userData.source || '')) oled = node;
  });
  if (oled) addScreen(oled);
  buildPieces(model, new Box3().setFromObject(model));
  scene.add(model);
  robot = model;

  const box = new Box3().setFromObject(model);
  const robotSize = box.getSize(new Vector3());
  const brainSize = robotSize.y * 0.72;
  const top = box.getCenter(new Vector3());
  headAnchor.set(top.x, box.max.y, top.z);
  brain.place(headAnchor, brainSize);
  const showBrain = paintMode === 'off' && !explode.on && brainState !== 'hidden';
  brain.group.visible = showBrain;
  brain.beam.visible = showBrain;
  resize();
  const center = box.getCenter(new Vector3());
  center.y += brainSize * FRAME_LIFT;
  framing = { center, radius: robotSize.length() * FRAME_RADIUS };
  camera.position.set(0.9, 0.55, -1.1);
  frame();
  robotFraming = framing;
  robotBox = box.clone();
  setHome(houseData);

  if (pendingAngles) setJointAngles(pendingAngles.angles, pendingAngles.instant);
  setGimbal(gimbalState.panAngle, gimbalState.tiltAngle);
  setPaint(paint);
  post('ready');
}, undefined, (error) => post(`error:${error && error.message ? error.message : error}`));

// A short, still press (not an orbit drag) selects the screen or a servo.
// Nearby points are sampled too because the hip servos are partly hidden by
// the femurs. Only the robot is hit-tested: the brain's points and lines
// (raycast threshold of a whole world unit) would otherwise catch every ray.
const raycaster = new Raycaster();
let robot = null;
let press = null;
function robotHit() {
  if (!robot) return undefined;
  return raycaster.intersectObject(robot, true).find((hit) => !hit.object.userData.decal);
}
// A decal lies on its surface, so prefer it over the mesh at the same depth.
function decalHit() {
  if (!robot) return undefined;
  const hits = raycaster.intersectObject(robot, true);
  if (!hits.length) return undefined;
  const near = hits.filter((hit) => hit.distance - hits[0].distance < 1e-4);
  return near.find((hit) => hit.object.userData.decal) || near[0];
}
function round(vector) {
  return vector.toArray().map((value) => Math.round(value * 10000) / 10000);
}
function pointer(clientX, clientY) {
  const rect = renderer.domElement.getBoundingClientRect();
  return new Vector2(((clientX - rect.left) / rect.width) * 2 - 1,
    -((clientY - rect.top) / rect.height) * 2 + 1);
}
function partAt(clientX, clientY) {
  raycaster.setFromCamera(pointer(clientX, clientY), camera);
  const hit = robotHit();
  return hit ? hit.object.userData.part : undefined;
}
function screenAt(clientX, clientY) {
  raycaster.setFromCamera(pointer(clientX, clientY), camera);
  const hit = robotHit();
  return Boolean(hit && hit.object.userData.screen);
}
function servoAt(clientX, clientY) {
  for (const radius of [0, 10, 20]) {
    const steps = radius === 0 ? 1 : 8;
    for (let i = 0; i < steps; i++) {
      const angle = (i * 2 * Math.PI) / steps;
      raycaster.setFromCamera(pointer(
        clientX + radius * Math.cos(angle), clientY + radius * Math.sin(angle)), camera);
      const hit = robotHit();
      if (hit && hit.object.userData.servo) return hit.object.userData.servo;
    }
  }
  return null;
}
renderer.domElement.addEventListener('pointerdown', (event) => {
  press = { x: event.clientX, y: event.clientY, time: performance.now() };
  controls.autoRotate = false;
});
renderer.domElement.addEventListener('pointermove', (event) => {
  if (!spin || !press || Math.hypot(event.clientX - press.x, event.clientY - press.y) <= 10) return;
  spin = false;
  post('spin:off');
});
function brainAt(clientX, clientY) {
  if (!brain.group.visible) return false;
  raycaster.setFromCamera(pointer(clientX, clientY), camera);
  return raycaster.intersectObject(brain.hitTarget, false).length > 0;
}
renderer.domElement.addEventListener('pointerup', (event) => {
  const start = press;
  press = null;
  if (!start || Math.hypot(event.clientX - start.x, event.clientY - start.y) > 10) return;
  const held = performance.now() - start.time;
  if (paintMode === 'parts') {
    const part = held <= 500 && partAt(event.clientX, event.clientY);
    if (part) {
      flashPart(part);
      post(`part:${part}`);
    }
    return;
  }
  if (explode.on) {
    if (held > 500) return;
    raycaster.setFromCamera(pointer(event.clientX, event.clientY), camera);
    const id = robotHit()?.object.userData.piece;
    if (id) {
      flashPiece(id);
      post(`piece:${id}`);
    }
    return;
  }
  if (paintMode === 'decals') {
    if (held > 500) return;
    raycaster.setFromCamera(pointer(event.clientX, event.clientY), camera);
    const hit = decalHit();
    const target = hit && hit.object;
    if (target && target.userData.decal) {
      post(`decal:${target.userData.decal}`);
    } else if (target && target.userData.part && hit.face && decalTargets[target.name] === target) {
      post(`place:${JSON.stringify({
        mesh: target.name,
        p: round(target.worldToLocal(hit.point.clone())),
        n: round(hit.face.normal),
      })}`);
    } else {
      post('decal:');
    }
    return;
  }
  if (brainAt(event.clientX, event.clientY)) {
    if (held < 500) {
      brain.poke();
      post('tap:brain');
    } else {
      post('longpress:brain');
    }
    return;
  }
  if (held > 500) return;
  if (screenAt(event.clientX, event.clientY)) {
    post('tap:screen');
    return;
  }
  if (house) {
    raycaster.setFromCamera(pointer(event.clientX, event.clientY), camera);
    const bodyHit = robotHit();
    const action = house.hit(raycaster, bodyHit?.distance ?? Infinity);
    if (action) { post(`home:${action}`); return; }
  }
  const joint = servoAt(event.clientX, event.clientY);
  if (joint) post(`tap:${joint}`);
});

const clock = new Clock();
const projected = new Vector3();
function renderFrame() {
  const dt = Math.min(clock.getDelta(), 0.1);
  const step = SERVO_DEGREES_PER_SECOND * dt;
  for (const joint of Object.values(joints)) {
    if (joint.current === joint.target) continue;
    const delta = joint.target - joint.current;
    joint.current = Math.abs(delta) <= step ? joint.target : joint.current + Math.sign(delta) * step;
    applyJoint(joint);
  }
  stepFace(performance.now());
  stepFlash(performance.now());
  stepDecalSelection(performance.now());
  stepExplode(dt);
  house?.tick(dt);
  controls.update();
  brain.follow(camera);
  brain.update(dt);
  if (brain.group.visible) {
    const { clientWidth: width, clientHeight: height } = document.body;
    projected.copy(headAnchor).project(camera);
    const head = { x: (projected.x + 1) / 2 * width, y: (1 - projected.y) / 2 * height };
    brain.group.getWorldPosition(projected).project(camera);
    const brainX = (projected.x + 1) / 2 * width;
    bubble.update(head, brainX, width, performance.now());
  }
  renderer.render(scene, camera);
}
renderer.setAnimationLoop(renderFrame);
