// 定义私有背景资产标识与显式无图选择，不接收文件路径或外部地址。
final class BackgroundImageRef {
  BackgroundImageRef(this.id) {
    final match = RegExp(r'^background-[a-f0-9]{64}\.png$').firstMatch(id);
    if (match == null || match.end != id.length) {
      throw const FormatException('Invalid background asset identity');
    }
  }
  final String id;
  @override
  bool operator ==(Object other) =>
      other is BackgroundImageRef && id == other.id;
  @override
  int get hashCode => id.hashCode;
}

final class BackgroundImageSelection {
  const BackgroundImageSelection.none() : asset = null;
  const BackgroundImageSelection.image(BackgroundImageRef this.asset);
  final BackgroundImageRef? asset;
  @override
  bool operator ==(Object other) =>
      other is BackgroundImageSelection && asset == other.asset;
  @override
  int get hashCode => asset.hashCode;
}

enum BackgroundImageIssue { tooLarge, invalidImage, unavailable, storage }

final class BackgroundImageException implements Exception {
  const BackgroundImageException(this.issue);
  final BackgroundImageIssue issue;
}
