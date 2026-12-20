import 'package:flutter_sesame/camera/camera_stream_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cameraControlUri builds strobe control URLs', () {
    expect(
      cameraControlUri('192.168.1.40', {'strobe': '1'}).toString(),
      'http://192.168.1.40/control?strobe=1',
    );
    expect(
      cameraControlUri('192.168.1.40', {'strobe': '0'}).toString(),
      'http://192.168.1.40/control?strobe=0',
    );
  });
}
