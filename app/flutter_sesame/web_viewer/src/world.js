// Robot-vision world viewer embedded in the Flutter App (VisionWorldView).
//
// The App streams over ws://<host>/ws:
//   text   {type: 'state', pose, intrinsics, size, markerSize, map?, objects, body?}
//          (body: world-from-robot-body when an overhead camera tracks the
//          robot's back marker; body +Y is the robot's front)
//          {type: 'reset'} | {type: 'view', mode: 'orbit' | 'firstPerson'}
//   binary first byte 1: new point-cloud points, 16 bytes each: float32 x, y, z, then r, g, b, 255
//          first byte 3: replace the whole point cloud (same layout as type 1).
//          first byte 2: key-frame surface: uint32 header length, JSON header
//                        {pose, intrinsics, width, height, step, columns, rows, depthBytes},
//                        float32 depth grid (0 = none), JPEG of the frame
// and the viewer sends 'ready' once connected (the App then replays the world).
//
// World coordinates are the first marker's: metres, z up, the table at z = 0.
// Poses are row-major 4x4 world-from-X; the camera pose uses OpenCV axes
// (+X right, +Y down, +Z forward).
import {
  AxesHelper, Box3, BoxGeometry, BufferAttribute, BufferGeometry, CanvasTexture,
  DirectionalLight, DoubleSide, Texture, EdgesGeometry, GridHelper, Group, HemisphereLight, Line,
  LineBasicMaterial, LineDashedMaterial, LineSegments, Matrix4, Mesh,
  MeshBasicMaterial, PerspectiveCamera, PlaneGeometry, Points, PointsMaterial,
  Quaternion, RingGeometry, Scene, Sprite, SpriteMaterial, SRGBColorSpace, Vector3,
  WebGLRenderer,
} from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { captureScan } from './scan_capture.js';

const MAX_POINTS = 1500000;
const MAX_TRAIL = 4000;
const ACCENT = 0xf28c28;
const EYE = 0x5ad8ff;
const LOST = 0xff5a5a;

const renderer = new WebGLRenderer({ antialias: true, alpha: true });
renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
renderer.outputColorSpace = SRGBColorSpace;
document.body.appendChild(renderer.domElement);

const scene = new Scene();
scene.add(new HemisphereLight(0xffffff, 0x334455, 1.2));
const sun = new DirectionalLight(0xffffff, 1.4);
sun.position.set(0.4, 1, 0.3);
scene.add(sun);

// Everything below lives in world coordinates (z up) inside this group.
const world = new Group();
world.rotation.x = -Math.PI / 2;
scene.add(world);

// Table grid (the scene's XZ plane is the world's z = 0).
const grid = new GridHelper(2, 40, 0x2b6f86, 0x1b3440);
scene.add(grid);
world.add(new AxesHelper(0.04));

// --- Cameras ---------------------------------------------------------------
const orbitCamera = new PerspectiveCamera(50, 1, 0.005, 20);
orbitCamera.position.set(0.35, 0.45, 0.55);
const controls = new OrbitControls(orbitCamera, renderer.domElement);
controls.target.set(0, 0.02, 0);
controls.enableDamping = true;
controls.minDistance = 0.08;
controls.maxDistance = 4;

// The camera rig follows the tracked pose (OpenCV camera axes).
const rig = new Group();
world.add(rig);
// three.js cameras look down -Z with +Y up; OpenCV cameras down +Z with -Y up.
const eyeCamera = new PerspectiveCamera(60, 1, 0.01, 20);
eyeCamera.rotation.x = Math.PI;
rig.add(eyeCamera);

let mode = 'orbit';
let intrinsics = null; // {fx, fy, cx, cy, width, height}

// --- Camera frustum ("the robot's eye") ------------------------------------
const frustumMaterial = new LineBasicMaterial({ color: EYE });
const frustum = new LineSegments(new BufferGeometry(), frustumMaterial);
rig.add(frustum);

function buildFrustum() {
  const { fx, fy, cx, cy, width, height } = intrinsics;
  const d = 0.06;
  const corner = (u, v) => new Vector3(((u - cx) / fx) * d, ((v - cy) / fy) * d, d);
  const tl = corner(0, 0);
  const tr = corner(width, 0);
  const br = corner(width, height);
  const bl = corner(0, height);
  const o = new Vector3();
  // Small triangle above the top edge marks "up" in the image.
  const up = corner(width / 2, -height * 0.18);
  const points = [o, tl, o, tr, o, br, o, bl, tl, tr, tr, br, br, bl, bl, tl,
    corner(width * 0.35, 0), up, up, corner(width * 0.65, 0)];
  frustum.geometry.dispose();
  frustum.geometry = new BufferGeometry().setFromPoints(points);
}

// --- Robot standing on the table under the camera ---------------------------
const robotBase = new Group(); // at the camera's footprint, yawed to its heading
const robotModel = new Group(); // glTF y-up/front -Z -> world z-up/front +Y
robotModel.rotation.x = Math.PI / 2;
robotBase.add(robotModel);
robotBase.visible = false;
world.add(robotBase);
let robotHeadHeight = 0.08;

new GLTFLoader().load('sesame_robot.glb', (gltf) => {
  // Feet on the table, centred on the footprint.
  const model = gltf.scene;
  const bounds = new Box3().setFromObject(model);
  const center = bounds.getCenter(new Vector3());
  model.position.set(-center.x, -bounds.min.y, -center.z);
  robotHeadHeight = bounds.max.y - bounds.min.y;
  robotModel.add(model);
}, undefined, () => {});

// Sight line from the robot's head to the camera.
const sightMaterial = new LineDashedMaterial({ color: EYE, dashSize: 0.01, gapSize: 0.008 });
const sight = new Line(new BufferGeometry().setFromPoints([new Vector3(), new Vector3()]), sightMaterial);
sight.visible = false;
world.add(sight);

// Footprint ring under the camera.
const ring = new Mesh(new RingGeometry(0.012, 0.016, 32),
  new MeshBasicMaterial({ color: EYE, transparent: true, opacity: 0.7 }));
ring.position.z = 0.0008;
ring.visible = false;
world.add(ring);

// --- Trail -----------------------------------------------------------------
const trailPositions = new Float32Array(MAX_TRAIL * 3);
const trailGeometry = new BufferGeometry();
trailGeometry.setAttribute('position', new BufferAttribute(trailPositions, 3));
trailGeometry.setDrawRange(0, 0);
const trail = new Line(trailGeometry, new LineBasicMaterial({ color: EYE, transparent: true, opacity: 0.45 }));
trail.frustumCulled = false;
world.add(trail);
let trailCount = 0;
const lastTrail = new Vector3(Infinity, 0, 0);

function addTrail(p) {
  if (p.distanceTo(lastTrail) < 0.01) return;
  lastTrail.copy(p);
  if (trailCount >= MAX_TRAIL) {
    trailPositions.copyWithin(0, 3);
    trailCount = MAX_TRAIL - 1;
  }
  trailPositions.set([p.x, p.y, p.z], trailCount * 3);
  trailCount++;
  trailGeometry.setDrawRange(0, trailCount);
  trailGeometry.attributes.position.needsUpdate = true;
}

// --- Point cloud -----------------------------------------------------------
const pointPositions = new Float32Array(MAX_POINTS * 3);
const pointColors = new Uint8Array(MAX_POINTS * 3);
const pointGeometry = new BufferGeometry();
pointGeometry.setAttribute('position', new BufferAttribute(pointPositions, 3));
pointGeometry.setAttribute('color', new BufferAttribute(pointColors, 3, true));
pointGeometry.setDrawRange(0, 0);
// Round dots instead of squares.
function dotTexture() {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 32;
  const g = canvas.getContext('2d');
  g.fillStyle = '#fff';
  g.beginPath();
  g.arc(16, 16, 15, 0, Math.PI * 2);
  g.fill();
  return new CanvasTexture(canvas);
}
const POINT_SIZE = 0.006;
const pointMaterial = new PointsMaterial({
  size: POINT_SIZE, vertexColors: true, sizeAttenuation: true, map: dotTexture(), alphaTest: 0.5,
});
const cloud = new Points(pointGeometry, pointMaterial);
cloud.frustumCulled = false;
world.add(cloud);
let pointCount = 0;

function addPoints(buffer) {
  const view = new DataView(buffer, 1);
  const count = Math.min(Math.floor(view.byteLength / 16), MAX_POINTS - pointCount);
  if (count <= 0) return;
  const start = pointCount;
  for (let i = 0; i < count; i++) {
    const o = i * 16;
    const j = (start + i) * 3;
    pointPositions[j] = view.getFloat32(o, true);
    pointPositions[j + 1] = view.getFloat32(o + 4, true);
    pointPositions[j + 2] = view.getFloat32(o + 8, true);
    pointColors[j] = view.getUint8(o + 12);
    pointColors[j + 1] = view.getUint8(o + 13);
    pointColors[j + 2] = view.getUint8(o + 14);
  }
  pointCount += count;
  const position = pointGeometry.attributes.position;
  const color = pointGeometry.attributes.color;
  position.clearUpdateRanges();
  color.clearUpdateRanges();
  position.addUpdateRange(start * 3, count * 3);
  color.addUpdateRange(start * 3, count * 3);
  position.needsUpdate = true;
  color.needsUpdate = true;
  pointGeometry.setDrawRange(0, pointCount);
}

// --- Key-frame surfaces ------------------------------------------------------
// Each key frame's depth as a mesh textured with the camera image, so what
// the camera saw stays recognisable; the newest MAX_SURFACES are kept.
const MAX_SURFACES = 40;
const surfaces = []; // Groups placed at their key frame's pose, oldest first.
let surfaceToken = 0; // Bumped by reset, so surfaces decoding meanwhile are dropped.
// Neighbouring grid depths further apart than this ratio are not connected.
const TEAR_RATIO = 1.08;

async function setSurface(buffer) {
  const view = new DataView(buffer);
  const headerLength = view.getUint32(1, true);
  const header = JSON.parse(new TextDecoder().decode(new Uint8Array(buffer, 5, headerLength)));
  const depthStart = 5 + headerLength;
  const depth = new Float32Array(buffer.slice(depthStart, depthStart + header.depthBytes));
  const jpeg = new Blob([new Uint8Array(buffer, depthStart + header.depthBytes)], { type: 'image/jpeg' });
  const token = surfaceToken;
  const image = await createImageBitmap(jpeg, { imageOrientation: 'flipY' });
  if (token !== surfaceToken) return; // A reset arrived meanwhile.

  const { columns, rows, step, width, height } = header;
  const [fx, fy, cx, cy] = header.intrinsics;
  const positions = new Float32Array(columns * rows * 3);
  const uvs = new Float32Array(columns * rows * 2);
  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < columns; c++) {
      const i = r * columns + c;
      const u = c * step;
      const v = r * step;
      const z = depth[i];
      positions[i * 3] = ((u - cx) / fx) * z;
      positions[i * 3 + 1] = ((v - cy) / fy) * z;
      positions[i * 3 + 2] = z;
      uvs[i * 2] = (u + 0.5) / width;
      uvs[i * 2 + 1] = 1 - (v + 0.5) / height;
    }
  }
  const indices = [];
  const connected = (a, b) => {
    const za = depth[a];
    const zb = depth[b];
    return za > 0 && zb > 0 && Math.max(za, zb) / Math.min(za, zb) < TEAR_RATIO;
  };
  for (let r = 0; r + 1 < rows; r++) {
    for (let c = 0; c + 1 < columns; c++) {
      const a = r * columns + c;
      const b = a + 1;
      const d = a + columns;
      const e = d + 1;
      if (connected(a, b) && connected(a, d) && connected(b, d)) indices.push(a, d, b);
      if (connected(b, e) && connected(d, e) && connected(b, d)) indices.push(b, d, e);
    }
  }
  const geometry = new BufferGeometry();
  geometry.setAttribute('position', new BufferAttribute(positions, 3));
  geometry.setAttribute('uv', new BufferAttribute(uvs, 2));
  geometry.setIndex(indices);
  const texture = new Texture(image);
  texture.flipY = false; // Already flipped while decoding.
  texture.colorSpace = SRGBColorSpace;
  texture.needsUpdate = true;
  const material = new MeshBasicMaterial({ map: texture, side: DoubleSide });
  const mesh = new Mesh(geometry, material);
  mesh.frustumCulled = false;
  const group = new Group();
  group.matrixAutoUpdate = false;
  group.matrix.set(...header.pose);
  group.add(mesh);
  world.add(group);
  surfaces.push(group);
  while (surfaces.length > MAX_SURFACES) disposeSurface(surfaces.shift());
}

function disposeSurface(group) {
  world.remove(group);
  const mesh = group.children[0];
  mesh.geometry.dispose();
  mesh.material.map.dispose();
  mesh.material.dispose();
}

function clearSurfaces() {
  for (const group of surfaces) disposeSurface(group);
  surfaces.length = 0;
}

// --- Markers ---------------------------------------------------------------
const markers = new Map(); // id -> Mesh
let markerSize = 0.05;

function markerTexture(id) {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 128;
  const g = canvas.getContext('2d');
  g.fillStyle = '#111';
  g.fillRect(0, 0, 128, 128);
  g.strokeStyle = '#5ad8ff';
  g.lineWidth = 6;
  g.strokeRect(3, 3, 122, 122);
  g.fillStyle = '#fff';
  g.font = 'bold 44px sans-serif';
  g.textAlign = 'center';
  g.textBaseline = 'middle';
  g.fillText(String(id), 64, 68);
  const texture = new CanvasTexture(canvas);
  texture.colorSpace = SRGBColorSpace;
  return texture;
}

function setMap(map) {
  const seen = new Set();
  for (const { id, pose } of map) {
    seen.add(id);
    let mesh = markers.get(id);
    if (!mesh) {
      mesh = new Mesh(new PlaneGeometry(1, 1), new MeshBasicMaterial({ map: markerTexture(id) }));
      mesh.matrixAutoUpdate = false;
      markers.set(id, mesh);
      world.add(mesh);
    }
    mesh.matrix.set(...pose).multiply(
      new Matrix4().makeTranslation(0, 0, 0.0005).scale(new Vector3(markerSize, markerSize, 1)));
  }
  for (const [id, mesh] of markers) {
    if (seen.has(id)) continue;
    world.remove(mesh);
    markers.delete(id);
  }
}

// --- Objects ---------------------------------------------------------------
const objects = new Map(); // id -> {group, label}
const boxEdges = new EdgesGeometry(new BoxGeometry(1, 1, 1));

function labelSprite(text) {
  const canvas = document.createElement('canvas');
  const g = canvas.getContext('2d');
  const font = 'bold 40px sans-serif';
  g.font = font;
  const width = Math.ceil(g.measureText(text).width) + 36;
  canvas.width = width;
  canvas.height = 64;
  g.font = font;
  g.fillStyle = 'rgba(242, 140, 40, 0.92)';
  g.beginPath();
  g.roundRect(0, 0, width, 64, 18);
  g.fill();
  g.fillStyle = '#1a1206';
  g.textAlign = 'center';
  g.textBaseline = 'middle';
  g.fillText(text, width / 2, 34);
  const texture = new CanvasTexture(canvas);
  texture.colorSpace = SRGBColorSpace;
  const sprite = new Sprite(new SpriteMaterial({ map: texture, depthTest: false }));
  sprite.scale.set(0.03 * (width / 64), 0.03, 1);
  sprite.renderOrder = 10;
  return sprite;
}

function setObjects(list) {
  const seen = new Set();
  for (const item of list) {
    seen.add(item.id);
    let entry = objects.get(item.id);
    if (!entry) {
      const box = new LineSegments(boxEdges, new LineBasicMaterial({ color: ACCENT }));
      const label = labelSprite(item.label);
      const group = new Group();
      group.add(box, label);
      world.add(group);
      entry = { group, box, label };
      objects.set(item.id, entry);
    }
    const [x, y] = item.position;
    const [w, d, h] = item.size;
    entry.group.position.set(x, y, 0);
    entry.box.scale.set(w, d, h);
    entry.box.position.set(0, 0, h / 2);
    entry.label.position.set(0, 0, h + 0.025);
  }
  for (const [id, entry] of objects) {
    if (seen.has(id)) continue;
    world.remove(entry.group);
    entry.label.material.map.dispose();
    objects.delete(id);
  }
}

// --- Pose ------------------------------------------------------------------
const targetPosition = new Vector3();
const targetQuaternion = new Quaternion();
let hasPose = false;
let tracking = false;
// Tracked robot body: position on the table and heading, when known.
const bodyTarget = { x: 0, y: 0, yaw: 0 };
let hasBody = false;

function setBody(body) {
  if (!body) return;
  bodyTarget.x = body[3];
  bodyTarget.y = body[7];
  bodyTarget.yaw = Math.atan2(body[5], body[1]) - Math.PI / 2;
  if (!hasBody) {
    robotBase.position.set(bodyTarget.x, bodyTarget.y, 0);
    robotBase.rotation.z = bodyTarget.yaw;
    hasBody = true;
  }
}

function setPose(pose) {
  tracking = Boolean(pose);
  frustumMaterial.color.set(tracking ? EYE : LOST);
  if (!pose) return;
  const m = new Matrix4().set(...pose);
  const scale = new Vector3();
  m.decompose(targetPosition, targetQuaternion, scale);
  if (!hasPose) {
    rig.position.copy(targetPosition);
    rig.quaternion.copy(targetQuaternion);
    hasPose = true;
  }
  addTrail(targetPosition);
}

function updateRobot() {
  const visible = hasPose && mode === 'orbit';
  robotBase.visible = visible;
  sight.visible = visible;
  ring.visible = hasPose;
  frustum.visible = hasPose && mode === 'orbit';
  if (!hasPose) return;
  if (hasBody) {
    // Where the overhead camera sees it.
    robotBase.position.x += (bodyTarget.x - robotBase.position.x) * 0.35;
    robotBase.position.y += (bodyTarget.y - robotBase.position.y) * 0.35;
    let turn = bodyTarget.yaw - robotBase.rotation.z;
    turn = Math.atan2(Math.sin(turn), Math.cos(turn));
    robotBase.rotation.z += turn * 0.35;
  } else {
    // Stand under the camera, facing where it looks (projected on the table).
    const forward = new Vector3(0, 0, 1).applyQuaternion(rig.quaternion);
    robotBase.position.set(rig.position.x, rig.position.y, 0);
    if (Math.hypot(forward.x, forward.y) > 1e-3) {
      robotBase.rotation.z = Math.atan2(forward.y, forward.x) - Math.PI / 2;
    }
  }
  ring.position.x = rig.position.x;
  ring.position.y = rig.position.y;
  const head = new Vector3(rig.position.x, rig.position.y, Math.min(robotHeadHeight, rig.position.z));
  sight.geometry.setFromPoints([head, rig.position.clone()]);
  sight.computeLineDistances();
}

function applyIntrinsics(values, size) {
  if (!values || !size) return;
  const [fx, fy, cx, cy] = values;
  const [width, height] = size;
  const changed = !intrinsics || intrinsics.fx !== fx || intrinsics.width !== width;
  intrinsics = { fx, fy, cx, cy, width, height };
  if (changed) {
    buildFrustum();
    resize();
  }
}

function reset() {
  pointCount = 0;
  pointGeometry.setDrawRange(0, 0);
  trailCount = 0;
  trailGeometry.setDrawRange(0, 0);
  lastTrail.set(Infinity, 0, 0);
  hasPose = false;
  hasBody = false;
  surfaceToken++;
  clearSurfaces();
  setMap([]);
  setObjects([]);
}

function setMode(next) {
  mode = next === 'firstPerson' ? 'firstPerson' : 'orbit';
  pointMaterial.size = mode === 'firstPerson' ? POINT_SIZE * 1.5 : POINT_SIZE;
  resize();
}

// --- Messages --------------------------------------------------------------
// Frame only occupied points, rather than the unused capacity of the buffer.
function fitPoints() {
  if (!pointCount) return;
  const min = [Infinity, Infinity, Infinity], max = [-Infinity, -Infinity, -Infinity];
  for (let i = 0; i < pointCount; i++) {
    const p = [pointPositions[i * 3], pointPositions[i * 3 + 2], -pointPositions[i * 3 + 1]];
    for (let a = 0; a < 3; a++) { min[a] = Math.min(min[a], p[a]); max[a] = Math.max(max[a], p[a]); }
  }
  const radius = Math.max(0.05, Math.hypot(...max.map((v, a) => v - min[a])) / 2);
  const halfFov = Math.atan(Math.tan(orbitCamera.fov * Math.PI / 360) * Math.min(1, orbitCamera.aspect));
  const distance = radius / Math.sin(halfFov) * 1.15;
  controls.target.set(...min.map((v, a) => (v + max[a]) / 2));
  orbitCamera.position.copy(controls.target).add(new Vector3(0.8, 0.65, 1).normalize().multiplyScalar(distance));
  orbitCamera.far = Math.max(20, distance + radius * 4);
  orbitCamera.updateProjectionMatrix();
  controls.maxDistance = Math.max(4, distance * 3);
  controls.update();
}

function onMessage(data, socket) {
  if (data instanceof ArrayBuffer) {
    const type = new Uint8Array(data, 0, 1)[0];
    if (type === 1) addPoints(data);
    else if (type === 2) setSurface(data).catch(() => {});
    else if (type === 3) {
      pointCount = 0;
      pointGeometry.setDrawRange(0, 0);
      surfaceToken++;
      clearSurfaces();
      addPoints(data);
    }
    return;
  }
  const message = JSON.parse(data);
  switch (message.type) {
    case 'capture': {
      try {
        if (message.pointCount !== pointCount) throw new Error('scan changed');
        const views = captureScan(renderer, pointGeometry, pointCount, message.regions || []);
        socket.send(JSON.stringify({type:'capture',id:message.id,pointCount,views}));
      } catch (_) {
        socket.send(JSON.stringify({type:'capture',id:message.id,error:'capture failed'}));
      }
      break;
    }
    case 'reset':
      reset();
      break;
    case 'fit':
      setMode('orbit');
      fitPoints();
      break;
    case 'view':
      setMode(message.mode);
      break;
    case 'state':
      if (message.markerSize) markerSize = message.markerSize;
      if (message.map) setMap(message.map);
      applyIntrinsics(message.intrinsics, message.size);
      setPose(message.pose);
      setBody(message.body);
      setObjects(message.objects || []);
      break;
    default:
      break;
  }
}

function connect() {
  const socket = new WebSocket(`ws://${location.host}/ws`);
  socket.binaryType = 'arraybuffer';
  socket.onopen = () => socket.send('ready');
  socket.onmessage = (event) => onMessage(event.data, socket);
  socket.onclose = () => setTimeout(connect, 1000);
}
connect();

// --- Rendering -------------------------------------------------------------
function resize() {
  const { clientWidth: width, clientHeight: height } = document.body;
  renderer.setSize(width, height, false);
  const aspect = width / Math.max(height, 1);
  orbitCamera.aspect = aspect;
  orbitCamera.updateProjectionMatrix();
  eyeCamera.aspect = aspect;
  if (intrinsics) {
    // Cover the view with the camera image: match whichever field of view
    // is the limiting one.
    const imageAspect = intrinsics.width / intrinsics.height;
    const halfH = Math.atan(intrinsics.height / 2 / intrinsics.fy);
    const halfW = Math.atan(intrinsics.width / 2 / intrinsics.fx);
    const half = aspect > imageAspect ? Math.atan(Math.tan(halfW) / aspect) : halfH;
    eyeCamera.fov = (2 * half * 180) / Math.PI;
  }
  eyeCamera.updateProjectionMatrix();
}
window.addEventListener('resize', resize);
resize();

function renderFrame() {
  if (hasPose) {
    rig.position.lerp(targetPosition, 0.35);
    rig.quaternion.slerp(targetQuaternion, 0.35);
  }
  updateRobot();
  if (mode === 'orbit') {
    controls.update();
    renderer.render(scene, orbitCamera);
  } else {
    scene.updateMatrixWorld();
    renderer.render(scene, eyeCamera);
  }
}
renderer.setAnimationLoop(renderFrame);
