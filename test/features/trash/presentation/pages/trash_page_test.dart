// 验证回收站窄屏大字、分类筛选、恢复失败保留、幂等操作与损坏文档重试。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';
import 'package:nyx/features/trash/presentation/pages/trash_page.dart';

void main() {
  late _Repository repository;
  setUp(() => repository = _Repository());

  testWidgets('320dp 两倍字体下所有分类可触达并可恢复', (tester) async {
    for (final category in TrashItemCategory.values) {
      await repository.moveToTrash(_item(category.name, category));
    }
    final restored = <String>[];
    await _pump(tester, repository, restore: (item) async {
      restored.add(item.id);
      return true;
    });
    for (final category in TrashItemCategory.values) {
      final filter = find.byKey(Key('trash-filter-${category.name}'));
      await tester.ensureVisible(filter);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      final action = find.byKey(Key('trash-restore-${category.name}'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(restored.last, category.name);
      expect(find.text('回收站为空'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    expect(await repository.list(), isEmpty);
  });

  for (final throws in [false, true]) {
    testWidgets('恢复${throws ? '抛错' : '返回失败'}时保留快照并可再次恢复', (tester) async {
      await repository.moveToTrash(_item('keep'));
      var calls = 0;
      await _pump(tester, repository, restore: (_) async {
        calls++;
        if (calls > 1) return true;
        if (throws) throw const FormatException('invalid payload');
        return false;
      });
      await tester.tap(find.byKey(const Key('trash-restore-keep')));
      await tester.pumpAndSettle();
      expect(await repository.list(), hasLength(1));
      expect(find.textContaining('恢复失败').evaluate().isNotEmpty || find.text('未能恢复，请重试').evaluate().isNotEmpty, isTrue);
      final action = find.byKey(const Key('trash-restore-keep'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(await repository.list(), isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('恢复尚未完成时忽略重复点击且不提前移除快照', (tester) async {
    await repository.moveToTrash(_item('once'));
    final done = Completer<bool>();
    var calls = 0;
    await _pump(tester, repository, restore: (_) {
      calls++;
      return done.future;
    });
    final action = find.byKey(const Key('trash-restore-once'));
    await tester.tap(action);
    await tester.tap(action);
    await tester.pump();
    expect(calls, 1);
    expect(repository.items.single.id, 'once');
    done.complete(true);
    await tester.pumpAndSettle();
    expect(await repository.takeForRestore('once'), isNull);
    expect(find.text('回收站为空'), findsOneWidget);
  });

  testWidgets('永久删除需确认，取消保留且重复删除安全', (tester) async {
    await repository.moveToTrash(_item('delete'));
    await _pump(tester, repository);
    expect(tester.widget<IconButton>(find.byKey(const Key('trash-restore-delete'))).onPressed, isNull);
    final action = find.byKey(const Key('trash-delete-delete'));
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await repository.list(), hasLength(1));
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '永久删除'));
    await tester.pumpAndSettle();
    expect(find.text('回收站为空'), findsOneWidget);
    expect(await repository.permanentlyDelete('delete'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('存储解析异常显示失败，修复后重试可读取', (tester) async {
    repository.corrupt = true;
    await _pump(tester, repository);
    expect(find.text('读取失败，请重试'), findsOneWidget);
    expect(repository.corrupt, isTrue);
    repository.corrupt = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('读取失败，请重试'), findsNothing);
    expect(find.text('回收站为空'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('兼容旧仓库时恢复抛错仍归还条目，归还失败可重试', (tester) async {
    final repo = _LegacyRepository();
    var calls = 0;
    await _pump(tester, repo, restore: (_) async {
      calls++;
      throw const FormatException('payload');
    });
    await tester.tap(find.byKey(const Key('trash-restore-legacy')));
    await tester.pumpAndSettle();
    expect(find.text('恢复失败，重试保留条目'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(repo.items.single.id, 'legacy');
    expect(calls, 1);
    expect(find.text('恢复失败，请重试'), findsOneWidget);
  });

  testWidgets('筛选的旧请求与旧错误不会覆盖当前分类', (tester) async {
    final repo = _DelayedRepository();
    await _pump(tester, repo);
    repo.delay = true;
    final first = find.byKey(const Key('trash-filter-session'));
    final latest = find.byKey(const Key('trash-filter-character'));
    await tester.ensureVisible(first);
    // 同一帧内连续切换筛选，旧请求晚于当前分类返回。
    await tester.tap(first);
    await tester.ensureVisible(latest);
    await tester.tap(latest);
    await tester.pump();
    repo.requests.last.complete([_item('latest', TrashItemCategory.character)]);
    await tester.pumpAndSettle();
    repo.requests.first.completeError(const FormatException('old result'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('trash-delete-latest')), findsOneWidget);
    expect(find.text('读取失败，请重试'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

TrashItem _item(String id, [TrashItemCategory category = TrashItemCategory.session]) => TrashItem(id: id, category: category, originalId: 'original-$id', title: '很长的回收站条目标题，用于验证窄屏和大号字体', deletedAt: DateTime.now().toUtc(), payload: const {'version': 1});

Future<void> _pump(WidgetTester tester, TrashRepository repo, {Future<bool> Function(TrashItem)? restore}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)), child: child!), home: TrashPage(repository: repo, onRestoreItem: restore)));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

class _LegacyRepository implements TrashRepository {
  final items = [_item('legacy')];
  bool failReturn = true;
  @override
  Future<int> cleanExpired({DateTime? now}) async => 0;
  @override
  Future<List<TrashItem>> list({TrashItemCategory? category}) async => List.of(items);
  @override
  Future<TrashItem> moveToTrash(TrashItem item) async {
    if (failReturn) {
      failReturn = false;
      throw StateError('write failed');
    }
    items.add(item);
    return item;
  }
  @override
  Future<bool> permanentlyDelete(String id) async => false;
  @override
  Future<TrashItem?> takeForRestore(String id) async => items.isEmpty ? null : items.removeAt(0);
}

class _Repository implements RecoverableTrashRepository {
  final items = <TrashItem>[];
  final restoring = <String>{};
  bool corrupt = false;
  void _check() { if (corrupt) throw const FormatException('invalid JSON'); }
  @override
  Future<int> cleanExpired({DateTime? now}) async { _check(); return 0; }
  @override
  Future<List<TrashItem>> list({TrashItemCategory? category}) async {
    _check();
    return items.where((item) => category == null || category == item.category).toList();
  }
  @override
  Future<TrashItem> moveToTrash(TrashItem item) async { items.add(item); return item; }
  @override
  Future<bool> permanentlyDelete(String id) async {
    final count = items.length;
    items.removeWhere((item) => item.id == id);
    return items.length != count;
  }
  @override
  Future<TrashItem?> takeForRestore(String id) async {
    final index = items.indexWhere((item) => item.id == id);
    return index < 0 ? null : items.removeAt(index);
  }
  @override
  Future<bool> restore(String id, Future<bool> Function(TrashItem) action) async {
    if (!restoring.add(id)) return false;
    try {
      final item = items.where((item) => item.id == id).firstOrNull;
      if (item == null || !await action(item)) return false;
      items.remove(item);
      return true;
    } finally { restoring.remove(id); }
  }
}

class _DelayedRepository extends _Repository {
  bool delay = false;
  final requests = <Completer<List<TrashItem>>>[];

  @override
  Future<List<TrashItem>> list({TrashItemCategory? category}) {
    if (!delay) return super.list(category: category);
    final request = Completer<List<TrashItem>>();
    requests.add(request);
    return request.future;
  }
}
