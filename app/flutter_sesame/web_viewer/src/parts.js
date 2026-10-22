// Renders thumbnails of single paintable parts (the 涂装 cart's pictures),
// each in its own paint, from the same model as viewer.js.
//
// Flutter -> JS:  window.parts.render([{id, part, color: '#rrggbb', finish: 'gloss'}])
// JS -> Flutter:  SesameParts.postMessage('ready' | 'thumb:<id>:<png data URL>' | 'error:<text>')
import {
  ACESFilmicToneMapping, Box3, DirectionalLight, HemisphereLight, Mesh, PerspectiveCamera,
  PMREMGenerator, Scene, Sphere, SRGBColorSpace, Vector3, WebGLRenderer,
} from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';

const SIZE = 256;
// One mesh stands for each part: glTF node names of the exported model.
const PART_NODES = {
  top: /^Top-Cover/,
  bottom: /^Bottom-Cover/,
  frame: /^Internal-Frame/,
  thigh: /^L1-/,
  shin: /^L3-/,
  servo: /^Servo_L1$/,
};
// Same as viewer.js.
const FINISHES = {
  matte: { roughness: 0.85, metalness: 0, glow: 0 },
  gloss: { roughness: 0.18, metalness: 0, glow: 0 },
  metal: { roughness: 0.32, metalness: 0.9, glow: 0 },
  glow: { roughness: 0.5, metalness: 0, glow: 0.55 },
};

function post(message) {
  if (window.SesameParts) window.SesameParts.postMessage(message);
}

const renderer = new WebGLRenderer({ antialias: true, alpha: true, preserveDrawingBuffer: true });
renderer.setPixelRatio(1);
renderer.setSize(SIZE, SIZE, false);
renderer.outputColorSpace = SRGBColorSpace;
renderer.toneMapping = ACESFilmicToneMapping;
renderer.toneMappingExposure = 0.9;

const scene = new Scene();
scene.environment = new PMREMGenerator(renderer).fromScene(new RoomEnvironment(), 0.04).texture;
scene.add(new HemisphereLight(0xffffff, 0x444444, 0.6));
const sun = new DirectionalLight(0xffffff, 1.2);
sun.position.set(0.3, 0.6, 0.4);
scene.add(sun);
const camera = new PerspectiveCamera(30, 1, 0.001, 10);
// Front-right and above, like the home page's view.
const VIEW = new Vector3(1, 0.9, -1.4).normalize();

const meshes = {};
let queue = [];

function render(items) {
  if (!Array.isArray(items)) return;
  queue.push(...items);
  if (Object.keys(meshes).length) drain();
}

function drain() {
  for (const { id, part, color, finish } of queue.splice(0)) {
    const source = meshes[part];
    if (!source) {
      post(`error:no part ${part}`);
      continue;
    }
    const spec = FINISHES[finish] || FINISHES.matte;
    const material = source.material.clone();
    material.color.set(color);
    material.roughness = spec.roughness;
    material.metalness = spec.metalness;
    material.emissive.copy(material.color).multiplyScalar(spec.glow);
    const mesh = new Mesh(source.geometry, material);
    mesh.applyMatrix4(source.matrixWorld);
    scene.add(mesh);
    const sphere = new Box3().setFromObject(mesh).getBoundingSphere(new Sphere());
    const distance = (sphere.radius / Math.sin((camera.fov * Math.PI) / 360)) * 1.02;
    camera.position.copy(sphere.center).addScaledVector(VIEW, distance);
    camera.lookAt(sphere.center);
    camera.near = distance / 100;
    camera.far = distance * 3;
    camera.updateProjectionMatrix();
    renderer.render(scene, camera);
    post(`thumb:${id}:${renderer.domElement.toDataURL('image/png')}`);
    scene.remove(mesh);
    material.dispose();
  }
}

new GLTFLoader().load(
  'sesame_robot.glb',
  (gltf) => {
    gltf.scene.updateMatrixWorld(true);
    gltf.scene.traverse((node) => {
      if (!node.isMesh) return;
      for (const [part, pattern] of Object.entries(PART_NODES)) {
        if (!meshes[part] && pattern.test(node.name)) meshes[part] = node;
      }
    });
    post('ready');
    drain();
  },
  undefined,
  (error) => post(`error:${error && error.message ? error.message : error}`),
);

window.parts = { render };
