// 在 Float32 向量与小端字节 BLOB 之间无损转换，并校验长度与数值有限性。
import 'dart:typed_data';

abstract final class MemoryVectorCodec {
  static Uint8List encode(Float32List vector) {
    final data = ByteData(vector.length * 4);
    for (var i = 0; i < vector.length; i++) {
      data.setFloat32(i * 4, vector[i], Endian.little);
    }
    return data.buffer.asUint8List();
  }

  /// BLOB 长度必须正好是 [dims] 个 Float32；不符时返回 null。
  static Float32List? decode(Uint8List bytes, int dims) {
    if (dims <= 0 || bytes.length != dims * 4) return null;
    final data = ByteData.sublistView(bytes);
    final result = Float32List(dims);
    for (var i = 0; i < dims; i++) {
      final value = data.getFloat32(i * 4, Endian.little);
      if (!value.isFinite) return null;
      result[i] = value;
    }
    return result;
  }
}
