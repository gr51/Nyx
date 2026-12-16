// 统一工坊表单和目录持久化的数量、字段长度与身份约束。
abstract final class ResourceCatalogLimits {
  static const resourcesPerKind = 128;
  static const entries = 1000;
  static const keys = 64;
  static const keyLength = 256;
  static const name = 96;
  static const prompts = 256;
  static const promptContent = 32768;
  static const contextTokens = 2000000;

  /// All prompt text of one preset together.
  static const presetContent = 262144;
  static const presetHeading = 512;
  static const entryContent = 32768;

  /// All entry text of one worldbook together.
  static const worldbookContent = 4 * 1024 * 1024;
  static const worldbookSource = 8 * 1024 * 1024;
  static const worldbookSources = 16 * 1024 * 1024;
  static const worldbookSourceNodes = 100000;
  static const pattern = 4096;
  static const replacement = 512 * 1024;
  static const trimStrings = 32;
  static const trimString = 256;

  /// How far back a rule's depth limits may reach.
  static const regexDepth = 9999;
  static const regexSourceBytes = 1024 * 1024;
  static const regexImportBytes = 2 * 1024 * 1024;
  static const regexSourceDepth = 24;
  static const regexSourceItems = 1024;
  static const sample = 4096;
  static const phrase = 4096;
  static const revision = 0x1fffffffffffff;

  static final _id = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,95}$');
  static final _controls = RegExp(r'[\x00-\x1f\x7f]');
  static bool validId(String value) => _id.stringMatch(value) == value;
  static bool validLabel(String value, int max) =>
      value.length <= max && validStoredLabel(value);

  /// Imported labels retain their full text; form limits are editor-only.
  static bool validStoredLabel(String value) =>
      value.trim().isNotEmpty && !value.contains(_controls);
}
