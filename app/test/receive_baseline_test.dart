import 'package:camimg/services/receive_baseline.dart';
import 'package:flutter_test/flutter_test.dart';

/// 「本次已接收 N 张」的基线规则。
///
/// 这一组只测一件事：**什么时候必须重拍基线**。重拍晚了（续用了空基线），
/// 目录里的历史照片会整片算成新增——用户看到的是「刚启动就收到 300 多张」，
/// 而这类数字错误不会崩、不会报错，只能靠这条规则本身钉住。
void main() {
  const dir = '/data/user/0/com.camimg.camimg/files/incoming';

  test('用户点了「启动接收」：一定重拍', () {
    expect(
      shouldResetReceiveBaseline(
        reset: true,
        cache: {'$dir/a.jpg'},
        cacheDir: dir,
        dir: dir,
      ),
      isTrue,
    );
  });

  test('冷启动（进程里没有基线）：一定重拍', () {
    // 接收服务是前台服务，App 被杀后还在收照片。重进时 State 新建、
    // static 缓存为 null，若不重拍，`_baseline` 为空集 → 全部历史照片
    // 都被算成本次新增。
    expect(
      shouldResetReceiveBaseline(
        reset: false,
        cache: null,
        cacheDir: null,
        dir: dir,
      ),
      isTrue,
    );
  });

  test('页面重建（切走再回来）：续用基线，不重拍', () {
    // 这是「离开接收页再回来」的正常路径：数字要接着刚才的往下走，
    // 不能掉回 0——那时用户正盯着相机一张张传。
    expect(
      shouldResetReceiveBaseline(
        reset: false,
        cache: {'$dir/a.jpg', '$dir/b.jpg'},
        cacheDir: dir,
        dir: dir,
      ),
      isFalse,
    );
  });

  test('接收目录变了：重拍（旧基线只对旧目录有意义）', () {
    expect(
      shouldResetReceiveBaseline(
        reset: false,
        cache: {'/old/place/a.jpg'},
        cacheDir: '/old/place',
        dir: dir,
      ),
      isTrue,
    );
  });

  test('空基线也算「有基线」：空目录启动时不该每帧重拍', () {
    // `cache` 是空集 ≠ 没有基线。空目录启动（最常见的第一轮）拍出来的
    // 就是一个空集，此时绝不能判成「没拍过」，否则每 1.5 秒重拍一次，
    // 永远数不到新照片。
    expect(
      shouldResetReceiveBaseline(
        reset: false,
        cache: const <String>{},
        cacheDir: dir,
        dir: dir,
      ),
      isFalse,
    );
  });
}
