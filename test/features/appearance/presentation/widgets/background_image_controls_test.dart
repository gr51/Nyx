// 验证会话背景只修改当前覆盖，取消选图与离开页面不提交更改。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/domain/repositories/background_image_repository.dart';
import 'package:nyx/features/appearance/presentation/view_models/background_image_view_model.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_controls.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';

class _Images implements BackgroundImageRepository {
  int defaultWrites = 0;
  BackgroundImageRef? picked;
  Completer<BackgroundImageRef?>? pendingPick;

  @override
  Future<BackgroundImageSelection> loadDefault() async =>
      const BackgroundImageSelection.none();

  @override
  Future<void> saveDefault(BackgroundImageSelection selection) async {
    defaultWrites++;
  }

  @override
  Future<BackgroundImageRef?> pickImage() async =>
      pendingPick == null ? picked : await pendingPick!.future;

  @override
  Future<Uint8List> loadImage(BackgroundImageRef asset) async =>
      throw StateError('asset unavailable');
}

void main() {
  testWidgets('pick, remove and restore only change the session', (
    tester,
  ) async {
    final repository = _Images();
    final controller = BackgroundImageViewModel(repository);
    final choices = <BackgroundImageSelection?>[];
    BackgroundImageSelection? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: BackgroundImageScope(
          controller: controller,
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => BackgroundImageControls(
                session: true,
                selection: selection,
                onChanged: (value) async {
                  choices.add(value);
                  setState(() => selection = value);
                  return true;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择图片'));
    await tester.pumpAndSettle();
    expect(choices, isEmpty);

    final asset = repository.picked = BackgroundImageRef(
      'background-${'a' * 64}.png',
    );
    await tester.tap(find.text('选择图片'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除图片'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复全局图片'));
    await tester.pumpAndSettle();
    expect(choices, [
      BackgroundImageSelection.image(asset),
      const BackgroundImageSelection.none(),
      null,
    ]);
    expect(repository.defaultWrites, 0);

    final pending = repository.pendingPick = Completer<BackgroundImageRef?>();
    await tester.tap(find.text('选择图片'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(asset);
    await tester.pump();
    expect(choices, hasLength(3));
    expect(repository.defaultWrites, 0);
    controller.dispose();
  });
}
