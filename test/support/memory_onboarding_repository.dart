// 提供内存引导状态测试替身，记录读写次数并模拟状态读取或保存失败。
import 'package:nyx/features/onboarding/domain/repositories/onboarding_repository.dart';

final class MemoryOnboardingRepository implements OnboardingRepository {
  MemoryOnboardingRepository({this.completed = false});

  bool completed;
  bool failRead = false;
  bool failSave = false;
  int readAttempts = 0;
  int saveAttempts = 0;

  @override
  Future<bool> hasCompleted() async {
    readAttempts++;
    if (failRead) throw const FormatException('test read failure');
    return completed;
  }

  @override
  Future<void> markCompleted() async {
    saveAttempts++;
    if (failSave) throw const FormatException('test save failure');
    completed = true;
  }
}
