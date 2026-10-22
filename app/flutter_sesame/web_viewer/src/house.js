import {
  Box3, BoxGeometry, Color, ConeGeometry, CylinderGeometry, DoubleSide, Group, InstancedMesh, Matrix4, Mesh,
  MeshBasicMaterial, MeshStandardMaterial, PlaneGeometry, RingGeometry, Vector3,
  OctahedronGeometry, SphereGeometry, TorusGeometry,
} from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';

  const material = (color, extra = {}) => new MeshStandardMaterial({ color, roughness: 0.78, ...extra });
  function mesh(parent, geometry, color, x, y, z, extra) {
    const item = new Mesh(geometry, material(color, extra));
    item.position.set(x, y, z);
    item.castShadow = true; item.receiveShadow = true;
    parent.add(item); return item;
  }
  const box = (parent, w, h, d, color, x = 0, y = 0, z = 0) =>
    mesh(parent, new RoundedBoxGeometry(w, h, d, 2, Math.min(w, h, d) * 0.12), color, x, y, z);
  const cylinder = (parent, r, h, color, x = 0, y = 0, z = 0) =>
    mesh(parent, new CylinderGeometry(r, r, h, 20), color, x, y, z);
  const sphere = (parent, r, color, x, y, z) =>
    mesh(parent, new SphereGeometry(r, 16, 12), color, x, y, z);


function makeFurniture(spec, faithful = false) {
  const prop = new Group();
    const c = spec.color, wood = '#947459', pale = '#f2e5ca';
    switch (spec.type) {
      case 'desk':
        box(prop, 0.4, 0.045, 0.25, c, 0, 0.28, 0);
        for (const x of [-0.15, 0.15]) for (const z of [-0.08, 0.08]) box(prop, 0.025, 0.28, 0.025, wood, x, 0.14, z);
        if (!faithful) box(prop, 0.09, 0.018, 0.1, '#a0b9a1', 0.08, 0.315, 0);
        break;
      case 'chair':
        box(prop, 0.2, 0.05, 0.2, c, 0, 0.15, 0);
        box(prop, 0.2, 0.22, 0.035, c, 0, 0.27, 0.085);
        for (const x of [-0.07, 0.07]) for (const z of [-0.07, 0.07]) box(prop, 0.025, 0.15, 0.025, wood, x, 0.075, z);
        break;
      case 'shelf':
        for (const x of [-0.14, 0.14]) box(prop, 0.025, 0.48, 0.16, c, x, 0.24, 0);
        for (const y of [0.03, 0.24, 0.47]) box(prop, 0.3, 0.025, 0.16, c, 0, y, 0);
        if (!faithful) for (let i = 0; i < 5; i++) box(prop, 0.028, 0.13 + i % 2 * 0.025, 0.10, ['#bd856c', '#879d92', '#d8bb79'][i % 3], -0.09 + i * 0.04, 0.32, 0);
        if (!faithful) box(prop, 0.16, 0.1, 0.12, pale, 0, 0.10, 0);
        break;
      case 'plant':
        cylinder(prop, 0.075, 0.12, c, 0, 0.06, 0);
        cylinder(prop, 0.012, 0.22, '#657e57', 0, 0.21, 0);
        for (let i = 0; i < 5; i++) {
          const leaf = sphere(prop, 0.085, faithful ? c : i % 2 ? '#7f9b64' : '#9bb57d', Math.cos(i * 2.4) * 0.055, 0.23 + i * 0.022, Math.sin(i * 2.4) * 0.05);
          leaf.scale.set(0.7, 0.65, 1.1);
        }
        break;
      case 'screen':
        if (!faithful) box(prop, 0.34, 0.035, 0.2, wood, 0, 0.18, 0);
        box(prop, 0.24, 0.16, 0.035, c, 0, 0.32, 0.02);
        box(prop, 0.21, 0.13, 0.008, '#75b7b3', 0, 0.32, -0.002);
        box(prop, 0.035, 0.14, 0.035, c, 0, 0.24, 0.02);
        if (!faithful) for (const x of [-0.12, 0.12]) box(prop, 0.03, 0.18, 0.14, wood, x, 0.09, 0);
        break;
      case 'lamp': {
        cylinder(prop, 0.07, 0.025, c, 0, 0.015, 0);
        cylinder(prop, 0.012, 0.36, wood, 0, 0.18, 0);
        const shade = mesh(prop, new CylinderGeometry(0.055, 0.11, 0.13, 20), '#ffe5ac', 0, 0.36, 0,
          { emissive: '#ffbf60', emissiveIntensity: 0.35 });
        shade.userData.lamp = true;
        break;
      }
      case 'cushion':
        box(prop, 0.29, 0.1, 0.23, c, 0, 0.06, 0);
        if (!faithful) box(prop, 0.18, 0.045, 0.12, pale, 0, 0.12, 0.02);
        break;
      case 'mug': {
        cylinder(prop, 0.075, 0.15, c, 0, 0.075, 0);
        cylinder(prop, 0.06, 0.003, '#554135', 0, 0.151, 0);
        mesh(prop, new TorusGeometry(0.05, 0.014, 8, 20), c, 0.075, 0.08, 0);
        break;
      }
      case 'toy':
        sphere(prop, 0.115, c, 0, 0.13, 0);
        sphere(prop, 0.085, c, 0, 0.27, 0);
        for (const x of [-0.06, 0.06]) {
          sphere(prop, 0.035, c, x, 0.34, 0);
          sphere(prop, 0.016, pale, x * 0.7, 0.28, -0.075);
          sphere(prop, 0.008, '#3a3430', x * 0.7, 0.28, -0.087);
        }
        break;
      case 'pine':
        cylinder(prop, 0.03, 0.16, wood, 0, 0.08, 0);
        [[0.2, 0.22, 0.22], [0.16, 0.2, 0.36], [0.11, 0.17, 0.48]].forEach(([r, h, y], i) =>
          mesh(prop, new ConeGeometry(r, h, 18), i % 2 ? '#5a8a5d' : c, 0, y, 0).userData.sway = true);
        break;
      case 'tree':
        cylinder(prop, 0.035, 0.3, wood, 0, 0.15, 0);
        for (const [x, y, z, r] of [[0, 0.42, 0, 0.17], [0.11, 0.36, 0.03, 0.12], [-0.1, 0.37, -0.02, 0.12], [0.02, 0.52, -0.04, 0.11]])
          sphere(prop, r, c, x, y, z).userData.sway = true;
        break;
      case 'stump':
        cylinder(prop, 0.09, 0.1, c, 0, 0.05, 0);
        cylinder(prop, 0.083, 0.004, '#dcbf90', 0, 0.101, 0);
        cylinder(prop, 0.04, 0.005, '#c4a273', 0, 0.104, 0);
        break;
      case 'mushroom':
        for (const [x, z, k] of [[0, 0, 1], [0.09, 0.05, 0.6]]) {
          cylinder(prop, 0.028 * k, 0.1 * k, pale, x, 0.05 * k, z);
          sphere(prop, 0.08 * k, c, x, 0.105 * k, z).scale.y = 0.6;
          for (let i = 0; i < 3; i++) sphere(prop, 0.012 * k, pale, x + Math.cos(i * 2.1) * 0.045 * k, 0.14 * k, z + Math.sin(i * 2.1) * 0.045 * k);
        }
        break;
      case 'rock':
        sphere(prop, 0.12, c, 0, 0.05, 0).scale.set(1, 0.6, 0.85);
        sphere(prop, 0.07, '#8f8a80', 0.11, 0.03, 0.06).scale.set(1, 0.65, 0.9);
        break;
      case 'flower':
        for (let i = 0; i < 6; i++) {
          const x = Math.cos(i * 2.4) * 0.07, z = Math.sin(i * 2.4) * 0.06, h = 0.08 + (i % 3) * 0.02;
          cylinder(prop, 0.005, h, '#6f9a4f', x, h / 2, z);
          sphere(prop, 0.025, [c, '#e9a7b8', pale][i % 3], x, h + 0.01, z);
        }
        break;
      // Floating props sit on the lake's water, just under the prop origin.
      case 'boat':
        box(prop, 0.3, 0.06, 0.13, c, 0, 0.0, 0);
        box(prop, 0.26, 0.03, 0.1, '#7a5536', 0, 0.02, 0);
        box(prop, 0.03, 0.02, 0.11, wood, 0.03, 0.035, 0);
        for (const side of [-1, 1]) {
          const oar = cylinder(prop, 0.006, 0.22, wood, -0.02, 0.04, side * 0.09);
          oar.rotation.x = side * 1.2;
        }
        break;
      case 'duck': {
        sphere(prop, 0.07, c, 0, 0.0, 0).scale.set(1.3, 0.75, 1);
        sphere(prop, 0.045, c, 0.07, 0.07, 0);
        const beak = mesh(prop, new ConeGeometry(0.018, 0.045, 10), '#e69a4a', 0.125, 0.065, 0);
        beak.rotation.z = -Math.PI / 2;
        mesh(prop, new ConeGeometry(0.025, 0.05, 8), c, -0.09, 0.03, 0).rotation.z = Math.PI / 3;
        for (const z of [-0.025, 0.025]) sphere(prop, 0.008, '#3a3430', 0.1, 0.085, z);
        break;
      }
      case 'lily':
        for (const [x, z, r] of [[0, 0, 0.085], [0.12, 0.05, 0.065], [-0.05, 0.11, 0.055]])
          cylinder(prop, r, 0.006, c, x, -0.008, z);
        for (let i = 0; i < 6; i++) {
          const petal = sphere(prop, 0.022, i % 2 ? '#f6c9d6' : '#ee9fb6', Math.cos(i * 1.05) * 0.02, 0.008, Math.sin(i * 1.05) * 0.02);
          petal.scale.y = 1.4;
        }
        sphere(prop, 0.012, '#f2d36b', 0, 0.022, 0);
        break;
      case 'reed':
        for (let i = 0; i < 7; i++) {
          const x = Math.cos(i * 2.4) * 0.05, z = Math.sin(i * 2.4) * 0.05, h = 0.22 + (i % 3) * 0.05;
          cylinder(prop, 0.005, h, c, x, h / 2 - 0.02, z).userData.sway = true;
          if (i % 2 === 0) cylinder(prop, 0.012, 0.05, '#7a5536', x, h - 0.01, z).userData.sway = true;
        }
        break;
      case 'chest':
        box(prop, 0.18, 0.1, 0.12, c, 0, 0.05, 0);
        mesh(prop, new CylinderGeometry(0.06, 0.06, 0.18, 16, 1, false, 0, Math.PI), c, 0, 0.1, 0).rotation.z = Math.PI / 2;
        for (const x of [-0.06, 0.06]) box(prop, 0.018, 0.15, 0.125, '#d9b45a', x, 0.08, 0);
        box(prop, 0.03, 0.035, 0.01, '#f2d36b', 0, 0.095, -0.065);
        for (let i = 0; i < 4; i++) sphere(prop, 0.018, '#f6d36b', -0.03 + i * 0.02, 0.105 + (i % 2) * 0.01, 0.0)
          .material.emissive = new Color('#a87a1e');
        break;
      default:
        box(prop, 0.22, 0.18, 0.19, c, 0, 0.09, 0);
        box(prop, 0.235, 0.035, 0.205, pale, 0, 0.18, 0);
    }
  return prop;
}

// Back walls with a window: the room's shell. The roof/front are cut away.
function buildRoomShell(group, data) {
  box(group, 2.06, 0.11, 2.06, '#705447', 0, -0.07, 0);
  box(group, 2, 0.045, 2, data.floor, 0, -0.005, 0);
  for (let i = -4; i <= 4; i++) box(group, 0.003, 0.002, 1.96, '#ae8a68', i * 0.2, 0.019, 0);
  box(group, 2.04, 0.95, 0.06, data.wall, 0, 0.45, 1);
  box(group, 0.06, 0.95, 2.04, data.wall, -1, 0.45, 0);
  box(group, 1.98, 0.06, 0.035, '#f3e6cf', 0, 0.055, 0.96);
  box(group, 0.035, 0.06, 1.98, '#f3e6cf', -0.96, 0.055, 0);
  // Window with sky, sill and a little sun.
  box(group, 0.66, 0.5, 0.035, '#f6ebd3', 0.22, 0.57, 0.956);
  box(group, 0.56, 0.4, 0.04, '#8cbdca', 0.22, 0.57, 0.93);
  sphere(group, 0.065, '#ffe4a0', 0.36, 0.65, 0.90);
  box(group, 0.025, 0.42, 0.035, '#f6ebd3', 0.22, 0.57, 0.90);
  box(group, 0.58, 0.025, 0.035, '#f6ebd3', 0.22, 0.57, 0.90);
  box(group, 0.72, 0.04, 0.14, '#f6ebd3', 0.22, 0.33, 0.92);
  const rug = cylinder(group, 0.45, 0.012, '#b6c9af', 0, 0.026, -0.03);
  rug.scale.z = 0.8;
  return {};
}

// A round grassy island with a mossy clearing, a pond and fireflies; the
// tall trees from the objects stand at the back like the room's walls.
function buildForestGround(group, data) {
  cylinder(group, 1.08, 0.11, '#6e5340', 0, -0.07, 0);
  cylinder(group, 1.04, 0.045, data.floor, 0, -0.005, 0);
  const clearing = cylinder(group, 0.45, 0.012, '#a9c486', 0, 0.026, -0.03);
  clearing.scale.z = 0.8;
  mesh(group, new CylinderGeometry(0.17, 0.17, 0.01, 28), '#7fb3c4', -0.5, 0.027, 0.22,
    { roughness: 0.15, metalness: 0.1 }).scale.z = 0.75;
  for (let i = 0; i < 8; i++) {
    const a = i * Math.PI / 4;
    sphere(group, 0.03, '#a39d92', -0.5 + Math.cos(a) * 0.18, 0.03, 0.22 + Math.sin(a) * 0.14).scale.y = 0.5;
  }
  // Stepping stones from the front edge to the clearing.
  [[0.05, -0.98], [-0.02, -0.86], [0.04, -0.74], [-0.03, -0.62]].forEach(([x, z]) =>
    cylinder(group, 0.045, 0.012, '#c8c0b0', x + 0.25, 0.028, z + 0.12));
  // Grass tufts on a golden-angle spiral, kept off the clearing.
  for (let i = 0; i < 40; i++) {
    const a = i * 2.39996, r = 0.55 + (i % 9) * 0.05;
    if (r > 0.99) continue;
    const tuft = mesh(group, new ConeGeometry(0.018, 0.06, 5), i % 2 ? '#6f9a4f' : '#7fa95c',
      Math.cos(a) * r, 0.05, Math.sin(a) * r);
    tuft.castShadow = false;
  }
  const flies = [];
  for (let i = 0; i < 8; i++) {
    const a = i * 0.785 + 0.3, r = 0.55 + (i % 3) * 0.12;
    const fly = mesh(group, new SphereGeometry(0.012, 8, 6), '#fff3a0', Math.cos(a) * r, 0.3 + (i % 4) * 0.08, Math.sin(a) * r,
      { emissive: '#ffe066', emissiveIntensity: 1 });
    fly.castShadow = false;
    fly.userData.base = fly.position.clone();
    flies.push(fly);
  }
  return {
    tick(time) {
      flies.forEach((fly, i) => {
        const { base } = fly.userData;
        fly.position.set(base.x + Math.sin(time * 0.7 + i) * 0.04, base.y + Math.sin(time * 1.3 + i * 2) * 0.03, base.z + Math.cos(time * 0.6 + i) * 0.04);
        fly.material.emissiveIntensity = 0.6 + Math.sin(time * 3 + i * 1.7) * 0.4;
      });
    },
  };
}

// A square block of lake cut open at the front and right like a diorama, so
// the water's depth, the lake bed, weeds and fish show in section. Banks run
// along the back and left; the robot stands on a rock pillar island.
const LAKE = { x0: -0.8, x1: 1, z0: -1, z1: 0.8, surface: -0.02, bed: -0.42 };
function buildLakeBasin(group, data) {
  const { x0, x1, z0, z1, surface, bed } = LAKE;
  const w = x1 - x0, d = z1 - z0, cx = (x0 + x1) / 2, cz = (z0 + z1) / 2;
  // Strata under everything, visible on the cut faces.
  box(group, 2, 0.06, 2, '#6b5242', 0, bed - 0.12, 0);
  box(group, 2, 0.06, 2, '#8a6a4f', 0, bed - 0.06, 0);
  box(group, w, 0.03, d, '#e2cd98', cx, bed - 0.015, cz);
  // Banks: soil with a grass top.
  box(group, 2, -bed + 0.01, 0.2, '#8a6a4f', 0, bed / 2, 0.9);
  box(group, 0.2, -bed + 0.01, 1.8, '#8a6a4f', -0.9, bed / 2, -0.1);
  box(group, 2, 0.04, 0.2, data.floor, 0, 0.012, 0.9);
  box(group, 0.2, 0.04, 1.8, data.floor, -0.9, 0.012, -0.1);
  // Island: a rock pillar from the bed with a sandy, grassy top.
  cylinder(group, 0.38, -bed, '#9a8f7e', 0, bed / 2, 0);
  cylinder(group, 0.42, 0.035, '#e3cf9b', 0, 0.012, 0);
  const lawn = cylinder(group, 0.36, 0.012, '#a9c486', 0, 0.032, -0.02);
  lawn.scale.z = 0.9;
  // Pier to the front cut, its posts standing on the lake bed.
  for (let i = 0; i < 8; i++) box(group, 0.16, 0.014, 0.06, i % 2 ? '#a77f5c' : '#b88f69', 0.1, 0.04, -0.44 - i * 0.07);
  for (const x of [0.03, 0.17]) for (const z of [-0.6, -0.92]) cylinder(group, 0.012, 0.04 - bed, '#7a5536', x, (0.04 + bed) / 2, z);
  // Lake bed: pebbles, shells and swaying weed.
  const pebbleColors = ['#b9b2a4', '#8f8a80', '#cfc6b3', '#a3907a'];
  for (let i = 0; i < 28; i++) {
    const a = i * 2.39996, rr = 0.45 + (i % 7) * 0.065;
    const x = 0.1 + Math.cos(a) * rr, z = -0.1 + Math.sin(a) * rr;
    if (x < x0 + 0.03 || x > x1 - 0.03 || z < z0 + 0.03 || z > z1 - 0.03) continue;
    sphere(group, 0.02 + (i % 3) * 0.01, pebbleColors[i % 4], x, bed + 0.01, z).scale.y = 0.5;
  }
  for (const [x, z] of [[-0.6, 0.6], [0.8, 0.6], [-0.55, -0.85], [0.75, -0.85]]) {
    const shell = mesh(group, new ConeGeometry(0.025, 0.03, 10), '#f3d9c6', x + 0.06, bed + 0.015, z + 0.04);
    shell.rotation.z = Math.PI / 2;
  }
  const weeds = [];
  for (const [x, z, n] of [[-0.55, 0.55, 5], [0.72, 0.55, 4], [0.8, -0.3, 4], [-0.6, -0.8, 5], [0.45, -0.85, 3], [-0.65, -0.1, 3]]) {
    for (let i = 0; i < n; i++) {
      const h = 0.14 + ((i * 7) % 5) * 0.04;
      const weed = new Group();
      weed.position.set(x + Math.cos(i * 2.4) * 0.04, bed, z + Math.sin(i * 2.4) * 0.04);
      mesh(weed, new BoxGeometry(0.014, h, 0.006), i % 2 ? '#4f8a4a' : '#6aa35a', 0, h / 2, 0);
      group.add(weed); weeds.push(weed);
    }
  }
  // Fish swim rings around the island at different depths.
  const fish = [['#f08a3c', 0.6, -0.14, 0.5], ['#f2c84b', 0.7, -0.26, -0.4], ['#5aa0d8', 0.58, -0.33, 0.35],
    ['#e85d5d', 0.66, -0.2, -0.55], ['#f08a3c', 0.55, -0.3, 0.45], ['#c5e0f0', 0.72, -0.12, -0.3]].map(([color, rr, y, speed], i) => {
    const body = new Group();
    sphere(body, 0.032, color, 0, 0, 0).scale.set(1.6, 0.9, 0.55);
    const tail = mesh(body, new ConeGeometry(0.025, 0.04, 4), color, -0.06, 0, 0);
    tail.rotation.z = -Math.PI / 2;
    sphere(body, 0.007, '#2a2622', 0.032, 0.008, -0.015);
    sphere(body, 0.007, '#2a2622', 0.032, 0.008, 0.015);
    group.add(body);
    return { body, tail, rr, y, speed, phase: i * 1.05 };
  });
  const bubbles = [];
  for (let i = 0; i < 10; i++) {
    const bubble = mesh(group, new SphereGeometry(0.008 + (i % 3) * 0.003, 8, 6), '#e8f6ff', 0, 0, 0,
      { transparent: true, opacity: 0.6, roughness: 0.1 });
    bubble.castShadow = false;
    bubble.userData.source = [[0.55, -0.1], [-0.55, 0.55], [0.8, -0.3]][i % 3];
    bubbles.push(bubble);
  }
  // Water: a translucent block whose front and right faces are the cut,
  // with a brighter rim where the cut meets the surface.
  const depth = surface - bed;
  const volume = mesh(group, new BoxGeometry(w, depth - 0.006, d), data.wall, cx, bed + (depth - 0.006) / 2, cz,
    { transparent: true, opacity: 0.38, roughness: 0.1, metalness: 0.05, depthWrite: false });
  volume.castShadow = false; volume.receiveShadow = false; volume.renderOrder = 1;
  const rimMaterial = new MeshBasicMaterial({ color: '#d8f1fb', transparent: true, opacity: 0.8 });
  for (const [sx, sz, px, pz] of [[w, 0.008, cx, z0], [0.008, d, x1, cz]]) {
    const rim = new Mesh(new BoxGeometry(sx, 0.008, sz), rimMaterial.clone());
    rim.position.set(px, surface, pz); group.add(rim);
  }
  const surfaceGeometry = new PlaneGeometry(w, d, 40, 40);
  const top = mesh(group, surfaceGeometry, '#7cc4de', cx, surface, cz,
    { transparent: true, opacity: 0.55, roughness: 0.05, metalness: 0.2, depthWrite: false, side: DoubleSide });
  top.rotation.x = -Math.PI / 2; top.castShadow = false; top.renderOrder = 2;
  const wave = surfaceGeometry.attributes.position;
  return {
    surface, bed,
    tick(time) {
      for (let i = 0; i < wave.count; i++) {
        const x = wave.getX(i), y = wave.getY(i);
        wave.setZ(i, Math.sin(x * 11 + time * 1.6) * 0.004 + Math.sin((x + y) * 8 - time * 1.1) * 0.003);
      }
      wave.needsUpdate = true;
      surfaceGeometry.computeVertexNormals();
      weeds.forEach((weed, i) => { weed.rotation.z = Math.sin(time * 1.2 + i * 0.8) * 0.18; weed.rotation.x = Math.sin(time * 0.9 + i) * 0.1; });
      for (const f of fish) {
        const a = f.phase + time * f.speed;
        const dir = Math.sign(f.speed);
        f.body.position.set(0.1 + Math.cos(a) * f.rr, f.y + Math.sin(time * 1.5 + f.phase) * 0.015, -0.1 + Math.sin(a) * f.rr);
        // Heading along the circle: velocity is dir * (-sin a, cos a).
        f.body.rotation.y = Math.atan2(-dir * Math.cos(a), -dir * Math.sin(a));
        f.tail.rotation.y = Math.sin(time * 9 + f.phase) * 0.5;
      }
      bubbles.forEach((bubble, i) => {
        const rise = (time * 0.12 + i * 0.137) % 1;
        const [x, z] = bubble.userData.source;
        bubble.position.set(x + Math.sin(time * 3 + i) * 0.01, bed + 0.08 + rise * (depth - 0.08), z + (i % 2) * 0.02);
        bubble.material.opacity = 0.6 * (1 - rise * 0.6);
      });
    },
  };
}

const floating = new Set(['boat', 'duck', 'lily']);

// A compact, local geometry catalogue: no generated code or downloaded assets.
// The fixed scenes have no collectible stars; only scanned scenes keep them.
export function buildHouse(data, radius, floorY) {
  if (data.version === 2) return buildScannedScene(data, radius, floorY);
  const group = new Group();
  group.position.y = floorY;
  group.scale.setScalar(radius);
  const targets = [];
  const scenery = { forest: buildForestGround, lake: buildLakeBasin }[data.scene]?.(group, data) ?? buildRoomShell(group, data);
  const dock = mesh(group, new TorusGeometry(0.32, 0.012, 8, 56), '#f4d38c', 0, 0.045, -0.03,
    { emissive: '#9c6824', emissiveIntensity: 0.3 });
  dock.rotation.x = Math.PI / 2;

  const ripples = [];
  data.objects.forEach((spec, index) => {
    const prop = makeFurniture(spec); group.add(prop);
    let { x, z } = spec;
    const length = Math.hypot(x, z);
    // Reserve the resident's space, even if the model puts a chair there.
    if (length < 0.48) {
      const angle = length > 0.01 ? Math.atan2(z, x) : index * 2.4;
      x = Math.cos(angle) * 0.62; z = Math.sin(angle) * 0.62;
    }
    const float = scenery.surface !== undefined && floating.has(spec.type);
    const y = float ? scenery.surface + 0.012 : spec.type === 'chest' && scenery.bed !== undefined ? scenery.bed : 0.025;
    prop.position.set(x, y, z);
    prop.rotation.y = spec.rotation * Math.PI / 180;
    prop.scale.setScalar(spec.scale);
    prop.userData.homeAction = `prop:${index}`;
    prop.userData.float = float;
    prop.userData.baseY = y;
    targets.push(prop);
    // Rings spreading on the water around whatever floats.
    if (float) for (let k = 0; k < 2; k++) {
      const ring = new Mesh(new RingGeometry(0.9, 1, 40), new MeshBasicMaterial({ color: '#eef9ff', transparent: true, opacity: 0, depthWrite: false }));
      ring.rotation.x = -Math.PI / 2;
      ring.position.set(x, scenery.surface + 0.006, z);
      ring.scale.setScalar(0.06);
      ring.renderOrder = 3;
      ring.userData.phase = index * 0.37 + k * 0.5;
      group.add(ring); ripples.push(ring);
    }
  });
  const leaves = [];
  group.traverse(node => { if (node.userData.sway) leaves.push(node); });
  let elapsed = 0;
  return {
    group, stars: [],
    hit(raycaster, maxDistance = Infinity) {
      const hit = raycaster.intersectObjects(targets, true).find(h => h.object.visible);
      if (!hit || hit.distance >= maxDistance) return null;
      let node = hit.object;
      while (node && !node.userData.homeAction) node = node.parent;
      if (!node) return null;
      node.scale.multiplyScalar(1.06);
      setTimeout(() => { if (node.parent) node.scale.multiplyScalar(1 / 1.06); }, 180);
      return node.userData.homeAction;
    },
    tick(dt) {
      elapsed += dt;
      dock.material.emissiveIntensity = 0.25 + Math.sin(elapsed) * 0.12;
      leaves.forEach((leaf, i) => { leaf.rotation.z = Math.sin(elapsed * 0.9 + i * 0.7) * 0.04; });
      targets.forEach((prop, i) => {
        if (!prop.userData.float) return;
        prop.position.y = prop.userData.baseY + Math.sin(elapsed * 1.4 + i) * 0.005;
        prop.rotation.z = Math.sin(elapsed * 1.1 + i * 2) * 0.04;
      });
      ripples.forEach(ring => {
        const t = (elapsed * 0.35 + ring.userData.phase) % 1;
        ring.scale.setScalar(0.06 + t * 0.2);
        ring.material.opacity = 0.55 * (1 - t);
      });
      scenery.tick?.(elapsed);
    },
    dispose() {
      group.removeFromParent();
      group.traverse(node => { if (node.isMesh) { node.geometry.dispose(); node.material.dispose(); } });
    },
  };
}

// Version 2: positions, dimensions, colors and unknown silhouettes are fixed
// by the scan. No fabricated walls, windows, rug or peripheral rearrangement.
function buildScannedScene(data, radius, floorY) {
  const group = new Group();
  group.position.y = floorY;
  group.scale.setScalar(radius / 0.27);
  const targets = [], stars = [];
  const footprint = new Box3(new Vector3(-0.12,0,-0.12),new Vector3(0.12,0.01,0.12));
  for (const [index, spec] of data.objects.entries()) {
    const prop = new Group();
    if (spec.type === 'scan') {
      const cells = spec.cells;
      const voxels = new InstancedMesh(new BoxGeometry(1,1,1), material('#ffffff'), cells.length);
      const matrix = new Matrix4();
      cells.forEach(([x,y,z,side,r,g,b], i) => {
        // Roundoff at a coarse grid boundary must not grow the observed box.
        const lo = [Math.max(-spec.size[0]/2,x-side/2),Math.max(0,y-side/2),Math.max(-spec.size[2]/2,z-side/2)];
        const hi = [Math.min(spec.size[0]/2,x+side/2),Math.min(spec.size[1],y+side/2),Math.min(spec.size[2]/2,z+side/2)];
        matrix.makeScale(Math.max(0.001,hi[0]-lo[0]),Math.max(0.001,hi[1]-lo[1]),Math.max(0.001,hi[2]-lo[2]));
        matrix.setPosition((lo[0]+hi[0])/2,(lo[1]+hi[1])/2,(lo[2]+hi[2])/2);
        voxels.setMatrixAt(i,matrix);voxels.setColorAt(i,new Color().setRGB(r/255,g/255,b/255,'srgb'));
      });
      voxels.castShadow=true;voxels.receiveShadow=true;prop.add(voxels);
    } else {
      const object = makeFurniture(spec, true);
      const bounds = new Box3().setFromObject(object), size = bounds.getSize(new Vector3()), center = bounds.getCenter(new Vector3());
      object.position.set(-center.x,-bounds.min.y,-center.z);
      const fit = new Group();fit.add(object);
      fit.scale.set(spec.size[0]/size.x,spec.size[1]/size.y,spec.size[2]/size.z);
      prop.add(fit);
    }
    prop.position.set(spec.x,spec.y,spec.z);
    prop.userData.homeAction=`prop:${index}`;
    prop.userData.sourceId=spec.sourceId;
    group.add(prop);targets.push(prop);
    footprint.expandByPoint(new Vector3(spec.x-spec.size[0]/2,0,spec.z-spec.size[2]/2));
    footprint.expandByPoint(new Vector3(spec.x+spec.size[0]/2,0,spec.z+spec.size[2]/2));
  }
  const size=footprint.getSize(new Vector3()), center=footprint.getCenter(new Vector3());
  const support=box(group,size.x+0.10,0.02,size.z+0.10,data.floor,center.x,-0.012,center.z);
  support.userData.support=true;
  for(let i=0;i<3;i++) {
    const source=data.objects[i%data.objects.length];
    const star=mesh(group,new OctahedronGeometry(0.018), '#ffe4a4',
      source.x+(i-1)*Math.min(source.size[0]*0.2,0.035),source.y+source.size[1]+0.04,source.z,
      {emissive:'#d9a64d',emissiveIntensity:0.3});
    star.userData.homeAction=`star:${i}`;star.userData.baseY=star.position.y;
    stars.push(star);targets.push(star);
  }
  let time=0;
  return {
    group,stars,
    hit(raycaster, maxDistance = Infinity) {
      const hit=raycaster.intersectObjects(targets,true).find(h=>h.object.visible);
      if(!hit || hit.distance >= maxDistance)return null;
      let node=hit.object;while(node&&!node.userData.homeAction)node=node.parent;
      return node?.userData.homeAction||null;
    },
    tick(dt) {time+=dt;stars.forEach((s,i)=>{s.rotation.y+=dt;s.position.y=s.userData.baseY+Math.sin(time*2+i)*0.006;});},
    dispose() {group.removeFromParent();group.traverse(node=>{if(node.isMesh){node.geometry.dispose();node.material.dispose();node.dispose?.();}});},
  };
}
