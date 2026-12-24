// 多协议图像生成 HTTP 适配器：统一调度 OpenAI Images/Chat、Gemini、Seedream、NovelAI、ComfyUI 与 SD WebUI。
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../../domain/models/image_generation_config.dart';
import '../../domain/models/image_generation_protocol.dart';
import '../../domain/models/image_generation_request.dart';
import '../../domain/repositories/image_generation_repository.dart';

final class HttpImageGenerationAdapter implements ImageGenerationAdapter {
  HttpImageGenerationAdapter({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<ImageGenerationResult> generate({
    required ImageGenerationProfile profile,
    required ImageGenerationRequest request,
  }) async {
    final maxRetries = profile.maxRetries.clamp(0, 5);
    var attempt = 0;
    while (true) {
      try {
        return await _generateOnce(profile: profile, request: request);
      } on ImageGenerationFailure catch (error) {
        final retryable =
            error.kind == ImageGenerationFailureKind.network ||
            error.kind == ImageGenerationFailureKind.rateLimited;
        if (!retryable || attempt >= maxRetries) rethrow;
        attempt++;
        final delayMs = (800 * (1 << (attempt - 1))).clamp(800, 6000);
        await Future<void>.delayed(Duration(milliseconds: delayMs));
      }
    }
  }

  Future<ImageGenerationResult> _generateOnce({
    required ImageGenerationProfile profile,
    required ImageGenerationRequest request,
  }) async {
    if (!profile.isReady) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.notConfigured,
        '图像生成连接未配置完整，请先在工坊中设置接口与密钥',
      );
    }
    final timeout = Duration(seconds: profile.timeoutSeconds.clamp(15, 600));
    try {
      return switch (profile.protocol) {
        ImageGenerationProtocol.openAiImages => await _openAiImages(
          profile,
          request,
          timeout,
        ),
        ImageGenerationProtocol.openAiChatImage => await _openAiChatImage(
          profile,
          request,
          timeout,
        ),
        ImageGenerationProtocol.geminiNative => await _geminiNative(
          profile,
          request,
          timeout,
        ),
        ImageGenerationProtocol.volcengineSeedream => await _volcengineSeedream(
          profile,
          request,
          timeout,
        ),
        ImageGenerationProtocol.novelAi => await _novelAi(
          profile,
          request,
          timeout,
        ),
        ImageGenerationProtocol.comfyUi => await _comfyUi(
          profile,
          request,
          timeout,
        ),
        ImageGenerationProtocol.sdWebUi => await _sdWebUi(
          profile,
          request,
          timeout,
        ),
      };
    } on ImageGenerationFailure {
      rethrow;
    } on TimeoutException {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.network,
        '生图请求超时，可稍后重试或调大超时时间',
      );
    } catch (error) {
      final key = profile.apiKey.trim();
      var detail = '$error';
      if (key.isNotEmpty && detail.contains(key)) {
        detail = detail.replaceAll(key, '[REDACTED]');
      }
      throw ImageGenerationFailure(
        ImageGenerationFailureKind.network,
        '生图请求异常：$detail',
      );
    }
  }

  String _trimBase(String url) => url.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> _authHeaders(ImageGenerationProfile profile) => {
    if (profile.apiKey.trim().isNotEmpty)
      'Authorization': 'Bearer ${profile.apiKey.trim()}',
  };

  Map<String, String> _bearerHeaders(ImageGenerationProfile profile) => {
    'Content-Type': 'application/json',
    ..._authHeaders(profile),
  };

  Never _throwHttpStatus(int status, String body) {
    final snippet = body.trim().length > 220
        ? '${body.trim().substring(0, 220)}…'
        : body.trim();
    if (status == 401 || status == 403) {
      throw ImageGenerationFailure(
        ImageGenerationFailureKind.unauthorized,
        '鉴权失败（HTTP $status）：$snippet',
      );
    }
    if (status == 429) {
      throw ImageGenerationFailure(
        ImageGenerationFailureKind.rateLimited,
        '请求被限流（HTTP 429）：$snippet',
      );
    }
    throw ImageGenerationFailure(
      ImageGenerationFailureKind.invalidRequest,
      '接口返回 HTTP $status：$snippet',
    );
  }

  Future<Uint8List> _downloadUrl(String url, Duration timeout) async {
    final resp = await _client.get(Uri.parse(url)).timeout(timeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwHttpStatus(resp.statusCode, '下载生成图失败');
    }
    return resp.bodyBytes;
  }

  /// 1. OpenAI 兼容 Images（有参考图走 /images/edits，无参考图走 /images/generations）
  Future<ImageGenerationResult> _openAiImages(
    ImageGenerationProfile profile,
    ImageGenerationRequest request,
    Duration timeout,
  ) async {
    final base = _trimBase(profile.baseUrl);
    final model = profile.modelId.trim().isEmpty
        ? profile.protocol.defaultModelId
        : profile.modelId.trim();
    http.Response resp;
    if (request.references.isNotEmpty) {
      final uri = Uri.parse('$base/images/edits');
      final multi = http.MultipartRequest('POST', uri);
      if (profile.apiKey.trim().isNotEmpty) {
        multi.headers['Authorization'] = 'Bearer ${profile.apiKey.trim()}';
      }
      multi.fields['model'] = model;
      multi.fields['prompt'] = request.prompt;
      multi.fields['size'] = request.aspectRatio.openAiSize;
      multi.fields['n'] = '1';
      final fieldName = request.references.length > 1 ? 'image[]' : 'image';
      for (var i = 0; i < request.references.length; i++) {
        final ref = request.references[i];
        multi.files.add(
          http.MultipartFile.fromBytes(
            fieldName,
            ref.bytes,
            filename: 'ref_$i.${_extForMime(ref.mimeType)}',
          ),
        );
      }
      final streamed = await _client.send(multi).timeout(timeout);
      resp = await http.Response.fromStream(streamed).timeout(timeout);
    } else {
      final uri = Uri.parse('$base/images/generations');
      resp = await _client
          .post(
            uri,
            headers: _bearerHeaders(profile),
            body: jsonEncode({
              'model': model,
              'prompt': request.prompt,
              'size': request.aspectRatio.openAiSize,
              'n': 1,
            }),
          )
          .timeout(timeout);
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwHttpStatus(resp.statusCode, resp.body);
    }
    return _parseOpenAiImageData(resp.body, timeout);
  }

  Future<ImageGenerationResult> _parseOpenAiImageData(
    String rawBody,
    Duration timeout,
  ) async {
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.invalidResponse,
        '接口未返回有效 JSON',
      );
    }
    final data = decoded['data'];
    if (data is! List || data.isEmpty || data.first is! Map) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.invalidResponse,
        '响应中缺少 data 图片项',
      );
    }
    final first = (data.first as Map).cast<String, Object?>();
    final revised = first['revised_prompt'] as String?;
    final b64 = first['b64_json'] as String?;
    if (b64 != null && b64.isNotEmpty) {
      return ImageGenerationResult(
        bytes: base64Decode(b64),
        revisedPrompt: revised,
      );
    }
    final url = first['url'] as String?;
    if (url != null && url.isNotEmpty) {
      final bytes = await _downloadUrl(url, timeout);
      return ImageGenerationResult(bytes: bytes, revisedPrompt: revised);
    }
    throw const ImageGenerationFailure(
      ImageGenerationFailureKind.invalidResponse,
      '响应中既无 b64_json 也无图片 url',
    );
  }

  /// 2. OpenAI 兼容对话生图（/chat/completions 多模态传参考图 + 解析返回的图链/data URL）
  Future<ImageGenerationResult> _openAiChatImage(
    ImageGenerationProfile profile,
    ImageGenerationRequest request,
    Duration timeout,
  ) async {
    final base = _trimBase(profile.baseUrl);
    final model = profile.modelId.trim().isEmpty
        ? profile.protocol.defaultModelId
        : profile.modelId.trim();
    final parts = <Map<String, Object?>>[
      {'type': 'text', 'text': request.prompt},
      for (final ref in request.references)
        {
          'type': 'image_url',
          'image_url': {
            'url': 'data:${ref.mimeType};base64,${base64Encode(ref.bytes)}',
          },
        },
    ];
    final resp = await _client
        .post(
          Uri.parse('$base/chat/completions'),
          headers: _bearerHeaders(profile),
          body: jsonEncode({
            'model': model,
            'messages': [
              {'role': 'user', 'content': parts},
            ],
            'modalities': ['image', 'text'],
            'stream': false,
          }),
        )
        .timeout(timeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwHttpStatus(resp.statusCode, resp.body);
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.invalidResponse,
        '对话生图响应格式无效',
      );
    }
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.invalidResponse,
        '对话生图响应缺少 choices',
      );
    }
    final message = (choices.first as Map)['message'];
    if (message is Map) {
      // 兼容 OpenRouter / 新版多模态 images 数组
      final images = message['images'];
      if (images is List && images.isNotEmpty) {
        final extracted = await _extractImageFromAny(images.first, timeout);
        if (extracted != null) return extracted;
      }
      final content = message['content'];
      final extracted = await _extractImageFromAny(content, timeout);
      if (extracted != null) return extracted;
    }
    throw const ImageGenerationFailure(
      ImageGenerationFailureKind.invalidResponse,
      '模型返回了文本但未包含可解析的图片数据',
    );
  }

  Future<ImageGenerationResult?> _extractImageFromAny(
    Object? value,
    Duration timeout,
  ) async {
    if (value is List) {
      for (final item in value) {
        final found = await _extractImageFromAny(item, timeout);
        if (found != null) return found;
      }
      return null;
    }
    if (value is Map) {
      final imageUrl = value['image_url'];
      if (imageUrl is Map && imageUrl['url'] is String) {
        return _decodeUrlOrDataUri(imageUrl['url'] as String, timeout);
      }
      if (imageUrl is String) {
        return _decodeUrlOrDataUri(imageUrl, timeout);
      }
      final inline = value['inline_data'] ?? value['inlineData'];
      if (inline is Map && inline['data'] is String) {
        return ImageGenerationResult(
          bytes: base64Decode(inline['data'] as String),
          mimeType: (inline['mime_type'] ?? inline['mimeType'] ?? 'image/png')
              as String,
        );
      }
      if (value['b64_json'] is String) {
        return ImageGenerationResult(
          bytes: base64Decode(value['b64_json'] as String),
        );
      }
      if (value['url'] is String) {
        return _decodeUrlOrDataUri(value['url'] as String, timeout);
      }
      return null;
    }
    if (value is String) {
      // 匹配 data:image/...;base64,...
      final dataMatch = RegExp(
        r'data:image/([a-zA-Z0-9+.-]+);base64,([A-Za-z0-9+/=\s]+)',
      ).firstMatch(value);
      if (dataMatch != null) {
        final cleaned = dataMatch.group(2)!.replaceAll(RegExp(r'\s+'), '');
        return ImageGenerationResult(
          bytes: base64Decode(cleaned),
          mimeType: 'image/${dataMatch.group(1)}',
        );
      }
      // 匹配 Markdown 图片 ![...](https://...)
      final mdMatch = RegExp(
        r'!\[[^\]]*\]\((https?://[^\s)]+)\)',
      ).firstMatch(value);
      if (mdMatch != null) {
        return _decodeUrlOrDataUri(mdMatch.group(1)!, timeout);
      }
      // 匹配直接裸图片链接
      final urlMatch = RegExp(
        r'https?://[^\s)"<>]+',
      ).firstMatch(value);
      if (urlMatch != null) {
        return _decodeUrlOrDataUri(urlMatch.group(0)!, timeout);
      }
    }
    return null;
  }

  Future<ImageGenerationResult> _decodeUrlOrDataUri(
    String uri,
    Duration timeout,
  ) async {
    if (uri.startsWith('data:')) {
      final comma = uri.indexOf(',');
      if (comma > 0) {
        return ImageGenerationResult(
          bytes: base64Decode(uri.substring(comma + 1).trim()),
        );
      }
    }
    final bytes = await _downloadUrl(uri, timeout);
    return ImageGenerationResult(bytes: bytes);
  }

  /// 3. Gemini 原生图像（generateContent 多图参考）
  Future<ImageGenerationResult> _geminiNative(
    ImageGenerationProfile profile,
    ImageGenerationRequest request,
    Duration timeout,
  ) async {
    final base = _trimBase(profile.baseUrl);
    final model = profile.modelId.trim().isEmpty
        ? profile.protocol.defaultModelId
        : profile.modelId.trim();
    final parts = <Map<String, Object?>>[
      {'text': request.prompt},
      for (final ref in request.references)
        {
          'inlineData': {
            'mimeType': ref.mimeType,
            'data': base64Encode(ref.bytes),
          },
        },
    ];
    final uri = Uri.parse('$base/models/$model:generateContent');
    final resp = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            if (profile.apiKey.trim().isNotEmpty)
              'x-goog-api-key': profile.apiKey.trim(),
          },
          body: jsonEncode({
            'contents': [
              {'role': 'user', 'parts': parts},
            ],
            'generationConfig': {
              'responseModalities': ['IMAGE', 'TEXT'],
              'imageConfig': {'aspectRatio': request.aspectRatio.id},
            },
          }),
        )
        .timeout(timeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwHttpStatus(resp.statusCode, resp.body);
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is Map) {
      final candidates = decoded['candidates'];
      if (candidates is List && candidates.isNotEmpty) {
        final content = (candidates.first as Map?)?['content'];
        final respParts = (content as Map?)?['parts'];
        final extracted = await _extractImageFromAny(respParts, timeout);
        if (extracted != null) return extracted;
      }
    }
    throw const ImageGenerationFailure(
      ImageGenerationFailureKind.invalidResponse,
      'Gemini 响应中未找到生成的图像数据',
    );
  }

  /// 4. 火山方舟 / 豆包 Seedream（支持 image 多参考图数组）
  Future<ImageGenerationResult> _volcengineSeedream(
    ImageGenerationProfile profile,
    ImageGenerationRequest request,
    Duration timeout,
  ) async {
    final base = _trimBase(profile.baseUrl);
    final model = profile.modelId.trim().isEmpty
        ? profile.protocol.defaultModelId
        : profile.modelId.trim();
    final body = <String, Object?>{
      'model': model,
      'prompt': request.prompt,
      'size': '${request.aspectRatio.width}x${request.aspectRatio.height}',
      'response_format': 'b64_json',
      'watermark': false,
    };
    if (request.references.isNotEmpty) {
      final refs = [
        for (final ref in request.references)
          'data:${ref.mimeType};base64,${base64Encode(ref.bytes)}',
      ];
      body['image'] = refs.length == 1 ? refs.first : refs;
    }
    final resp = await _client
        .post(
          Uri.parse('$base/images/generations'),
          headers: _bearerHeaders(profile),
          body: jsonEncode(body),
        )
        .timeout(timeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwHttpStatus(resp.statusCode, resp.body);
    }
    return _parseOpenAiImageData(resp.body, timeout);
  }

  /// 5. NovelAI（返回 zip 压缩包，解压首张 PNG）
  Future<ImageGenerationResult> _novelAi(
    ImageGenerationProfile profile,
    ImageGenerationRequest request,
    Duration timeout,
  ) async {
    final base = _trimBase(profile.baseUrl);
    final model = profile.modelId.trim().isEmpty
        ? profile.protocol.defaultModelId
        : profile.modelId.trim();
    final seed = request.seed ?? math.Random().nextInt(1 << 30);
    final params = <String, Object?>{
      'width': request.aspectRatio.width,
      'height': request.aspectRatio.height,
      'scale': 5.5,
      'sampler': 'k_euler_ancestral',
      'steps': 28,
      'n_samples': 1,
      'seed': seed,
      'negative_prompt': request.negativePrompt,
      'qualityToggle': true,
      'ucPreset': 0,
    };
    if (request.references.isNotEmpty) {
      params['reference_image_multiple'] = [
        for (final ref in request.references) base64Encode(ref.bytes),
      ];
      params['reference_information_extracted_multiple'] = [
        for (var i = 0; i < request.references.length; i++) 1.0,
      ];
      params['reference_strength_multiple'] = [
        for (var i = 0; i < request.references.length; i++) 0.6,
      ];
    }
    final resp = await _client
        .post(
          Uri.parse('$base/ai/generate-image'),
          headers: _bearerHeaders(profile),
          body: jsonEncode({
            'input': request.prompt,
            'model': model,
            'action': 'generate',
            'parameters': params,
          }),
        )
        .timeout(timeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwHttpStatus(resp.statusCode, resp.body);
    }
    final bodyBytes = resp.bodyBytes;
    final extracted = await Isolate.run<Uint8List?>(() {
      final archive = ZipDecoder().decodeBytes(bodyBytes);
      for (final file in archive.files) {
        if (file.isFile && file.content is List<int>) {
          return Uint8List.fromList(file.content as List<int>);
        }
      }
      return null;
    });
    if (extracted != null) {
      return ImageGenerationResult(bytes: extracted, seed: seed);
    }
    throw const ImageGenerationFailure(
      ImageGenerationFailureKind.invalidResponse,
      'NovelAI 响应压缩包中未包含图像文件',
    );
  }

  /// 6. ComfyUI（上传参考图 -> 占位符注入工作流 JSON -> 轮询 /history -> 下载 /view）
  Future<ImageGenerationResult> _comfyUi(
    ImageGenerationProfile profile,
    ImageGenerationRequest request,
    Duration timeout,
  ) async {
    final base = _trimBase(profile.baseUrl);
    final uploadedNames = <String>[];
    for (var i = 0; i < request.references.length; i++) {
      final ref = request.references[i];
      final upload = http.MultipartRequest(
        'POST',
        Uri.parse('$base/upload/image'),
      );
      if (profile.apiKey.trim().isNotEmpty) {
        upload.headers['Authorization'] = 'Bearer ${profile.apiKey.trim()}';
      }
      upload.fields['overwrite'] = 'true';
      upload.files.add(
        http.MultipartFile.fromBytes(
          'image',
          ref.bytes,
          filename:
              'nyx_ref_${DateTime.now().millisecondsSinceEpoch}_$i.${_extForMime(ref.mimeType)}',
        ),
      );
      final streamed = await _client.send(upload).timeout(timeout);
      final upResp = await http.Response.fromStream(streamed).timeout(timeout);
      if (upResp.statusCode >= 200 && upResp.statusCode < 300) {
        final upJson = jsonDecode(upResp.body);
        if (upJson is Map && upJson['name'] is String) {
          uploadedNames.add(upJson['name'] as String);
        }
      }
    }

    final seed = request.seed ?? math.Random().nextInt(1 << 30);
    var workflowText = profile.customWorkflowJson;
    final workflowName = profile.workflowName.trim();
    if (workflowName.isNotEmpty) {
      final file = workflowName.endsWith('.json')
          ? workflowName
          : '$workflowName.json';
      final workflowUri = Uri.parse(
        '$base/api/userdata/${Uri.encodeComponent('nyx/$file')}',
      );
      final wfResp = await _client
          .get(workflowUri, headers: _bearerHeaders(profile))
          .timeout(timeout);
      if (wfResp.statusCode < 200 || wfResp.statusCode >= 300) {
        throw ImageGenerationFailure(
          ImageGenerationFailureKind.invalidResponse,
          '无法从 ComfyUI 获取工作流 $workflowName（HTTP ${wfResp.statusCode}）',
        );
      }
      workflowText = utf8.decode(wfResp.bodyBytes);
    }
    if (workflowText.trim().isEmpty) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.invalidResponse,
        '未选择 ComfyUI 工作流',
      );
    }
    workflowText = workflowText
        .replaceAll('{{prompt}}', _jsonEscape(request.prompt))
        .replaceAll('{{negative}}', _jsonEscape(request.negativePrompt))
        .replaceAll('{{width}}', '${request.aspectRatio.width}')
        .replaceAll('{{height}}', '${request.aspectRatio.height}')
        .replaceAll('{{seed}}', '$seed');
    workflowText = workflowText.replaceAll(
      '{{ref_image_1_or_blank}}',
      _jsonEscape(
        uploadedNames.isNotEmpty ? uploadedNames.first : 'nyx_blank.png',
      ),
    );
    for (var i = 0; i < 4; i++) {
      final name = i < uploadedNames.length ? uploadedNames[i] : '';
      workflowText = workflowText.replaceAll(
        '{{ref_image_${i + 1}}}',
        _jsonEscape(name),
      );
    }
    final dynamic workflowObj = jsonDecode(workflowText);
    final queueResp = await _client
        .post(
          Uri.parse('$base/prompt'),
          headers: _bearerHeaders(profile),
          body: jsonEncode({'prompt': workflowObj}),
        )
        .timeout(timeout);
    if (queueResp.statusCode < 200 || queueResp.statusCode >= 300) {
      _throwHttpStatus(queueResp.statusCode, queueResp.body);
    }
    final queueJson = jsonDecode(queueResp.body);
    final promptId = (queueJson as Map?)?['prompt_id'] as String?;
    if (promptId == null || promptId.isEmpty) {
      throw const ImageGenerationFailure(
        ImageGenerationFailureKind.invalidResponse,
        'ComfyUI 未返回 prompt_id',
      );
    }

    final deadline = DateTime.now().add(timeout);
    final authHeaders = _authHeaders(profile);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final histResp = await _client
          .get(Uri.parse('$base/history/$promptId'), headers: authHeaders)
          .timeout(const Duration(seconds: 15));
      if (histResp.statusCode != 200) continue;
      final histJson = jsonDecode(histResp.body);
      if (histJson is! Map || !histJson.containsKey(promptId)) continue;
      final item = histJson[promptId];
      final outputs = (item as Map?)?['outputs'];
      if (outputs is! Map) continue;
      for (final nodeOut in outputs.values) {
        final images = (nodeOut as Map?)?['images'];
        if (images is List && images.isNotEmpty && images.first is Map) {
          final imgMap = (images.first as Map).cast<String, Object?>();
          final filename = imgMap['filename'] as String?;
          if (filename == null || filename.isEmpty) continue;
          final subfolder = (imgMap['subfolder'] as String?) ?? '';
          final type = (imgMap['type'] as String?) ?? 'output';
          final viewUri = Uri.parse('$base/view').replace(
            queryParameters: {
              'filename': filename,
              'subfolder': subfolder,
              'type': type,
            },
          );
          final imgResp = await _client
              .get(viewUri, headers: authHeaders)
              .timeout(timeout);
          if (imgResp.statusCode >= 200 && imgResp.statusCode < 300) {
            return ImageGenerationResult(bytes: imgResp.bodyBytes, seed: seed);
          }
        }
      }
    }
    throw const ImageGenerationFailure(
      ImageGenerationFailureKind.network,
      'ComfyUI 工作流等待出图超时',
    );
  }

  /// 7. SD WebUI（A1111 / Forge）
  Future<ImageGenerationResult> _sdWebUi(
    ImageGenerationProfile profile,
    ImageGenerationRequest request,
    Duration timeout,
  ) async {
    final base = _trimBase(profile.baseUrl);
    final seed = request.seed ?? -1;
    final hasRef = request.references.isNotEmpty;
    final endpoint = hasRef ? '$base/sdapi/v1/img2img' : '$base/sdapi/v1/txt2img';
    final body = <String, Object?>{
      'prompt': request.prompt,
      'negative_prompt': request.negativePrompt,
      'width': request.aspectRatio.width,
      'height': request.aspectRatio.height,
      'steps': 28,
      'cfg_scale': 7.0,
      'seed': seed,
      if (hasRef) ...{
        'init_images': [base64Encode(request.references.first.bytes)],
        'denoising_strength': 0.55,
      },
    };
    final resp = await _client
        .post(
          Uri.parse(endpoint),
          headers: _bearerHeaders(profile),
          body: jsonEncode(body),
        )
        .timeout(timeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwHttpStatus(resp.statusCode, resp.body);
    }
    final decoded = jsonDecode(resp.body);
    final images = (decoded as Map?)?['images'];
    if (images is List && images.isNotEmpty && images.first is String) {
      return ImageGenerationResult(
        bytes: base64Decode(images.first as String),
        seed: seed,
      );
    }
    throw const ImageGenerationFailure(
      ImageGenerationFailureKind.invalidResponse,
      'SD WebUI 响应中缺少 images 数据',
    );
  }

  static String _extForMime(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower.contains('png')) return 'png';
    if (lower.contains('webp')) return 'webp';
    return 'jpg';
  }

  static String _jsonEscape(String input) {
    final encoded = jsonEncode(input);
    return encoded.substring(1, encoded.length - 1);
  }
}
