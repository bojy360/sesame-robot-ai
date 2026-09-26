// Articulated Sesame robot viewer embedded in the Flutter App.
//
// Flutter -> JS:  window.sesame.setJointAngles({R1: 135, ...}, instant)
//                 window.sesame.setServoStates({R1: 'ok' | 'fault' | 'testing'})
// JS -> Flutter:  SesameViewer.postMessage('ready' | 'tap:<joint>' | 'error:<text>')
//
// Joint nodes carry glTF extras from tool/export_model.py: sesame_joint,
// sesame_stand and sesame_sign. A joint at logical angle `a` is rotated about
// its local +Y (Blender's local +Z) by sign * (a - stand) degrees.
import {
  ACESFilmicToneMapping, Box3, Clock, Color, DirectionalLight, HemisphereLight,
  PMREMGenerator, PerspectiveCamera, Quaternion, Raycaster, Scene, SRGBColorSpace,
  Vector2, Vector3, WebGLRenderer,
} from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';

// SG90 no-load speed is about 0.1 s / 60 degrees.
const SERVO_DEGREES_PER_SECOND = 600;
const STATE_COLORS = {
  ok: new Color(0.1, 0.75, 0.25),
  fault: new Color(0.9, 0.08, 0.08),
  testing: new Color(1.0, 0.65, 0.0),
};
const JOINT_AXIS = new Vector3(0, 1, 0);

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

window.sesame = { setJointAngles, setServoStates, setActive };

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
  });
  scene.add(model);

  // Frame the robot from the front-right, slightly above. Blender +Y (the
  // robot's front) is glTF -Z; the right side is +X.
  // The rest pose spreads the legs, so frame a sphere around the whole reach.
  const box = new Box3().setFromObject(model);
  framing = {
    center: box.getCenter(new Vector3()),
    radius: box.getSize(new Vector3()).length() * 0.55,
  };
  camera.position.set(0.9, 0.55, -1.1);
  frame();

  if (pendingAngles) setJointAngles(pendingAngles.angles, pendingAngles.instant);
  setServoStates(pendingStates);
  post('ready');
}, undefined, (error) => post(`error:${error && error.message ? error.message : error}`));

// A short, still press (not an orbit drag) selects a servo. Nearby points are
// sampled too because the hip servos are partly hidden by the femurs.
const raycaster = new Raycaster();
let press = null;
function servoAt(clientX, clientY) {
  const rect = renderer.domElement.getBoundingClientRect();
  for (const radius of [0, 10, 20]) {
    const steps = radius === 0 ? 1 : 8;
    for (let i = 0; i < steps; i++) {
      const angle = (i * 2 * Math.PI) / steps;
      const x = clientX + radius * Math.cos(angle) - rect.left;
      const y = clientY + radius * Math.sin(angle) - rect.top;
      raycaster.setFromCamera(new Vector2((x / rect.width) * 2 - 1, -(y / rect.height) * 2 + 1), camera);
      const hit = raycaster.intersectObjects(scene.children, true)[0];
      if (hit && hit.object.userData.servo) return hit.object.userData.servo;
    }
  }
  return null;
}
renderer.domElement.addEventListener('pointerdown', (event) => {
  press = { x: event.clientX, y: event.clientY, time: performance.now() };
  controls.autoRotate = false;
});
renderer.domElement.addEventListener('pointerup', (event) => {
  const start = press;
  press = null;
  if (!start || performance.now() - start.time > 500 ||
      Math.hypot(event.clientX - start.x, event.clientY - start.y) > 10) return;
  const joint = servoAt(event.clientX, event.clientY);
  if (joint) post(`tap:${joint}`);
});

const clock = new Clock();
function renderFrame() {
  const step = SERVO_DEGREES_PER_SECOND * Math.min(clock.getDelta(), 0.1);
  for (const joint of Object.values(joints)) {
    if (joint.current === joint.target) continue;
    const delta = joint.target - joint.current;
    joint.current = Math.abs(delta) <= step ? joint.target : joint.current + Math.sign(delta) * step;
    applyJoint(joint);
  }
  controls.update();
  renderer.render(scene, camera);
}
renderer.setAnimationLoop(renderFrame);
