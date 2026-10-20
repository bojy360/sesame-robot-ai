import {
  Box3, BoxGeometry, CanvasTexture, Color, EdgesGeometry, Group, LineBasicMaterial,
  LineSegments, OrthographicCamera, Points, PointsMaterial, Scene, Sprite,
  SpriteMaterial, SRGBColorSpace, Vector2, Vector3,
} from 'three';

// Render the full final point geometry, independently of the UI's orbit,
// grid, virtual robot and inferred meshes. No synthetic room is in these views.
export function captureScan(renderer, geometry, count, regions) {
  if (count < 200) throw new Error('not enough scan points');
  const bounds = new Box3();
  const position = geometry.attributes.position;
  for (let i = 0; i < count; i++) bounds.expandByPoint(new Vector3(position.getX(i), position.getZ(i), -position.getY(i)));
  const center = bounds.getCenter(new Vector3());
  const radius = Math.max(bounds.getSize(new Vector3()).length() / 2, 0.08);
  const scene = new Scene();
  const root = new Group(); root.rotation.x = -Math.PI / 2; scene.add(root);
  const cloud = new Points(geometry, new PointsMaterial({ vertexColors: true, size: 2, sizeAttenuation: false }));
  cloud.frustumCulled = false; root.add(cloud);
  for (const region of regions) {
    const [x, y, z, xx, yy, zz] = region.bounds;
    const edges = new LineSegments(new EdgesGeometry(new BoxGeometry(xx-x, yy-y, zz-z)),
      new LineBasicMaterial({color: 0xffc17b, transparent: true, opacity: 0.75}));
    edges.position.set((x+xx)/2, (y+yy)/2, (z+zz)/2);root.add(edges);
    const canvas = document.createElement('canvas');canvas.width = 128;canvas.height = 56;
    const g = canvas.getContext('2d');g.fillStyle='#ffca85';g.fillRect(0,0,128,56);
    g.fillStyle='#141e27';g.font='bold 34px sans-serif';g.textAlign='center';g.fillText(region.id,64,40);
    const texture = new CanvasTexture(canvas);texture.colorSpace=SRGBColorSpace;
    const label = new Sprite(new SpriteMaterial({map:texture,depthTest:false}));
    label.position.set((x+xx)/2,(y+yy)/2,zz+radius*0.035);
    label.scale.set(radius*0.14,radius*0.061,1);root.add(label);
  }
  const size = renderer.getSize(new Vector2()), pixelRatio = renderer.getPixelRatio();
  const color = renderer.getClearColor(new Color()), alpha = renderer.getClearAlpha();
  try {
    renderer.setPixelRatio(1);renderer.setSize(800,640,false);renderer.setClearColor(0x101820,1);
    const half = radius*1.12;
    const camera = new OrthographicCamera(-half*1.25,half*1.25,half,-half,0.001,radius*10);
    return [
      ['点云斜视', new Vector3(1,0.8,1.2)],
      ['点云俯视', new Vector3(0,1,0.001)],
      ['点云侧视', new Vector3(-1,0.2,0)],
    ].map(([label,direction]) => {
      camera.position.copy(center).add(direction.normalize().multiplyScalar(radius*4));
      camera.up.set(0,1,0);camera.lookAt(center);camera.updateMatrixWorld(true);
      renderer.render(scene,camera);
      return {label,jpeg:renderer.domElement.toDataURL('image/jpeg',0.87).split(',')[1]};
    });
  } finally {
    renderer.setPixelRatio(pixelRatio);renderer.setSize(size.x,size.y,false);renderer.setClearColor(color,alpha);
    root.remove(cloud);cloud.material.dispose();
    root.traverse(node => {
      node.geometry?.dispose();
      if (node.material) {node.material.map?.dispose();node.material.dispose();}
    });
  }
}
