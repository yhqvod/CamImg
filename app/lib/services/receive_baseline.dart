/// 「本次已接收 N 张」的基线判定。
///
/// 接收页用「启动那一刻目录里已有的文件」当基线，之后只数新增。这条规则
/// 有两个容易写错的岔口，所以单独拎出来测：
///
/// 1. **冷启动**：接收服务是前台服务，App 被杀掉后台还在收照片。重进 App
///    时页面是新建的，内存里的基线没了；若此时仍按「接着上次数」处理，
///    基线就是空集，目录里**所有历史照片**都会被算成「本次已接收」——
///    用户看到的是一进来就 300 多张。
/// 2. **换目录**：`incoming/` 的位置理论上固定，但用户换过存储卷或版本
///    迁移后可能变。基线只对拍它的那个目录有意义，换了必须重拍，否则
///    新目录里的每一张都算新增。
///
/// 因此：只有在「同一个进程、同一个目录、已经拍过基线」时才续用缓存。
bool shouldResetReceiveBaseline({
  required bool reset,
  required Set<String>? cache,
  required String? cacheDir,
  required String dir,
}) {
  if (reset) return true;
  if (cache == null) return true;
  return cacheDir != dir;
}
