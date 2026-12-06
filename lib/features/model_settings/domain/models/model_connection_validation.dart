// 统一规范化模型连接字段与自定义请求参数，限制不安全配置并冻结参数。
import 'model_connection.dart';
import 'model_connection_failure.dart';
import 'model_protocol.dart';
import 'model_request_parameters_validation.dart';

/// Validation shared by the form, encrypted persistence and model discovery.
abstract final class ModelConnectionValidation {
  static const maxModelIdLength = 256;
  static const maxApiKeyLength = 8192;
  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
  static final _modelId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:/@+\-]*$');
  static final _hostLabel = RegExp(r'^[a-z0-9](?:[a-z0-9\-]*[a-z0-9])?$');

  static ModelConnection normalize(ModelConnection connection) =>
      ModelConnection(
        baseUrl: normalizeBaseUrl(connection.baseUrl),
        apiKey: normalizeApiKey(connection.apiKey),
        modelId: normalizeModelId(connection.modelId),
        headers: ModelRequestParametersValidation.normalizeHeaders(
          connection.headers,
        ),
        extraBody: ModelRequestParametersValidation.normalizeExtraBody(
          connection.extraBody,
        ),
        protocol: connection.protocol,
        reasoningEffort: connection.reasoningEffort,
        thinkingMode: connection.thinkingMode,
        defaultUserAgent: connection.defaultUserAgent,
        streaming: connection.streaming,
        requestTimeoutSeconds: connection.requestTimeoutSeconds,
      );

  static String normalizeBaseUrl(String value) {
    const invalid = ModelConnectionFailure(
      ModelConnectionFailureKind.invalidAddress,
    );
    if (value.length > 2048 || _controls.hasMatch(value)) throw invalid;
    final address = value.trim();
    if (address.isEmpty || RegExp(r'\s|\\').hasMatch(address)) throw invalid;
    try {
      // Uri canonicalizes dot segments; check the original path first.
      final pathStart = address.indexOf('/', address.indexOf('://') + 3);
      if (pathStart >= 0 && !_validPath(address.substring(pathStart))) {
        throw invalid;
      }
      final uri = Uri.tryParse(address);
      if (uri == null ||
          !uri.hasAuthority ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty ||
          uri.authority.contains('@') ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          uri.port < 1 ||
          uri.port > 65535 ||
          !_validHost(uri.host) ||
          _unsafeHost(uri.host) ||
          !_validPath(uri.path)) {
        throw invalid;
      }
      // Never send an Authorization header over public cleartext HTTP. Private
      // hosts must be literal IP addresses (or localhost), not DNS guesses.
      if (uri.scheme == 'http' && !_privateHost(uri.host)) {
        throw const ModelConnectionFailure(
          ModelConnectionFailureKind.insecureRemoteAddress,
        );
      }
      return uri
          .replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''))
          .toString();
    } on ModelConnectionFailure {
      rethrow;
    } catch (_) {
      throw invalid;
    }
  }

  static Uri modelsUri(
    String baseUrl, {
    ModelProtocol protocol = ModelProtocol.openAiChat,
  }) {
    final normalized = normalizeBaseUrl(baseUrl);
    final path = Uri.parse(normalized).path;
    final version = switch (protocol) {
      ModelProtocol.openAiChat => '',
      ModelProtocol.anthropicMessages => path.endsWith('/v1') ? '' : '/v1',
      ModelProtocol.geminiGenerateContent =>
        path.endsWith('/v1beta') || path.endsWith('/v1') ? '' : '/v1beta',
    };
    return Uri.parse('$normalized$version/models');
  }

  /// Untrusted portable configurations cannot opt into local network access.
  /// Explicit local connections and same-device backups use normalizeBaseUrl.
  static String normalizePublicBaseUrl(String value) {
    final normalized = normalizeBaseUrl(value);
    final host = _unbracket(Uri.parse(normalized).host)
        .toLowerCase()
        .replaceFirst(RegExp(r'\.$'), '');
    if (_privateHost(host) ||
        !host.contains('.') && !host.contains(':') ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal')) {
      throw const ModelConnectionFailure(
        ModelConnectionFailureKind.invalidAddress,
      );
    }
    return normalized;
  }

  static bool _validPath(String path) {
    final decoded = Uri.decodeComponent(path);
    return !_controls.hasMatch(decoded) &&
        !decoded.contains('\\') &&
        !decoded.split('/').any((part) => part == '.' || part == '..');
  }

  static bool _unsafeHost(String value) {
    final host = _unbracket(value)
        .toLowerCase()
        .replaceFirst(RegExp(r'\.$'), '');
    if (host == 'metadata.google.internal' || host == 'instance-data') {
      return true;
    }
    final ipv4 = _ipv4(host);
    if (ipv4 != null) return _unsafeIpv4(ipv4);
    if (!host.contains(':')) {
      // Reject numeric aliases interpreted as IPs by some HTTP/DNS stacks.
      return host
          .split('.')
          .any((label) => RegExp(r'^0x[0-9a-f]+$').hasMatch(label));
    }
    final bytes = Uri.parseIPv6Address(host);
    if (bytes.every((byte) => byte == 0) ||
        bytes[0] == 0xff ||
        bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) {
      return true;
    }
    if (bytes.take(10).every((byte) => byte == 0) &&
        bytes[10] == 0xff &&
        bytes[11] == 0xff) {
      return _unsafeIpv4(bytes.sublist(12));
    }
    // Deprecated IPv4-compatible IPv6 addresses have inconsistent routing.
    return bytes.take(12).every((byte) => byte == 0) &&
        !(bytes.take(15).every((byte) => byte == 0) && bytes[15] == 1);
  }

  static bool _unsafeIpv4(List<int> bytes) =>
      bytes[0] == 0 ||
      bytes[0] >= 224 ||
      bytes[0] == 169 && bytes[1] == 254 ||
      bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127 ||
      bytes[0] == 198 && (bytes[1] == 18 || bytes[1] == 19);

  static String normalizeApiKey(String value) {
    const invalid = ModelConnectionFailure(
      ModelConnectionFailureKind.invalidApiKey,
    );
    // Check before trimming so pasted newlines cannot silently enter a header.
    if (value.length > maxApiKeyLength || _controls.hasMatch(value)) {
      throw invalid;
    }
    final key = value.trim();
    if (key.runes.any((rune) => rune < 0x21 || rune > 0x7e)) throw invalid;
    return key;
  }

  static String normalizeModelId(String value) {
    if (_controls.hasMatch(value)) {
      throw const ModelConnectionFailure(
        ModelConnectionFailureKind.invalidModelId,
      );
    }
    final id = value.trim();
    if (id.isEmpty || id.length > maxModelIdLength || !_modelId.hasMatch(id)) {
      throw const ModelConnectionFailure(
        ModelConnectionFailureKind.invalidModelId,
      );
    }
    return id;
  }

  static bool _validHost(String value) {
    final host = _unbracket(value).toLowerCase();
    if (host.contains(':')) {
      try {
        Uri.parseIPv6Address(host);
        return true;
      } catch (_) {
        return false;
      }
    }
    if (host.length > 253) return false;
    if (RegExp(r'^[0-9.]+$').hasMatch(host)) return _ipv4(host) != null;
    final labels = host.replaceFirst(RegExp(r'\.$'), '').split('.');
    return labels.every(
      (label) => label.length <= 63 && _hostLabel.hasMatch(label),
    );
  }

  static bool _privateHost(String value) {
    final host = _unbracket(value).toLowerCase();
    if (host == 'localhost') return true;
    final ipv4 = _ipv4(host);
    if (ipv4 != null) return _privateIpv4(ipv4);
    if (!host.contains(':')) return false;
    try {
      final bytes = Uri.parseIPv6Address(host);
      if (bytes.take(15).every((byte) => byte == 0) && bytes[15] == 1) {
        return true;
      }
      if ((bytes[0] & 0xfe) == 0xfc) return true; // IPv6 private LAN (ULA).
      if (bytes.take(10).every((byte) => byte == 0) &&
          bytes[10] == 0xff &&
          bytes[11] == 0xff) {
        return _privateIpv4(bytes.sublist(12));
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  static String _unbracket(String host) =>
      host.startsWith('[') && host.endsWith(']')
      ? host.substring(1, host.length - 1)
      : host;

  static List<int>? _ipv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return null;
    final bytes = <int>[];
    for (final part in parts) {
      if (!RegExp(r'^[0-9]{1,3}$').hasMatch(part) ||
          (part.length > 1 && part.startsWith('0'))) {
        return null;
      }
      final value = int.tryParse(part);
      if (value == null || value > 255) return null;
      bytes.add(value);
    }
    return bytes;
  }

  static bool _privateIpv4(List<int> bytes) =>
      bytes[0] == 127 ||
      bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168);
}
