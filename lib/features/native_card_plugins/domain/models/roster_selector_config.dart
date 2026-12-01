// 角色/团队选择插件的卡片配置模型：角色池、上场人数限制与编队变量的解析与校验。
import '../services/native_card_json.dart';

/// 角色池中的一名角色。
final class RosterMember {
  const RosterMember({
    required this.id,
    required this.name,
    this.role,
    this.tags = const [],
    this.summary,
    this.stats = const {},
    this.locked = false,
  });

  final String id;
  final String name;

  /// 定位，例如“治疗”“前排”。
  final String? role;
  final List<String> tags;
  final String? summary;

  /// 属性摘要，按声明顺序展示。
  final Map<String, String> stats;

  /// 锁定成员始终在场，不能移出队伍。
  final bool locked;
}

final class RosterSelectorConfig {
  const RosterSelectorConfig({
    required this.pool,
    required this.maxActive,
    this.minActive = 0,
    this.title = '编队',
    this.partyVariable = 'party_members',
    this.partyNamesVariable,
    this.promptHeader = '当前在场角色',
    this.defaultParty = const [],
  });

  static const maxPool = 64;

  final List<RosterMember> pool;
  final int maxActive;
  final int minActive;
  final String title;

  /// 以在场角色 ID 列表写入的会话变量。
  final String partyVariable;

  /// 可选：以在场角色名字列表写入的会话变量。
  final String? partyNamesVariable;
  final String promptHeader;
  final List<String> defaultParty;

  RosterMember? member(String id) {
    for (final member in pool) {
      if (member.id == id) return member;
    }
    return null;
  }

  Set<String> get lockedIds => {
    for (final member in pool)
      if (member.locked) member.id,
  };

  /// 角色池里出现过的定位与标签，供筛选使用，保持声明顺序。
  List<String> get filterTags {
    final tags = <String>{};
    for (final member in pool) {
      if (member.role case final role?) tags.add(role);
      tags.addAll(member.tags);
    }
    return tags.take(24).toList(growable: false);
  }

  static RosterSelectorConfig parse(Object? raw) {
    final json = readMap(raw) ?? (throw const FormatException('编队配置必须是对象'));
    final rawPool = json['pool'];
    if (rawPool is! List || rawPool.isEmpty || rawPool.length > maxPool) {
      throw const FormatException('角色池需要 1 到 $maxPool 名角色');
    }
    final seen = <String>{};
    final pool = [for (final item in rawPool) _member(item, seen)];
    final maxActive = readInt(json['maxActive'], min: 1, max: pool.length) ??
        (throw const FormatException('maxActive 需要是 1 到角色池人数之间的整数'));
    final minActive = json.containsKey('minActive')
        ? readInt(json['minActive'], min: 0, max: maxActive) ??
              (throw const FormatException('minActive 无效'))
        : 0;
    final locked = pool.where((member) => member.locked).length;
    if (locked > maxActive) {
      throw const FormatException('锁定角色数量超过 maxActive');
    }
    final partyVariable = json['partyVariable'] ?? 'party_members';
    final namesVariable = json['partyNamesVariable'];
    if (!isNativeCardVariableKey(partyVariable) ||
        (namesVariable != null && !isNativeCardVariableKey(namesVariable)) ||
        partyVariable == namesVariable) {
      throw const FormatException('partyVariable 或 partyNamesVariable 无效');
    }
    final defaults = <String>[
      for (final member in pool)
        if (member.locked) member.id,
    ];
    for (final value in readList(json['defaultParty'], maxPool)) {
      if (value is String && seen.contains(value) && !defaults.contains(value)) {
        defaults.add(value);
      }
    }
    return RosterSelectorConfig(
      pool: List.unmodifiable(pool),
      maxActive: maxActive,
      minActive: minActive,
      title: readText(json['title'], 40) ?? '编队',
      partyVariable: partyVariable as String,
      partyNamesVariable: namesVariable as String?,
      promptHeader: readText(json['promptHeader'], 40) ?? '当前在场角色',
      defaultParty: List.unmodifiable(defaults.take(maxActive)),
    );
  }

  static RosterMember _member(Object? raw, Set<String> seen) {
    final json = readMap(raw) ?? (throw const FormatException('角色池条目必须是对象'));
    final id = json['id'];
    final name = readText(json['name'], 40);
    if (!isNativeCardId(id) || !seen.add(id as String) || name == null) {
      throw const FormatException('角色池条目缺少唯一 id 或 name');
    }
    final stats = <String, String>{};
    final rawStats = readMap(json['stats']);
    if (rawStats != null) {
      for (final entry in rawStats.entries.take(12)) {
        final key = readText(entry.key, 24);
        final value = entry.value;
        if (key == null || (value is! String && value is! num && value is! bool)) {
          continue;
        }
        stats[key] = readText(displayValue(value), 40) ?? '—';
      }
    }
    return RosterMember(
      id: id,
      name: name,
      role: readText(json['role'], 24),
      tags: List.unmodifiable([
        for (final tag in readList(json['tags'], 8))
          ?readText(tag, 16),
      ]),
      summary: readText(json['summary'], 600),
      stats: Map.unmodifiable(stats),
      locked: json['locked'] == true,
    );
  }
}
