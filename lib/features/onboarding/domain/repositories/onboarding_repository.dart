// 定义独立于缓存、角色与凭据的首次引导完成状态读写接口。
/// First-use completion is independent of cache, characters and credentials.
abstract interface class OnboardingRepository {
  Future<bool> hasCompleted();
  Future<void> markCompleted();
}
