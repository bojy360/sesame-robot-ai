// Exports the firmware OLED faces to ../assets/viewer/faces.json for the 3D
// viewer's simulated screen and the App's face picker.
//
// Bitmaps come from firmware/face-bitmaps.h (image2cpp, 128x64, row-major,
// MSB first) and frame rates from the FACE_ENTRY table in
// firmware/espidf/main/face_controller.cpp. Like the firmware's FrameCount(),
// a face's frames are `name`, `name_1` ... `name_5`, stopping at the first gap.
import { readFileSync, writeFileSync } from 'node:fs';

const firmware = new URL('../../../firmware/', import.meta.url);
const bitmapSource = readFileSync(new URL('face-bitmaps.h', firmware), 'utf8');
const controllerSource = readFileSync(
  new URL('espidf/main/face_controller.cpp', firmware), 'utf8');

const WIDTH = 128;
const HEIGHT = 64;
const MAX_FRAMES = 6;

const bitmaps = {};
for (const match of bitmapSource.matchAll(
  /unsigned char epd_bitmap_(\w+)\s*\[\]\s*PROGMEM\s*=\s*\{([^}]*)\}/g)) {
  const bytes = match[2].match(/0x[0-9a-fA-F]{2}/g).map((hex) => parseInt(hex, 16));
  if (bytes.length !== (WIDTH / 8) * HEIGHT) {
    throw new Error(`epd_bitmap_${match[1]} has ${bytes.length} bytes`);
  }
  bitmaps[match[1]] = Buffer.from(bytes).toString('base64');
}

const faces = {};
for (const [, name, fps] of controllerSource.matchAll(/FACE_ENTRY\((\w+),\s*(\d+)\)/g)) {
  const frames = [];
  for (let i = 0; i < MAX_FRAMES; i++) {
    const frame = bitmaps[i === 0 ? name : `${name}_${i}`];
    if (!frame) break;
    frames.push(frame);
  }
  if (frames.length) faces[name] = { fps: Number(fps), frames };
}
if (!faces.idle || !faces.rest) throw new Error('idle/rest faces missing');

writeFileSync(
  new URL('../assets/viewer/faces.json', import.meta.url),
  `${JSON.stringify({ width: WIDTH, height: HEIGHT, faces })}\n`);
console.log(`faces.json: ${Object.keys(faces).length} faces`);
