// 覆盖背景栅格输入在像素解码前的字节、边长和格式限制。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/bounded_raster_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'oversized source and unsupported content fail before decoding',
    () async {
      await expectLater(
        BoundedRasterImage.normalize(
          Uint8List(BoundedRasterImage.maxBytes + 1),
        ),
        throwsA(isA<RasterImageTooLarge>()),
      );
      await expectLater(
        BoundedRasterImage.normalize(Uint8List.fromList('<svg/>'.codeUnits)),
        throwsA(isA<InvalidRasterImage>()),
      );
    },
  );
  test('oversized PNG dimensions are rejected from header', () async {
    final bytes = Uint8List(33);
    bytes.setAll(0, [137, 80, 78, 71, 13, 10, 26, 10]);
    final data = ByteData.sublistView(bytes);
    data.setUint32(8, 13);
    bytes.setAll(12, 'IHDR'.codeUnits);
    data.setUint32(16, 4097);
    data.setUint32(20, 1);
    await expectLater(
      BoundedRasterImage.normalize(bytes),
      throwsA(isA<RasterImageTooLarge>()),
    );
  });
}
