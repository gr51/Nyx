// 定义可选离线语音识别模型包的元数据与下载清单，供设置页安装管理和本地推理引擎加载。

enum OfflineSpeechModelKind {
  /// 流式 Zipformer Transducer 模型：边说边出字，体积小。
  streamingZipformer,

  /// 非流式 SenseVoice 模型：停顿后整句识别，支持多语种与自动标点。
  offlineSenseVoice,
}

final class OfflineSpeechModelFile {
  const OfflineSpeechModelFile({
    required this.filename,
    required this.bytes,
  });

  final String filename;
  final int bytes;
}

final class OfflineSpeechModelSpec {
  const OfflineSpeechModelSpec({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.description,
    required this.kind,
    required this.repo,
    required this.files,
  });

  final String id;
  final String name;
  final String subtitle;
  final String description;
  final OfflineSpeechModelKind kind;
  final String repo;
  final List<OfflineSpeechModelFile> files;

  int get totalBytes => files.fold<int>(0, (sum, file) => sum + file.bytes);

  /// 优先使用国内镜像，失败时回退到 HuggingFace 官方源。
  List<Uri> urlsFor(String filename) => [
    Uri.https('hf-mirror.com', '/$repo/resolve/main/$filename'),
    Uri.https('huggingface.co', '/$repo/resolve/main/$filename'),
  ];
}

const List<OfflineSpeechModelSpec> offlineSpeechModels = [
  OfflineSpeechModelSpec(
    id: 'zipformer-zh-14m',
    name: '中文轻量流式包',
    subtitle: '约 25 MB · 实时上屏',
    description: '基于 Zipformer 14M，边说边出字，下载快、内存占用低，适合日常中文语音输入。',
    kind: OfflineSpeechModelKind.streamingZipformer,
    repo: 'csukuangfj/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23',
    files: [
      OfflineSpeechModelFile(
        filename: 'encoder-epoch-99-avg-1.int8.onnx',
        bytes: 21621684,
      ),
      OfflineSpeechModelFile(
        filename: 'decoder-epoch-99-avg-1.int8.onnx',
        bytes: 1888682,
      ),
      OfflineSpeechModelFile(
        filename: 'joiner-epoch-99-avg-1.int8.onnx',
        bytes: 1795562,
      ),
      OfflineSpeechModelFile(
        filename: 'tokens.txt',
        bytes: 48697,
      ),
    ],
  ),
  OfflineSpeechModelSpec(
    id: 'sensevoice-small',
    name: '多语种高精度包',
    subtitle: '约 228 MB · 自动标点',
    description: '基于 SenseVoice Small，支持中/英/日/韩/粤语自动识别与标点恢复，说完后整句出字。',
    kind: OfflineSpeechModelKind.offlineSenseVoice,
    repo: 'csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17',
    files: [
      OfflineSpeechModelFile(
        filename: 'model.int8.onnx',
        bytes: 239233841,
      ),
      OfflineSpeechModelFile(
        filename: 'tokens.txt',
        bytes: 315894,
      ),
    ],
  ),
];

OfflineSpeechModelSpec? findOfflineSpeechModel(String? id) {
  if (id == null || id.isEmpty) return null;
  for (final model in offlineSpeechModels) {
    if (model.id == id) return model;
  }
  return null;
}
