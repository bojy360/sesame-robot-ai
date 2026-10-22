import test from 'node:test';
import assert from 'node:assert/strict';
import { Box3, Raycaster, Vector3 } from 'three';
import { buildHouse } from '../src/house.js';

const types = ['desk', 'chair', 'shelf', 'plant', 'screen', 'toy', 'lamp', 'cushion', 'box', 'mug'];
const data = { floor: '#d7b58d', wall: '#a8bfb6', objects: types.map((type, i) => ({
  type, name: type, x: Math.cos(i * 0.628) * 0.65, z: Math.sin(i * 0.628) * 0.65,
  rotation: 0, scale: 1, color: '#9ab8a4',
})) };

test('all furniture types build bounded solid geometry and release resources', () => {
  const house = buildHouse(data, 0.4, -0.02);
  const bounds = new Box3().setFromObject(house.group);
  assert(bounds.min.x >= -0.45 && bounds.max.x <= 0.45);
  assert(bounds.min.y >= -0.1 && bounds.max.y <= 0.4);
  let meshes = 0, disposed = 0;
  house.group.traverse(node => { if (node.isMesh) {
    meshes++;
    node.geometry.addEventListener('dispose', () => disposed++);
  }});
  const props = house.group.children.filter(node => node.userData.homeAction?.startsWith('prop:'));
  assert.equal(props.length, types.length);
  for (const prop of props) {
    const size = new Box3().setFromObject(prop).getSize(new Vector3());
    assert(size.x > 0.01 && size.y > 0.01 && size.z > 0.01);
  }
  house.tick(0.016);
  house.dispose();
  assert.equal(disposed, meshes);
});

test('fixed scenes have no stars and props receive taps', () => {
  for (const scene of [undefined, 'forest', 'lake']) {
    const house = buildHouse({ ...data, scene, objects: data.objects.slice(0, 1) }, 1, 0);
    house.group.updateMatrixWorld(true);
    assert.equal(house.stars.length, 0);
    assert(!house.group.children.some(node => node.geometry?.type === 'OctahedronGeometry'));
    const prop = house.group.children.find(node => node.userData.homeAction === 'prop:0');
    const center = new Box3().setFromObject(prop).getCenter(new Vector3());
    const ray = new Raycaster(center.clone().add(new Vector3(0, 2, 0)), new Vector3(0, -1, 0));
    assert.equal(house.hit(ray), 'prop:0');
    house.dispose();
  }
});

test('scan reconstruction keeps center objects in place and fits measured bounds', () => {
  const objects = [
    {sourceId:'R1',type:'screen',name:'屏幕',x:0,y:0.05,z:-0.4,size:[0.28,0.32,0.035],color:'#34485f',cells:[]},
    {sourceId:'R2',type:'scan',name:'扫描轮廓',x:0.3,y:0.035,z:-0.2,size:[0.1,0.12,0.1],color:'#9d76bb',
      cells:[[-0.025,0.025,0,0.05,160,100,200],[0.025,0.075,0,0.05,160,100,200]]},
  ];
  const house = buildHouse({version:2,floor:'#b6ab96',objects},0.27,0);
  house.group.updateMatrixWorld(true);
  const props = house.group.children.filter(n => n.userData.sourceId);
  assert.equal(props.length,2);
  assert.equal(props[0].position.x,0);
  assert.equal(props[0].position.z,-0.4); // No forced move to the perimeter.
  const size=new Box3().setFromObject(props[0]).getSize(new Vector3());
  objects[0].size.forEach((expected,i)=>assert(Math.abs(size.getComponent(i)-expected)<1e-6));
  const voxel=props[1].children[0];
  assert(voxel.isInstancedMesh);assert.equal(voxel.count,2);
  // Root contains observed regions, one support and game stars, no preset room.
  assert.equal(house.group.children.length,objects.length+4);
  house.dispose();
});

test('forest builds its props and moving fireflies within the island', () => {
  const objects = ['pine', 'tree', 'stump', 'mushroom', 'rock', 'flower'].map((type, i) => ({
    type, name: type, x: Math.cos(i) * 0.75, z: Math.sin(i) * 0.75, rotation: 0, scale: 1.2, color: '#7fa660',
  }));
  const house = buildHouse({ scene: 'forest', floor: '#8fae6b', wall: '#6d8f5a', objects }, 0.4, 0);
  const bounds = new Box3().setFromObject(house.group);
  assert(bounds.min.x >= -0.45 && bounds.max.x <= 0.45);
  assert(bounds.max.y <= 0.4);
  const props = house.group.children.filter(node => node.userData.homeAction?.startsWith('prop:'));
  assert.equal(props.length, objects.length);
  for (const prop of props) assert(new Box3().setFromObject(prop).getSize(new Vector3()).y > 0.01);
  const fly = house.group.children.find(node => node.userData.base);
  house.tick(0.5);
  assert.notDeepEqual(fly.position.toArray(), fly.userData.base.toArray());
  house.dispose();
});

test('lake is a square cutaway with deep water, fish, and floating and sunken props', () => {
  const objects = ['boat', 'duck', 'lily', 'chest', 'reed'].map((type, i) => ({
    type, name: type, x: [0.6, -0.5, 0.62, 0.55, -0.9][i], z: [-0.55, -0.6, 0.5, -0.1, 0.3][i], rotation: 0, scale: 1, color: '#c9875a',
  }));
  const house = buildHouse({ scene: 'lake', floor: '#8fb070', wall: '#4f9fc0', objects }, 0.4, 0);
  house.group.updateMatrixWorld(true);
  const bounds = new Box3().setFromObject(house.group);
  // Square footprint, reaching well below the robot's feet.
  assert(Math.abs(bounds.max.x - 0.4) < 0.02 && Math.abs(bounds.min.z + 0.4) < 0.02);
  assert(bounds.min.y < -0.15);
  const volume = house.group.children.find(node => node.geometry?.type === 'BoxGeometry' && node.material.transparent);
  const size = new Box3().setFromObject(volume).getSize(new Vector3());
  assert(size.y > 0.15 && volume.material.opacity < 0.5);
  const surface = house.group.children.find(node => node.geometry?.type === 'PlaneGeometry');
  const prop = i => house.group.children.find(node => node.userData.homeAction === `prop:${i}`);
  assert(prop(0).userData.float && !prop(3).userData.float);
  assert(prop(3).position.y < -0.4 && prop(4).position.y > 0);
  const fish = house.group.children.filter(node => node.isGroup && node.children.length === 4);
  assert.equal(fish.length, 6);
  const wave = surface.geometry.attributes.position.getZ(0), fishAt = fish[0].position.clone();
  const ring = house.group.children.find(node => node.geometry?.type === 'RingGeometry');
  house.tick(0.7);
  assert.notEqual(surface.geometry.attributes.position.getZ(0), wave);
  assert(!fish[0].position.equals(fishAt));
  for (const f of fish) assert(f.position.y < -0.02 && f.position.y > -0.42);
  assert(ring.material.opacity > 0);
  assert.notEqual(prop(0).position.y, prop(0).userData.baseY);
  house.dispose();
});
