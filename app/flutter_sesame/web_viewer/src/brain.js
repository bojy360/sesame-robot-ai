// Procedural "neuron" brain that floats above the robot. Nodes on two
// hemispheres (plus a cerebellum) are wired to their nearest neighbours;
// sparks run random walks along the wires, lighting nodes and wires as they
// pass. The spark rate and colours follow the brain's state:
//
//   off       model not loaded: dim, no sparks
//   loading   model loading: slow breathing, a few sparks
//   idle      awake between thoughts; sparks quicken as the urge to think
//             (setUrge, 0–1+) builds up towards the next thought
//   thinking  a thought is being generated: storm of sparks, plus signals
//             streaming up from the robot's head
//   speaking  a thought bubble is showing
import {
  AdditiveBlending, BufferAttribute, BufferGeometry, Color, DoubleSide, Group,
  LineBasicMaterial, LinearSRGBColorSpace, LineSegments, Mesh, MeshBasicMaterial, Points,
  ShaderMaterial, SphereGeometry, Vector3,
} from 'three';

const STATES = {
  off: { base: 0.25, wire: 0.08, shell: 0.35, rate: 0, speed: 3, color: 0x7d8a98, hot: 0xb8c6d4 },
  loading: { base: 0.45, wire: 0.14, shell: 0.6, rate: 1.5, speed: 3, color: 0x3fa9ff, hot: 0xbfe6ff },
  idle: { base: 0.6, wire: 0.16, shell: 0.7, rate: 1.5, speed: 4, color: 0x3fc0ff, hot: 0xd4f3ff },
  thinking: { base: 0.85, wire: 0.24, shell: 1.1, rate: 24, speed: 7, color: 0x8f7bff, hot: 0xffffff },
  speaking: { base: 0.7, wire: 0.2, shell: 0.9, rate: 5, speed: 5, color: 0x45d3ff, hot: 0xfff2c8 },
};

const MAX_SPARKS = 90;
const TRAIL = 4;
const BEAM = 14;

// Brain proportions in local units (the group is scaled to fit the robot).
const RADII = new Vector3(0.46, 0.4, 0.6);
const GAP = 0.035;

function folds(x, y, z) {
  return Math.sin(x * 9.1 + Math.sin(y * 6.3) * 1.7) *
    Math.sin(y * 8.3 + Math.sin(z * 5.1) * 1.9) *
    Math.sin(z * 7.7 + Math.sin(x * 4.9) * 1.3);
}

// Unit direction on one hemisphere -> point on the folded brain surface.
function surface(dir, side, out) {
  const bump = 1 + 0.07 * folds(dir.x, dir.y, dir.z);
  let y = dir.y * RADII.y * bump;
  if (y < -0.18) y = -0.18 + (y + 0.18) * 0.45; // flatter underside
  return out.set(side * (Math.abs(dir.x) * RADII.x * bump + GAP), y, dir.z * RADII.z * bump);
}

function randomDirection(out) {
  const u = Math.random() * 2 - 1;
  const phi = Math.random() * Math.PI * 2;
  const s = Math.sqrt(1 - u * u);
  return out.set(s * Math.cos(phi), u, s * Math.sin(phi));
}

function buildNodes() {
  const nodes = [];
  const dir = new Vector3();
  for (let i = 0; i < 640; i++) {
    const side = i % 2 ? 1 : -1;
    randomDirection(dir);
    nodes.push(surface(dir, side, new Vector3()));
  }
  // Inner neurons give the network depth.
  for (let i = 0; i < 140; i++) {
    const side = i % 2 ? 1 : -1;
    randomDirection(dir);
    nodes.push(surface(dir, side, new Vector3()).multiplyScalar(0.35 + Math.random() * 0.45));
  }
  // Cerebellum, low at the back (+Z is the robot's back).
  for (let i = 0; i < 90; i++) {
    randomDirection(dir);
    nodes.push(new Vector3(dir.x * 0.26, -0.24 + dir.y * 0.12, 0.42 + dir.z * 0.16));
  }
  return nodes;
}

// Each node wired to its nearest neighbours (no duplicate edges).
function buildEdges(nodes, k) {
  const edges = [];
  const seen = new Set();
  const neighbours = nodes.map(() => []);
  for (let i = 0; i < nodes.length; i++) {
    const nearest = [];
    for (let j = 0; j < nodes.length; j++) {
      if (i === j) continue;
      const d = nodes[i].distanceToSquared(nodes[j]);
      if (nearest.length < k) {
        nearest.push([d, j]);
        nearest.sort((a, b) => a[0] - b[0]);
      } else if (d < nearest[k - 1][0]) {
        nearest[k - 1] = [d, j];
        nearest.sort((a, b) => a[0] - b[0]);
      }
    }
    for (const [, j] of nearest) {
      const key = i < j ? `${i}:${j}` : `${j}:${i}`;
      if (seen.has(key)) continue;
      seen.add(key);
      const e = edges.length;
      edges.push([i, j]);
      neighbours[i].push([j, e]);
      neighbours[j].push([i, e]);
    }
  }
  return { edges, neighbours };
}

const pointVertex = `
  attribute float glow;
  attribute float seed;
  uniform float uSize;
  uniform float uScale;
  uniform float uBase;
  uniform float uTime;
  uniform vec3 uColor;
  uniform vec3 uHot;
  varying float vI;
  varying vec3 vC;
  void main() {
    vec4 mv = modelViewMatrix * vec4(position, 1.0);
    float twinkle = 0.7 + 0.3 * sin(uTime * 1.9 + seed * 6.2831);
    vI = uBase * twinkle + glow;
    vC = mix(uColor, uHot, clamp(glow, 0.0, 1.0));
    gl_PointSize = uSize * uScale * (0.7 + glow * 1.6) / -mv.z;
    gl_Position = projectionMatrix * mv;
  }`;

const sparkVertex = `
  attribute float alpha;
  uniform float uSize;
  uniform float uScale;
  varying float vA;
  void main() {
    vec4 mv = modelViewMatrix * vec4(position, 1.0);
    vA = alpha;
    gl_PointSize = uSize * uScale * (0.35 + alpha) / -mv.z;
    gl_Position = projectionMatrix * mv;
  }`;

const glowFragment = `
  varying float vI;
  varying vec3 vC;
  void main() {
    float d = length(gl_PointCoord - 0.5);
    float a = smoothstep(0.5, 0.0, d);
    a *= a;
    gl_FragColor = vec4(vC * vI * a, a * min(vI, 1.0));
  }`;

const sparkFragment = `
  uniform vec3 uColor;
  varying float vA;
  void main() {
    float d = length(gl_PointCoord - 0.5);
    float core = smoothstep(0.18, 0.0, d);
    float halo = smoothstep(0.5, 0.0, d);
    vec3 c = mix(uColor, vec3(1.0), core);
    float a = (halo * halo * 0.8 + core) * vA;
    gl_FragColor = vec4(c * a, a);
  }`;

const shellVertex = `
  varying vec3 vN;
  varying vec3 vV;
  void main() {
    vec4 mv = modelViewMatrix * vec4(position, 1.0);
    vN = normalize(normalMatrix * normal);
    vV = normalize(-mv.xyz);
    gl_Position = projectionMatrix * mv;
  }`;

const shellFragment = `
  uniform vec3 uColor;
  uniform float uI;
  varying vec3 vN;
  varying vec3 vV;
  void main() {
    float f = pow(1.0 - abs(dot(vN, vV)), 2.6) * uI;
    gl_FragColor = vec4(uColor * f, f);
  }`;

// The custom shaders write colours without output colour-space conversion,
// so keep the hex values as they are instead of three's sRGB->linear.
function rawColor(hex) {
  return new Color().setHex(hex, LinearSRGBColorSpace);
}

function additive(extra) {
  return {
    transparent: true,
    depthWrite: false,
    blending: AdditiveBlending,
    ...extra,
  };
}

function hemisphereShell(side) {
  // phi from -π/2 covers x ≤ 0; from π/2 covers x ≥ 0.
  const geometry = new SphereGeometry(1, 56, 36, side < 0 ? -Math.PI / 2 : Math.PI / 2, Math.PI);
  const position = geometry.attributes.position;
  const dir = new Vector3();
  const out = new Vector3();
  for (let i = 0; i < position.count; i++) {
    dir.fromBufferAttribute(position, i);
    surface(dir, side, out);
    position.setXYZ(i, out.x, out.y, out.z);
  }
  geometry.computeVertexNormals();
  return geometry;
}

export function createBrain() {
  const group = new Group();
  group.name = 'brain';
  const nodes = buildNodes();
  const { edges, neighbours } = buildEdges(nodes, 3);
  const nodeGlow = new Float32Array(nodes.length);
  const edgeGlow = new Float32Array(edges.length);

  const target = { ...STATES.off, color: rawColor(STATES.off.color), hot: rawColor(STATES.off.hot) };
  const current = { ...target, color: target.color.clone(), hot: target.hot.clone() };
  let stateName = 'off';
  let preset = STATES.off;
  let urge = 0;

  // Faint folded shells give the brain its silhouette.
  const shellMaterial = new ShaderMaterial(additive({
    vertexShader: shellVertex,
    fragmentShader: shellFragment,
    side: DoubleSide,
    uniforms: { uColor: { value: current.color.clone() }, uI: { value: 0.3 } },
  }));
  for (const side of [-1, 1]) group.add(new Mesh(hemisphereShell(side), shellMaterial));

  // Neurons.
  const nodePositions = new Float32Array(nodes.length * 3);
  const seeds = new Float32Array(nodes.length);
  nodes.forEach((node, i) => {
    node.toArray(nodePositions, i * 3);
    seeds[i] = Math.random();
  });
  const nodeGeometry = new BufferGeometry();
  nodeGeometry.setAttribute('position', new BufferAttribute(nodePositions, 3));
  nodeGeometry.setAttribute('glow', new BufferAttribute(nodeGlow, 1));
  nodeGeometry.setAttribute('seed', new BufferAttribute(seeds, 1));
  const nodeUniforms = {
    uSize: { value: 0.07 },
    uScale: { value: 500 },
    uBase: { value: 0.3 },
    uTime: { value: 0 },
    uColor: { value: current.color.clone() },
    uHot: { value: current.hot.clone() },
  };
  const nodePoints = new Points(nodeGeometry, new ShaderMaterial(additive({
    vertexShader: pointVertex,
    fragmentShader: glowFragment,
    uniforms: nodeUniforms,
  })));
  group.add(nodePoints);

  // Wires.
  const wirePositions = new Float32Array(edges.length * 6);
  const wireColors = new Float32Array(edges.length * 6);
  edges.forEach(([a, b], e) => {
    nodes[a].toArray(wirePositions, e * 6);
    nodes[b].toArray(wirePositions, e * 6 + 3);
  });
  const wireGeometry = new BufferGeometry();
  wireGeometry.setAttribute('position', new BufferAttribute(wirePositions, 3));
  const wireColorAttribute = new BufferAttribute(wireColors, 3);
  wireGeometry.setAttribute('color', wireColorAttribute);
  group.add(new LineSegments(wireGeometry, new LineBasicMaterial(additive({ vertexColors: true }))));

  // Sparks (each with a short fading trail).
  const sparkPositions = new Float32Array(MAX_SPARKS * TRAIL * 3);
  const sparkAlpha = new Float32Array(MAX_SPARKS * TRAIL);
  const sparkGeometry = new BufferGeometry();
  const sparkPositionAttribute = new BufferAttribute(sparkPositions, 3);
  const sparkAlphaAttribute = new BufferAttribute(sparkAlpha, 1);
  sparkGeometry.setAttribute('position', sparkPositionAttribute);
  sparkGeometry.setAttribute('alpha', sparkAlphaAttribute);
  const sparkUniforms = {
    uSize: { value: 0.09 },
    uScale: { value: 500 },
    uColor: { value: current.hot.clone() },
  };
  const sparkPoints = new Points(sparkGeometry, new ShaderMaterial(additive({
    vertexShader: sparkVertex,
    fragmentShader: sparkFragment,
    uniforms: sparkUniforms,
  })));
  sparkPoints.frustumCulled = false;
  group.add(sparkPoints);
  const sparks = [];

  // Invisible sphere for taps.
  const hitTarget = new Mesh(
    new SphereGeometry(0.62, 12, 8),
    new MeshBasicMaterial({ transparent: true, opacity: 0, depthWrite: false, colorWrite: false }),
  );
  hitTarget.userData.brain = true;
  group.add(hitTarget);

  // Signals rising from the robot's head while thinking (world space).
  const beamPositions = new Float32Array(BEAM * 3);
  const beamAlpha = new Float32Array(BEAM);
  const beamGeometry = new BufferGeometry();
  const beamPositionAttribute = new BufferAttribute(beamPositions, 3);
  const beamAlphaAttribute = new BufferAttribute(beamAlpha, 1);
  beamGeometry.setAttribute('position', beamPositionAttribute);
  beamGeometry.setAttribute('alpha', beamAlphaAttribute);
  const beamUniforms = {
    uSize: { value: 0.1 },
    uScale: { value: 500 },
    uColor: { value: current.hot.clone() },
  };
  const beam = new Points(beamGeometry, new ShaderMaterial(additive({
    vertexShader: sparkVertex,
    fragmentShader: sparkFragment,
    uniforms: beamUniforms,
  })));
  beam.frustumCulled = false;
  const beamPhase = Array.from({ length: BEAM }, (_, i) => i / BEAM);
  let beamLevel = 0;
  const beamFrom = new Vector3();
  const beamTo = new Vector3();

  let spawnDebt = 0;
  let time = 0;
  let pulse = 0; // tap feedback

  function spawn(count) {
    for (let n = 0; n < count && sparks.length < MAX_SPARKS; n++) {
      let node = Math.floor(Math.random() * nodes.length);
      const path = [node];
      let previous = -1;
      const length = 4 + Math.floor(Math.random() * 8);
      const wires = [];
      for (let s = 0; s < length; s++) {
        const options = neighbours[node].filter(([j]) => j !== previous);
        if (!options.length) break;
        const [next, e] = options[Math.floor(Math.random() * options.length)];
        previous = node;
        node = next;
        path.push(node);
        wires.push(e);
      }
      if (path.length < 2) continue;
      sparks.push({ path, wires, t: 0, speed: current.speed * (0.7 + Math.random() * 0.6) });
    }
  }

  function pointOnPath(spark, t, out) {
    const last = spark.path.length - 1;
    const clamped = Math.max(0, Math.min(t, last));
    const i = Math.min(Math.floor(clamped), last - 1);
    return out.lerpVectors(nodes[spark.path[i]], nodes[spark.path[i + 1]], clamped - i);
  }

  const scratch = new Vector3();

  function update(dt) {
    time += dt;
    // Ease towards the target state.
    const k = 1 - Math.exp(-dt * 3);
    // While awake, the building urge shows as busier sparks.
    const u = stateName === 'idle' ? Math.min(urge, 1.2) : 0;
    target.rate = preset.rate + u * u * 14;
    target.base = preset.base + u * 0.25;
    target.wire = preset.wire + u * 0.1;
    for (const key of ['base', 'wire', 'shell', 'rate', 'speed']) {
      current[key] += (target[key] - current[key]) * k;
    }
    current.color.lerp(target.color, k);
    current.hot.lerp(target.hot, k);
    pulse = Math.max(0, pulse - dt * 1.5);

    const breathing = stateName === 'loading'
      ? 0.5 + 0.5 * Math.sin(time * 3)
      : 1;
    spawnDebt += current.rate * dt * breathing + pulse * 30 * dt;
    const whole = Math.floor(spawnDebt);
    spawnDebt -= whole;
    spawn(whole);

    // Decay glow.
    const decay = Math.exp(-dt * 4);
    for (let i = 0; i < nodeGlow.length; i++) nodeGlow[i] *= decay;
    for (let i = 0; i < edgeGlow.length; i++) edgeGlow[i] *= decay;

    // Advance sparks.
    let p = 0;
    for (let s = sparks.length - 1; s >= 0; s--) {
      const spark = sparks[s];
      const before = Math.floor(spark.t);
      spark.t += spark.speed * dt;
      const after = Math.floor(spark.t);
      for (let i = before; i <= Math.min(after, spark.wires.length - 1); i++) edgeGlow[spark.wires[i]] = 1;
      for (let i = before + 1; i <= Math.min(after, spark.path.length - 1); i++) nodeGlow[spark.path[i]] = 1.4;
      if (spark.t >= spark.path.length - 1 + TRAIL * 0.25) sparks.splice(s, 1);
    }
    for (const spark of sparks) {
      for (let j = 0; j < TRAIL; j++) {
        const t = spark.t - j * 0.25;
        const end = spark.path.length - 1;
        pointOnPath(spark, t, scratch).toArray(sparkPositions, p * 3);
        sparkAlpha[p] = t < 0 || t > end ? 0 : 1 - j / TRAIL;
        p++;
      }
    }
    for (; p < MAX_SPARKS * TRAIL; p++) sparkAlpha[p] = 0;
    sparkPositionAttribute.needsUpdate = true;
    sparkAlphaAttribute.needsUpdate = true;
    nodeGeometry.attributes.glow.needsUpdate = true;

    // Wire colours.
    const base = current.color;
    const hot = current.hot;
    for (let e = 0; e < edges.length; e++) {
      const g = edgeGlow[e];
      const w = current.wire;
      const i = e * 6;
      wireColors[i] = wireColors[i + 3] = base.r * w + hot.r * g * 0.9;
      wireColors[i + 1] = wireColors[i + 4] = base.g * w + hot.g * g * 0.9;
      wireColors[i + 2] = wireColors[i + 5] = base.b * w + hot.b * g * 0.9;
    }
    wireColorAttribute.needsUpdate = true;

    nodeUniforms.uTime.value = time;
    nodeUniforms.uBase.value = current.base + pulse * 0.3;
    nodeUniforms.uColor.value.copy(base);
    nodeUniforms.uHot.value.copy(hot);
    sparkUniforms.uColor.value.copy(hot);
    shellMaterial.uniforms.uColor.value.copy(base);
    shellMaterial.uniforms.uI.value = current.shell * (0.85 + 0.15 * Math.sin(time * 1.3)) + pulse;

    // Gentle float and turn.
    const thinkingBoost = stateName === 'thinking' ? 1 : 0;
    group.rotation.y = Math.sin(time * 0.25) * 0.5;
    group.position.copy(anchor);
    group.position.y += Math.sin(time * 1.1) * group.userData.bob;
    const scale = group.userData.size * (1 + 0.025 * thinkingBoost * Math.sin(time * 9) + pulse * 0.06);
    group.scale.setScalar(scale);

    // Head-to-brain signals.
    beamLevel += ((stateName === 'thinking' ? 1 : 0) - beamLevel) * k;
    group.getWorldPosition(beamTo);
    beamTo.y -= group.userData.size * 0.3;
    for (let i = 0; i < BEAM; i++) {
      beamPhase[i] = (beamPhase[i] + dt * 0.9) % 1;
      const t = beamPhase[i];
      scratch.lerpVectors(beamFrom, beamTo, t);
      scratch.x += Math.sin(t * 12 + i) * group.userData.size * 0.03;
      scratch.toArray(beamPositions, i * 3);
      beamAlpha[i] = beamLevel * Math.sin(t * Math.PI);
    }
    beamPositionAttribute.needsUpdate = true;
    beamAlphaAttribute.needsUpdate = true;
    beamUniforms.uColor.value.copy(hot);
  }

  function setState(name) {
    preset = STATES[name] || STATES.idle;
    stateName = STATES[name] ? name : 'idle';
    Object.assign(target, preset, { color: rawColor(preset.color), hot: rawColor(preset.hot) });
  }

  // pixelsPerUnit: screen pixels for one world unit at distance one.
  function setScale(pixelsPerUnit) {
    const size = group.userData.size || 1;
    nodeUniforms.uScale.value = pixelsPerUnit * size;
    sparkUniforms.uScale.value = pixelsPerUnit * size;
    beamUniforms.uScale.value = pixelsPerUnit * size;
  }

  // Sizes the brain (radius about `size` world units) and anchors it to the
  // robot's head, where the signal beam starts.
  function place(head, size) {
    group.userData.size = size;
    group.userData.bob = size * 0.05;
    group.scale.setScalar(size);
    beamFrom.copy(head);
    follow(null);
  }

  // Keeps the brain above and to the viewer's left of the head whichever
  // way the camera orbits, leaving the right for the thought bubble.
  const right = new Vector3();
  function follow(camera) {
    const size = group.userData.size;
    if (camera) {
      right.setFromMatrixColumn(camera.matrixWorld, 0);
      right.y = 0;
      if (right.lengthSq() > 1e-8) right.normalize();
    }
    anchor.copy(beamFrom).addScaledVector(right, -size * 0.75);
    anchor.y += size * 0.95;
  }

  const anchor = new Vector3();
  group.userData.size = 1;
  group.userData.bob = 0;

  return {
    group,
    beam,
    hitTarget,
    update,
    follow,
    setState,
    setScale,
    place,
    poke() {
      pulse = 1;
    },
    setUrge(value) {
      urge = Math.max(0, Number(value) || 0);
    },
    get state() {
      return stateName;
    },
  };
}
