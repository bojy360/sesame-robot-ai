import 'dart:typed_data';

/// A single colour in the 16-colour artwork palette.
class ArtColor {
  const ArtColor(this.symbol, this.rgb);

  final String symbol;
  final int rgb;
}

/// 16 bright, kid-friendly colours for the 240x240 TFT (RGB888).
const artPalette = <ArtColor>[
  ArtColor('K', 0x1E1E24), // 0: black (eyes / outlines)
  ArtColor('W', 0xF7F7F7), // 1: white (highlights / clouds)
  ArtColor('R', 0xE53935), // 2: red
  ArtColor('P', 0xFF6FA5), // 3: pink
  ArtColor('O', 0xFB8C00), // 4: orange
  ArtColor('Y', 0xFDD835), // 5: yellow
  ArtColor('G', 0x43A047), // 6: green
  ArtColor('L', 0x9CCC65), // 7: light green
  ArtColor('C', 0x00ACC1), // 8: cyan
  ArtColor('B', 0x1E88E5), // 9: blue
  ArtColor('N', 0x283593), // 10: navy
  ArtColor('V', 0x8E24AA), // 11: purple
  ArtColor('M', 0x8D6E63), // 12: brown
  ArtColor('T', 0xE6C29F), // 13: tan / cream
  ArtColor('S', 0xB0BEC5), // 14: silver / grey
  ArtColor('D', 0x5D4037), // 15: dark brown
];

const artGridSize = 16;
const artDefaultBg = 0xFF;

/// One 16x16 pixel artwork.
class PixelArtwork {
  const PixelArtwork({required this.name, required this.rows, this.bgSymbol});

  final String name;
  final List<String> rows;
  final String? bgSymbol;
}

/// Encoded binary pack (`SART` v1) ready to be synced to the ESP32 SPIFFS
/// partition.
class EncodedArtPack {
  const EncodedArtPack({
    required this.version,
    required this.count,
    required this.crc32,
    required this.bytes,
  });

  final int version;
  final int count;
  final int crc32;
  final Uint8List bytes;
}

/// Standard IEEE 802.3 CRC32 (matches ESP-IDF `esp_rom_crc32_le`).
int computeCrc32(Uint8List data, [int start = 0, int? end]) {
  final stop = end ?? data.length;
  var crc = 0xFFFFFFFF;
  for (var i = start; i < stop; i++) {
    crc ^= data[i];
    for (var bit = 0; bit < 8; bit++) {
      if ((crc & 1) != 0) {
        crc = (crc >>> 1) ^ 0xEDB88320;
      } else {
        crc >>>= 1;
      }
    }
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

final Map<String, int> _paletteIndex = {
  for (var i = 0; i < artPalette.length; i++) artPalette[i].symbol: i,
};

/// Encodes [artworks] into the compact `SART` v1 binary format:
///
/// Header (16 bytes, little-endian):
///   0..3   : ASCII "SART"
///   4..7   : uint32 version
///   8..11  : uint32 crc32 (of bytes[16..end])
///   12     : uint8 count
///   13     : uint8 palette_count
///   14..15 : uint16 reserved (0)
///
/// Body (starting at byte 16):
///   palette_count * 3 bytes : RGB888 palette entries
///   count * 4 bytes         : uint32 absolute file offset of each artwork
///   artwork records         : [bg_index:u8][stroke_count:u8]
///                             followed by stroke_count *
///                             ([color_index:u8][cell_count:u8][cells...])
EncodedArtPack encodeArtPack({
  required int version,
  required List<PixelArtwork> artworks,
}) {
  if (artworks.isEmpty || artworks.length > 255) {
    throw ArgumentError.value(artworks.length, 'artworks', '1..255 required');
  }

  final encodedItems = <Uint8List>[];
  for (final art in artworks) {
    encodedItems.add(_encodeArtwork(art));
  }

  const headerSize = 16;
  final paletteSize = artPalette.length * 3;
  final tableSize = artworks.length * 4;
  final dataStart = headerSize + paletteSize + tableSize;
  var totalSize = dataStart;
  final offsets = <int>[];
  for (final item in encodedItems) {
    offsets.add(totalSize);
    totalSize += item.length;
  }

  final bytes = Uint8List(totalSize);
  final view = ByteData.sublistView(bytes);

  // Magic "SART"
  bytes[0] = 0x53;
  bytes[1] = 0x41;
  bytes[2] = 0x52;
  bytes[3] = 0x54;
  view.setUint32(4, version, Endian.little);
  // CRC filled after body is written.
  bytes[12] = artworks.length;
  bytes[13] = artPalette.length;
  view.setUint16(14, 0, Endian.little);

  // Palette
  var cursor = headerSize;
  for (final c in artPalette) {
    bytes[cursor++] = (c.rgb >> 16) & 0xFF;
    bytes[cursor++] = (c.rgb >> 8) & 0xFF;
    bytes[cursor++] = c.rgb & 0xFF;
  }

  // Offset table
  for (final offset in offsets) {
    view.setUint32(cursor, offset, Endian.little);
    cursor += 4;
  }

  // Artwork payloads
  for (final item in encodedItems) {
    bytes.setRange(cursor, cursor + item.length, item);
    cursor += item.length;
  }

  final crc = computeCrc32(bytes, headerSize);
  view.setUint32(8, crc, Endian.little);

  return EncodedArtPack(
    version: version,
    count: artworks.length,
    crc32: crc,
    bytes: bytes,
  );
}

Uint8List _encodeArtwork(PixelArtwork art) {
  if (art.rows.length != artGridSize) {
    throw FormatException('${art.name}: expected $artGridSize rows');
  }
  final byColor = <int, List<int>>{};
  for (var y = 0; y < artGridSize; y++) {
    final row = art.rows[y];
    if (row.length != artGridSize) {
      throw FormatException('${art.name}: row $y length ${row.length} != 16');
    }
    for (var x = 0; x < artGridSize; x++) {
      final ch = row[x];
      if (ch == '.') continue;
      final colorIdx = _paletteIndex[ch];
      if (colorIdx == null) {
        throw FormatException('${art.name}: unknown colour "$ch" at ($x,$y)');
      }
      (byColor[colorIdx] ??= []).add(y * artGridSize + x);
    }
  }
  if (byColor.isEmpty) {
    throw FormatException('${art.name}: empty artwork');
  }

  // Natural drawing order: largest fill colours first, black outlines/eyes (0)
  // and white highlights (1) painted last so the drawing comes alive.
  final colorOrder = byColor.keys.toList()
    ..sort((a, b) {
      final aLate = a == 0 || a == 1;
      final bLate = b == 0 || b == 1;
      if (aLate != bLate) return aLate ? 1 : -1;
      return byColor[b]!.length.compareTo(byColor[a]!.length);
    });

  final strokes = <(int, List<int>)>[];
  for (final colorIdx in colorOrder) {
    final cells = byColor[colorIdx]!;
    for (var i = 0; i < cells.length; i += 64) {
      final end = i + 64 > cells.length ? cells.length : i + 64;
      strokes.add((colorIdx, cells.sublist(i, end)));
    }
  }

  final bgIndex = art.bgSymbol == null
      ? artDefaultBg
      : (_paletteIndex[art.bgSymbol!] ?? artDefaultBg);

  final out = BytesBuilder(copy: false)
    ..addByte(bgIndex)
    ..addByte(strokes.length);
  for (final (colorIdx, cells) in strokes) {
    out
      ..addByte(colorIdx)
      ..addByte(cells.length)
      ..add(cells);
  }
  return out.toBytes();
}
