// 在异步调用链内携带请求用途，供生成仓库写入用量账本时标注，无需改动各层生成接口。
import 'dart:async';

import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

final Object _usagePurposeKey = Object();

/// [body] 及其派生的异步回调中创建的生成都记为 [purpose]。
R runWithUsagePurpose<R>(UsagePurpose purpose, R Function() body) =>
    runZoned(body, zoneValues: {_usagePurposeKey: purpose});

/// 当前调用链标注的用途；未标注时为 null。
UsagePurpose? currentUsagePurpose() {
  final value = Zone.current[_usagePurposeKey];
  return value is UsagePurpose ? value : null;
}
