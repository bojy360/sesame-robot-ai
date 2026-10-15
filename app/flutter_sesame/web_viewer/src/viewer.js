// Articulated Sesame robot viewer embedded in the Flutter App.
//
// Flutter -> JS:  window.sesame.setJointAngles({R1: 135, ...}, instant)
//                 window.sesame.setServoStates({R1: 'ok' | 'fault' | 'testing'})
//                 window.sesame.setFace('happy')
//                 window.sesame.setBrain('off' | 'loading' | 'idle' | 'thinking' | 'speaking')
//                 window.sesame.showThought('text', holdMs)  // null hides
//                 window.sesame.setUrge(0.4)  // urge to think, quickens idle sparks
//                 window.sesame.setPaint({top: {color: '#rrggbb', finish: 'gloss'}, ...})
//                 window.sesame.setPaintMode(true)  // taps pick parts; brain hidden
//                 window.sesame.flashPart('top')
// JS -> Flutter:  SesameViewer.postMessage('ready' | 'tap:<joint>' | 'tap:screen' |
//                                          'tap:brain' | 'longpress:brain' |
//                                          'part:<part>' (paint mode) |
//                                          'thought:done' | 'error:<text>')
//
// Joint nodes carry glTF extras from tool/export_model.py: sesame_joint,
// sesame_stand and sesame_sign. A joint at logical angle `a` is rotated about
// its local +Y (Blender's local +Z) by sign * (a - stand) degrees.
import {
  ACESFilmicToneMapping, Box3, CanvasTexture, Clock, Color, DirectionalLight,
  HemisphereLight, LinearMipmapLinearFilter, Matrix4, Mesh, MeshBasicMaterial, NearestFilter, PMREMGenerator,
  PerspectiveCamera, PlaneGeometry, Quaternion, Raycaster, Scene, SRGBColorSpace,
  Vector2, Vector3, WebGLRenderer,
} from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { createBrain } from './brain.js';
import { createBubble } from './bubble.js';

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

// Visible glass of the 0.96" SSD1306 module (the mesh whose glTF extras
// `source` names Display_OLED), in the OLED mesh's local CAD millimetres (measured from the exported model). The module is tilted: its
// outward normal points forward and up. Screen +X is the viewer's right
// (local +Y), screen +Y is up the glass.
const SCREEN = {
  right: new Vector3(0, 1, 0),
  up: new Vector3(0.342, 0, -0.9397),
  normal: new Vector3(-0.9397, 0, -0.342),
  // Glass surface plus a hair, so the panel is not z-fighting.
  depth: 20.55,
  center: [2.36, 38.2], // along right, up
  size: [21.74, 10.86], // SSD1306 0.96" active area
};
const OLED_COLOR = '#9fe8ff';

// Default framing: sphere radius as a share of the robot's bounding-box
// diagonal, and how far (in brain sizes) to lift the view for the brain.
const FRAME_RADIUS = window.__frameRadius || 0.44;
const FRAME_LIFT = window.__frameLift || 0.6;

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
let paintMode = false;
let flash = null; // {materials: [{material, emissive}], start}
let servoMeshes = [];
let pendingAngles = null;
let pendingStates = {};
let framing = null; // {center, radius} once the model is loaded
let userMovedCamera = false;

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
  joint.node.quaternion.copy(joint.base).multiply(
    new Quaternion().setFromAxisAngle(JOINT_AXIS, radians));
}

function setJointAngles(angles, instant) {
  if (!Object.keys(joints).length) {
    pendingAngles = { angles, instant };
    return;
  }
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

// --- Simulated OLED --------------------------------------------------------
// Mirrors firmware FaceController: frames loop at the face's rate; the idle
// face blinks every 2-5 s. "stand" and "default" resolve like FindFace().
const screenCanvas = document.createElement('canvas');
screenCanvas.width = 128;
screenCanvas.height = 64;
const screenContext = screenCanvas.getContext('2d');
const screenTexture = new CanvasTexture(screenCanvas);
screenTexture.colorSpace = SRGBColorSpace;
// Crisp pixels up close; mipmaps keep 1-pixel strokes visible when the
// model is small on a phone.
screenTexture.magFilter = NearestFilter;
screenTexture.minFilter = LinearMipmapLinearFilter;
screenTexture.anisotropy = 4;
let faceBitmaps = null; // name -> {fps, frames: [ImageData]}
const faceState = { requested: 'idle', face: null, frame: 0, nextFrame: 0, nextBlink: 0, blinking: false };

function decodeFaces(data) {
  screenCanvas.width = data.width;
  screenCanvas.height = data.height;
  const color = new Color(OLED_COLOR);
  const on = [color.r * 255, color.g * 255, color.b * 255];
  const faces = {};
  for (const [name, face] of Object.entries(data.faces)) {
    faces[name] = {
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

function setFace(name) {
  faceState.requested = name || 'idle';
  if (!faceBitmaps) return;
  const now = performance.now();
  faceState.blinking = false;
  faceState.nextBlink = now + 2000 + Math.random() * 3000;
  showFace(findFace(faceState.requested) || findFace('rest') || 'idle', now);
}

function stepFace(now) {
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
    // Unlit and not tone mapped: an OLED emits its own light.
    new MeshBasicMaterial({ map: screenTexture, toneMapped: false }));
  const { right, up, normal } = SCREEN;
  panel.quaternion.setFromRotationMatrix(new Matrix4().makeBasis(right, up, normal));
  panel.position.copy(normal).multiplyScalar(SCREEN.depth)
    .addScaledVector(right, SCREEN.center[0])
    .addScaledVector(up, SCREEN.center[1]);
  panel.userData.screen = true;
  oled.userData.screen = true;
  oled.add(panel);
}

fetch('faces.json')
  .then((response) => response.json())
  .then((data) => {
    faceBitmaps = decodeFaces(data);
    setFace(faceState.requested);
  })
  .catch((error) => post(`error:faces ${error && error.message ? error.message : error}`));

// --- Paint ------------------------------------------------------------------
function setPaint(scheme) {
  endFlash();
  paint = scheme || {};
  for (const [part, entries] of Object.entries(paintParts)) {
    const spec = paint[part];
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
}

function setPaintMode(on) {
  paintMode = Boolean(on);
  brain.group.visible = !paintMode && Boolean(robot);
  brain.beam.visible = !paintMode;
  if (paintMode) bubble.hide();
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

function setBrain(state) {
  brain.setState(state);
  bubble.setThinking(state === 'thinking');
}

function showThought(text, holdMs) {
  if (text) bubble.show(text, holdMs);
  else bubble.hide();
}

window.sesame = {
  setJointAngles, setServoStates, setActive, setFace, setBrain, showThought,
  setUrge: brain.setUrge, setPaint, setPaintMode, flashPart,
};

new GLTFLoader().load('sesame_robot.glb', (gltf) => {
  const model = gltf.scene;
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
    if (node.isMesh && /Display_OLED/.test(node.userData.source || '')) oled = node;
  });
  if (oled) addScreen(oled);
  scene.add(model);
  robot = model;

  // Frame the robot from the front-right, slightly above. Blender +Y (the
  // robot's front) is glTF -Z; the right side is +X.
  // The rest pose spreads the legs, so frame a sphere around the whole reach.
  const box = new Box3().setFromObject(model);
  // Brain above the body, sized to the robot's height; the bubble hangs
  // off the top of the head (above the OLED).
  const robotSize = box.getSize(new Vector3());
  const brainSize = robotSize.y * 0.85;
  const top = box.getCenter(new Vector3());
  headAnchor.set(top.x, box.max.y, top.z);
  if (oled) {
    const screen = oled.getWorldPosition(new Vector3());
    headAnchor.set(screen.x, box.max.y, screen.z);
  }
  brain.place(headAnchor, brainSize);
  brain.group.visible = !paintMode;
  // Frame the robot close, lifted a little so the brain (which stays at
  // the viewer's upper left) fits above it. The legs may touch the edges
  // at some orbit angles; filling the screen matters more.
  resize();
  const center = box.getCenter(new Vector3());
  center.y += brainSize * FRAME_LIFT;
  framing = { center, radius: robotSize.length() * FRAME_RADIUS };
  camera.position.set(0.9, 0.55, -1.1);
  frame();

  if (pendingAngles) setJointAngles(pendingAngles.angles, pendingAngles.instant);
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
  return robot ? raycaster.intersectObject(robot, true)[0] : undefined;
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
  if (paintMode) {
    const part = held <= 500 && partAt(event.clientX, event.clientY);
    if (part) {
      flashPart(part);
      post(`part:${part}`);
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
