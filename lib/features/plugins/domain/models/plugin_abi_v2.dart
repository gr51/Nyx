// 定义 Stage 4/5 原生插件 ABI v2 清单、槽位枚举、声明式设置字段与槽位贡献描述模型。
import 'dart:async';
import 'dart:convert';

import '../../../../core/storage/strict_json.dart';
import '../../../stories/domain/variables/variable_values.dart';
import 'plugin_package.dart';

/// Stage 5 原生插件可注册的 Flutter UI 宿主槽位。
enum PluginSlotId {
  messageAfterContent('messageAfterContent'),
  messageActionMenu('messageActionMenu'),
  composerLeading('composerLeading'),
  composerTrailing('composerTrailing'),
  composerToolbar('composerToolbar'),
  composerSuggestions('composerSuggestions'),
  chatAppBarActions('chatAppBarActions'),
  /// 当前会话原生卡的声明式状态 HUD；只接受宿主已校验的状态快照。
  chatStatusHud('chatStatusHud'),
  /// 单条消息正文内的插件卡片，由消息渲染宿主挂载。
  messageInlineCard('messageInlineCard'),
  chatOverlay('chatOverlay'),
  /// 当前剧情舞台上的插件浮层，由舞台宿主挂载。
  stageOverlay('stageOverlay'),
  pluginPage('pluginPage'),
  pluginSettings('pluginSettings');

  const PluginSlotId(this.id);

  final String id;

  static PluginSlotId? tryParse(String raw) {
    for (final value in values) {
      if (value.id == raw || value.name == raw) {
        return value;
      }
    }
    return null;
  }
}

/// 声明式插件设置项控件类型。
enum PluginSettingFieldType {
  toggle('toggle'),
  text('text'),
  number('number'),
  select('select'),
  slider('slider');

  const PluginSettingFieldType(this.id);

  final String id;

  static PluginSettingFieldType? tryParse(String raw) {
    for (final value in values) {
      if (value.id == raw || value.name == raw) {
        return value;
      }
    }
    return null;
  }
}

/// 单个声明式插件设置字段定义。
final class PluginSettingField {
  PluginSettingField({
    required this.key,
    required this.label,
    this.description,
    required this.type,
    this.defaultValue,
    Iterable<String> options = const [],
    this.min,
    this.max,
  }) : options = List.unmodifiable(options);

  final String key;
  final String label;
  final String? description;
  final PluginSettingFieldType type;
  final Object? defaultValue;
  final List<String> options;
  final double? min;
  final double? max;

  bool isValidValue(Object? value) {
    if (value == null) return true;
    switch (type) {
      case PluginSettingFieldType.toggle:
        return value is bool;
      case PluginSettingFieldType.text:
        return value is String;
      case PluginSettingFieldType.number:
        if (value is! num || !value.isFinite) return false;
        if (min != null && value < min!) return false;
        if (max != null && value > max!) return false;
        return true;
      case PluginSettingFieldType.select:
        if (value is! String) return false;
        return options.isEmpty || options.contains(value);
      case PluginSettingFieldType.slider:
        if (value is! num || !value.isFinite) return false;
        final lower = min ?? 0.0;
        final upper = max ?? 1.0;
        return value >= lower && value <= upper;
    }
  }

  void validateSchema() {
    if (key.trim().isEmpty || key.length > 64) {
      throw const PluginPackageException('manifest_v2', '设置字段 key 无效');
    }
    if (label.trim().isEmpty || label.length > 120) {
      throw PluginPackageException('manifest_v2', '设置字段 $key 缺少标题');
    }
    if (type == PluginSettingFieldType.select && options.isEmpty) {
      throw PluginPackageException('manifest_v2', '下拉字段 $key 必须提供 options');
    }
    if (type == PluginSettingFieldType.select &&
        options.toSet().length != options.length) {
      throw PluginPackageException('manifest_v2', '下拉字段 $key 存在重复选项');
    }
    if (min != null && (!min!.isFinite)) {
      throw PluginPackageException('manifest_v2', '字段 $key 的 min 无效');
    }
    if (max != null && (!max!.isFinite)) {
      throw PluginPackageException('manifest_v2', '字段 $key 的 max 无效');
    }
    if (min != null && max != null && min! > max!) {
      throw PluginPackageException('manifest_v2', '字段 $key 的 min 不能大于 max');
    }
    if (type == PluginSettingFieldType.slider) {
      final lower = min ?? 0.0;
      final upper = max ?? 1.0;
      if (lower >= upper) {
        throw PluginPackageException('manifest_v2', '滑块字段 $key 的范围无效');
      }
    }
    if (!isValidValue(defaultValue)) {
      throw PluginPackageException('manifest_v2', '字段 $key 的默认值与类型不匹配');
    }
  }

  Map<String, Object?> toJson() => {
    'key': key,
    'label': label,
    if (description != null) 'description': description,
    'type': type.id,
    if (defaultValue != null) 'defaultValue': defaultValue,
    if (options.isNotEmpty) 'options': options,
    if (min != null) 'min': min,
    if (max != null) 'max': max,
  };

  static PluginSettingField fromJson(Map<String, Object?> json) {
    final key = json['key'];
    final label = json['label'];
    final description = json['description'];
    final rawType = json['type'];
    if (key is! String || label is! String || rawType is! String) {
      throw const PluginPackageException('manifest_v2', '设置字段缺少必填属性');
    }
    if (description != null && description is! String) {
      throw const PluginPackageException(
        'manifest_v2',
        '设置字段 description 类型无效',
      );
    }
    final type = PluginSettingFieldType.tryParse(rawType);
    if (type == null) {
      throw PluginPackageException('manifest_v2', '不支持的设置字段类型: $rawType');
    }
    final rawOptions = json['options'];
    final options = <String>[];
    if (rawOptions != null) {
      if (rawOptions is! List || rawOptions.any((item) => item is! String)) {
        throw PluginPackageException(
          'manifest_v2',
          '字段 $key 的 options 必须是字符串列表',
        );
      }
      options.addAll(rawOptions.cast<String>());
    }
    final rawMin = json['min'];
    final rawMax = json['max'];
    if (rawMin != null && rawMin is! num) {
      throw PluginPackageException('manifest_v2', '字段 $key 的 min 必须是数字');
    }
    if (rawMax != null && rawMax is! num) {
      throw PluginPackageException('manifest_v2', '字段 $key 的 max 必须是数字');
    }
    final field = PluginSettingField(
      key: key,
      label: label,
      description: description as String?,
      type: type,
      defaultValue: json['defaultValue'],
      options: options,
      min: (rawMin as num?)?.toDouble(),
      max: (rawMax as num?)?.toDouble(),
    );
    field.validateSchema();
    return field;
  }
}

/// 插件在 ABI v2 下声明的槽位、设置结构、权限及依赖贡献清单。
final class PluginContributionManifest {
  PluginContributionManifest({
    Iterable<PluginSlotId> slots = const {},
    Iterable<PluginSettingField> settingsSchema = const [],
    Iterable<String> permissions = const {},
    Map<String, String> dependencies = const {},
  }) : slots = Set.unmodifiable(slots),
       settingsSchema = List.unmodifiable(settingsSchema),
       permissions = Set.unmodifiable(permissions),
       dependencies = Map.unmodifiable(Map<String, String>.from(dependencies));

  static const maxSettingsFields = 128;

  final Set<PluginSlotId> slots;
  final List<PluginSettingField> settingsSchema;
  final Set<String> permissions;
  final Map<String, String> dependencies;

  void validate() {
    if (settingsSchema.length > maxSettingsFields) {
      throw const PluginPackageException('manifest_v2', '插件设置字段过多');
    }
    final seenKeys = <String>{};
    for (final field in settingsSchema) {
      field.validateSchema();
      if (!seenKeys.add(field.key)) {
        throw PluginPackageException('manifest_v2', '存在重复设置字段: ${field.key}');
      }
    }
    for (final permission in permissions) {
      if (permission.trim().isEmpty ||
          permission.length > 128 ||
          permission.runes.any((r) => r < 32 || r == 127)) {
        throw PluginPackageException('manifest_v2', '无效的权限声明: $permission');
      }
    }
    for (final entry in dependencies.entries) {
      if (!PluginManifestV2.isValidPluginId(entry.key) ||
          entry.value.trim().isEmpty ||
          entry.value.length > 64) {
        throw PluginPackageException('manifest_v2', '无效的插件依赖声明: ${entry.key}');
      }
    }
  }

  Map<String, Object?> toJson() => {
    'slots': slots.map((slot) => slot.id).toList(growable: false),
    'settingsSchema': settingsSchema
        .map((field) => field.toJson())
        .toList(growable: false),
    'permissions': permissions.toList(growable: false),
    'dependencies': dependencies,
  };

  static PluginContributionManifest fromJson(Map<String, Object?> json) {
    final rawSlots = json['slots'] ?? const <Object?>[];
    if (rawSlots is! List || rawSlots.any((item) => item is! String)) {
      throw const PluginPackageException(
        'manifest_v2',
        'contributions.slots 必须是字符串列表',
      );
    }
    final slots = <PluginSlotId>{};
    for (final raw in rawSlots.cast<String>()) {
      final slot = PluginSlotId.tryParse(raw);
      if (slot == null) {
        throw PluginPackageException('manifest_v2', '未知槽位: $raw');
      }
      slots.add(slot);
    }

    final rawSchema = json['settingsSchema'] ?? const <Object?>[];
    if (rawSchema is! List) {
      throw const PluginPackageException(
        'manifest_v2',
        'contributions.settingsSchema 必须是对象列表',
      );
    }
    final settingsSchema = <PluginSettingField>[];
    for (final item in rawSchema) {
      if (item is! Map<Object?, Object?>) {
        throw const PluginPackageException(
          'manifest_v2',
          'settingsSchema 条目必须是 JSON 对象',
        );
      }
      settingsSchema.add(
        PluginSettingField.fromJson(
          item.map((k, v) => MapEntry(k.toString(), v)),
        ),
      );
    }

    final rawPermissions = json['permissions'] ?? const <Object?>[];
    if (rawPermissions is! List ||
        rawPermissions.any((item) => item is! String)) {
      throw const PluginPackageException(
        'manifest_v2',
        'contributions.permissions 必须是字符串列表',
      );
    }

    final rawDependencies = json['dependencies'] ?? const <String, Object?>{};
    if (rawDependencies is! Map<Object?, Object?>) {
      throw const PluginPackageException(
        'manifest_v2',
        'contributions.dependencies 必须是对象',
      );
    }
    final dependencies = <String, String>{};
    for (final entry in rawDependencies.entries) {
      if (entry.key is! String || entry.value is! String) {
        throw const PluginPackageException(
          'manifest_v2',
          'contributions.dependencies 键值必须是字符串',
        );
      }
      dependencies[entry.key as String] = entry.value as String;
    }

    final manifest = PluginContributionManifest(
      slots: slots,
      settingsSchema: settingsSchema,
      permissions: rawPermissions.cast<String>(),
      dependencies: dependencies,
    );
    manifest.validate();
    return manifest;
  }
}

/// Nyx 原生插件 ABI v2 不可变清单与解析校验器。
final class PluginManifestV2 {
  PluginManifestV2({
    this.schemaVersion = currentSchemaVersion,
    this.abiVersion = currentAbiVersion,
    required this.id,
    required this.name,
    required this.version,
    required this.minAppVersion,
    PluginContributionManifest? contributions,
  }) : contributions = contributions ?? PluginContributionManifest();

  static const int currentSchemaVersion = 2;
  static const int currentAbiVersion = 2;

  static final _idPattern = RegExp(r'^[a-z][a-z0-9_-]{0,63}$');
  static final _reservedIds = RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$');
  static final _semverPattern = RegExp(
    r'^\d{1,5}\.\d{1,5}\.\d{1,5}(?:-[A-Za-z0-9.-]{1,32})?$',
  );

  final int schemaVersion;
  final int abiVersion;
  final String id;
  final String name;
  final String version;
  final String minAppVersion;
  final PluginContributionManifest contributions;

  static bool isValidPluginId(String value) =>
      _idPattern.hasMatch(value) && !_reservedIds.hasMatch(value);

  static bool isValidVersion(String value) => _semverPattern.hasMatch(value);

  void validate() {
    if (schemaVersion != currentSchemaVersion) {
      throw PluginPackageException(
        'abi_v2',
        '不支持的清单 schemaVersion: $schemaVersion',
      );
    }
    if (abiVersion != currentAbiVersion) {
      throw PluginPackageException('abi_v2', '不支持的插件 ABI 版本: $abiVersion');
    }
    if (!isValidPluginId(id)) {
      throw PluginPackageException('manifest_v2', '插件 ID 无效: $id');
    }
    if (name.trim().isEmpty ||
        name.length > 120 ||
        name.runes.any((r) => r < 32 || r == 127)) {
      throw const PluginPackageException('manifest_v2', '插件名称无效');
    }
    if (!isValidVersion(version)) {
      throw PluginPackageException('manifest_v2', '插件版本号无效: $version');
    }
    if (!isValidVersion(minAppVersion)) {
      throw PluginPackageException('manifest_v2', '最低应用版本号无效: $minAppVersion');
    }
    contributions.validate();
  }

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'abiVersion': abiVersion,
    'id': id,
    'name': name,
    'version': version,
    'minAppVersion': minAppVersion,
    'contributions': contributions.toJson(),
  };

  static PluginManifestV2 fromJson(Map<String, Object?> json) {
    final schemaVersion = json['schemaVersion'];
    final abiVersion = json['abiVersion'];
    final id = json['id'];
    final name = json['name'];
    final version = json['version'];
    final minAppVersion = json['minAppVersion'];
    if (schemaVersion is! int ||
        abiVersion is! int ||
        id is! String ||
        name is! String ||
        version is! String ||
        minAppVersion is! String) {
      throw const PluginPackageException('manifest_v2', 'v2 插件清单缺少或类型错误的必填字段');
    }
    final rawContributions = json['contributions'];
    final contributions = rawContributions == null
        ? PluginContributionManifest()
        : rawContributions is Map<Object?, Object?>
        ? PluginContributionManifest.fromJson(
            rawContributions.map((k, v) => MapEntry(k.toString(), v)),
          )
        : throw const PluginPackageException(
            'manifest_v2',
            'contributions 必须是 JSON 对象',
          );

    final manifest = PluginManifestV2(
      schemaVersion: schemaVersion,
      abiVersion: abiVersion,
      id: id,
      name: name,
      version: version,
      minAppVersion: minAppVersion,
      contributions: contributions,
    );
    manifest.validate();
    return manifest;
  }

  static PluginManifestV2 parseJson(String raw) {
    final Object? decoded;
    try {
      decoded = decodeStrictJsonText(raw, maxDepth: 32);
    } catch (_) {
      throw const PluginPackageException('manifest_v2', '插件清单不是有效的 JSON');
    }
    if (decoded is! Map<Object?, Object?>) {
      throw const PluginPackageException('manifest_v2', '插件清单根节点必须是 JSON 对象');
    }
    return fromJson(decoded.map((k, v) => MapEntry(k.toString(), v)));
  }
}

/// 原生插件向指定 Flutter 槽位注册的纯领域声明式 UI 贡献条目。
final class PluginSlotContribution {
  PluginSlotContribution({
    required this.contributionId,
    required this.pluginId,
    required this.slot,
    required this.label,
    this.subtitle,
    this.iconName,
    this.badge,
    this.priority = 0,
    this.enabled = true,
    this.visible = true,
    this.selected = false,
    Map<String, Object?> metadata = const {},
    this.onAction,
  }) : metadata = VariableValues(metadata).entries;

  final String contributionId;
  final String pluginId;
  final PluginSlotId slot;
  final String label;
  final String? subtitle;
  final String? iconName;
  final String? badge;
  final int priority;
  final bool enabled;
  final bool visible;
  final bool selected;
  final Map<String, Object?> metadata;
  final FutureOr<void> Function(Map<String, Object?> contextData)? onAction;

  PluginSlotContribution copyWith({
    String? label,
    String? subtitle,
    bool clearSubtitle = false,
    String? iconName,
    bool clearIconName = false,
    String? badge,
    bool clearBadge = false,
    int? priority,
    bool? enabled,
    bool? visible,
    bool? selected,
    Map<String, Object?>? metadata,
    FutureOr<void> Function(Map<String, Object?> contextData)? onAction,
  }) => PluginSlotContribution(
    contributionId: contributionId,
    pluginId: pluginId,
    slot: slot,
    label: label ?? this.label,
    subtitle: clearSubtitle ? null : (subtitle ?? this.subtitle),
    iconName: clearIconName ? null : (iconName ?? this.iconName),
    badge: clearBadge ? null : (badge ?? this.badge),
    priority: priority ?? this.priority,
    enabled: enabled ?? this.enabled,
    visible: visible ?? this.visible,
    selected: selected ?? this.selected,
    metadata: metadata ?? this.metadata,
    onAction: onAction ?? this.onAction,
  );
}
