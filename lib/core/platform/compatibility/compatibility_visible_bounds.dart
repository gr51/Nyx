// 将 Flutter 祖先的实际绘制裁剪换算为平台视图的本地可见片段，避免原生可见矩形漏掉聊天列表裁剪。
import 'package:flutter/rendering.dart';

Rect? compatibilityVisibleBounds(RenderBox box) {
  if (!box.attached || !box.hasSize || box.size.isEmpty) return null;
  final transform = box.getTransformTo(null);
  var visible = MatrixUtils.transformRect(transform, Offset.zero & box.size);
  RenderObject child = box;
  for (
    var ancestor = box.parent;
    ancestor != null;
    ancestor = ancestor.parent
  ) {
    final clip = ancestor.describeApproximatePaintClip(child);
    if (clip != null) {
      visible = visible.intersect(
        MatrixUtils.transformRect(ancestor.getTransformTo(null), clip),
      );
      if (visible.isEmpty) return null;
    }
    child = ancestor;
  }
  final inverse = Matrix4.tryInvert(transform);
  if (inverse == null) return null;
  final local = MatrixUtils.transformRect(inverse, visible);
  return local.intersect(Offset.zero & box.size);
}
