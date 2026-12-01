// 从卡片变量中的 `nyxPhone` 对象读取小手机配置，字段逐项校验，无效或缺失时回到默认模板。
import '../models/phone_config.dart';
import '../models/phone_state.dart';
import 'phone_state_codec.dart';

abstract final class PhoneConfigCodec {
  /// 卡片在角色变量或会话变量中声明配置所用的键。
  static const variableKey = 'nyxPhone';
  static final _hex = RegExp(r'^#?([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$');

  /// 会话变量优先于角色变量；两处都没有时使用 [PhoneConfig.fallback]。
  static PhoneConfig resolve(
    Map<String, Object?> chatScope,
    Map<String, Object?> characterScope,
  ) =>
      decode(chatScope[variableKey]) ??
      decode(characterScope[variableKey]) ??
      PhoneConfig.fallback;

  static PhoneConfig? decode(Object? raw) {
    if (raw is! Map) return null;
    final contacts = <PhoneContactSeed>[];
    final rawContacts = raw['contacts'];
    if (rawContacts is List) {
      for (final item in rawContacts.whereType<Map>().take(PhoneLimits.contacts)) {
        final seed = _seed(item);
        if (seed != null && !contacts.any((c) => c.id == seed.id)) contacts.add(seed);
      }
    }
    return PhoneConfig(
      title: _text(raw['title'], PhoneLimits.nameLength) ?? '小手机',
      ownerName: _text(raw['owner'], PhoneLimits.nameLength) ?? '我',
      accentColor: color(raw['accent']),
      contacts: contacts.isEmpty ? PhoneConfig.fallback.contacts : contacts,
      autoInject: raw['autoInject'] != false,
    );
  }

  /// 接受 `#RRGGBB`、`#AARRGGBB` 或整数 ARGB。
  static int? color(Object? raw) {
    if (raw is int && raw >= 0 && raw <= 0xFFFFFFFF) return raw;
    if (raw is! String) return null;
    final match = _hex.firstMatch(raw.trim());
    if (match == null) return null;
    final hex = match[1]!;
    final value = int.parse(hex, radix: 16);
    return hex.length == 6 ? 0xFF000000 | value : value;
  }

  static String? _text(Object? value, int limit) {
    if (value is! String) return null;
    final text = PhoneStateCodec.clean(value, limit);
    return text.isEmpty ? null : text;
  }

  static String? _key(Object? value) {
    final text = _text(value, PhoneLimits.variableKeyLength);
    return text == null || text.contains(' ') ? null : text;
  }

  static PhoneContactSeed? _seed(Map<Object?, Object?> json) {
    final name = _text(json['name'], PhoneLimits.nameLength);
    if (name == null) return null;
    final rawId = json['id'];
    final id = PhoneStateCodec.validId(rawId) ? rawId as String : null;
    if (id == null) return null;
    final avatar = _text(json['avatar'], 2);
    return PhoneContactSeed(
      id: id,
      name: name,
      note: _text(json['note'], PhoneLimits.noteLength) ?? '',
      avatarLabel: avatar,
      avatarColor: color(json['color']),
      online: json['online'] != false,
      variableKey: _key(json['var'] ?? json['affinityVar']),
      statusKey: _key(json['statusVar']),
    );
  }
}
