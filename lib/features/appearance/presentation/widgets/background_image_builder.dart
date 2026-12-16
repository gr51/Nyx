// 按安全引用异步读取背景，切换引用时丢弃旧图，缺失时交给调用方降级。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/background_image.dart';
import '../view_models/background_image_view_model.dart';
import 'background_image_scope.dart';

typedef BackgroundImageWidgetBuilder = Widget Function(
  BuildContext context,
  ImageProvider? image,
  bool unavailable,
);

class BackgroundImageBuilder extends StatefulWidget {
  const BackgroundImageBuilder({
    super.key,
    required this.selection,
    required this.builder,
  });
  final BackgroundImageSelection? selection;
  final BackgroundImageWidgetBuilder builder;
  @override
  State<BackgroundImageBuilder> createState() => _BackgroundImageBuilderState();
}

class _BackgroundImageBuilderState extends State<BackgroundImageBuilder> {
  BackgroundImageViewModel? _controller;
  BackgroundImageRef? _asset;
  Future<MemoryImage>? _image;
  int? _revision;
  @override
  Widget build(BuildContext context) {
    final controller = BackgroundImageScope.maybeOf(context);
    final asset = (widget.selection ?? controller?.selection)?.asset;
    final revision = controller?.assetRevision;
    if (_asset != asset ||
        !identical(_controller, controller) ||
        _revision != revision) {
      _asset = asset;
      _controller = controller;
      _revision = revision;
      _image = asset == null || controller == null
          ? null
          : controller.resolve(asset).then((bytes) => MemoryImage(bytes));
    }
    if (_image == null) return widget.builder(context, null, asset != null);
    return FutureBuilder<MemoryImage>(
      key: ValueKey((controller, asset, revision)),
      future: _image,
      builder: (context, snapshot) =>
          widget.builder(context, snapshot.data, snapshot.hasError),
    );
  }
}
