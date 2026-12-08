import 'package:camimg/adjust/face_warp.dart';
import 'package:flutter_test/flutter_test.dart';

import 'face_fixture.dart';

/// 面部整形算子的**方向**测试。
///
/// 这一层必须测，而且必须只测方向：位移的正确幅度是可以调的（系数从
/// 0.085 改成 0.10 不会有人发现），但方向错了整张脸就朝反方向变形，
/// 而画面上看起来仍然「像被修过」——最容易被当成「这个滑杆不好用」。
///
/// 位移语义（与着色器一致）：返回值是**采样坐标的偏移**，内容位移等于
/// 它的相反数。着色器做的是 `suv = suv + offset` 再取色，所以：
/// - 采样朝眼中心收 ⇒ 眼睛放大；
/// - 采样朝脸缘外取 ⇒ 脸变窄；
/// - **内容往上移 ⇒ 采样朝下（dy > 0）**。
///
/// v1.3.20 发现九个纵向算子把这一条写反了（正向拖满反而朝反方向变），
/// 所以下面的每条方向断言都按上面这三句写，不再用「看着像」的直觉。
void main() {
  final f = syntheticFeatures();
  FaceWarpGeometry geo({double aspect = 1.0}) =>
      FaceWarpGeometry(f, aspect: aspect);

  /// 只打开 [key] 一个算子，读其余一律 0。
  Offset delta(FaceWarpGeometry g, Offset p, String key, double amount) =>
      g.displace(p, (k) => k == key ? amount : 0);

  group('恒等与边界', () {
    test('所有参数为 0 时位移恒为零', () {
      final g = geo();
      for (final p in const [
        Offset(0.5, 0.46),
        Offset(0.33, 0.50),
        Offset(0.67, 0.50),
        Offset(0.50, 0.62),
      ]) {
        expect(g.displace(p, (_) => 0), Offset.zero);
      }
    });

    test('离脸很远的地方不受影响', () {
      // 「远处」不只是背景：头顶上方、肩膀、画面角落，都必须纹丝不动。
      // 整形泄漏到背景上，是一眼就能看出来的那种坏。
      final g = geo();
      for (final p in const [
        Offset(0.02, 0.02),
        Offset(0.98, 0.02),
        Offset(0.02, 0.98),
        Offset(0.98, 0.98),
        Offset(0.5, 0.95),
      ]) {
        for (final k in FaceWarpGeometry.keys) {
          expect(
            delta(g, p, k, 100).distance,
            lessThan(1e-4),
            reason: '$k 在 $p 处漏了位移',
          );
        }
      }
    });

    test('满强度叠加后位移仍在一张位移场装得下的范围内', () {
      // 超了编码范围就会被 8 位量化钳住，表现是「拖过某一点就没反应」。
      final g = geo();
      double all(String k) => 100;
      var worst = 0.0;
      for (var y = 0.0; y <= 1.0; y += 0.02) {
        for (var x = 0.0; x <= 1.0; x += 0.02) {
          final d = g.displace(Offset(x, y), all);
          if (d.distance > worst) worst = d.distance;
        }
      }
      expect(worst, lessThan(FaceWarpRaster.maxOffset),
          reason: '满强度位移 $worst 超出编码范围，会被量化钳住');
    });
  });

  group('方向', () {
    test('瘦脸：两侧采样朝外，脸缘因此内收', () {
      final g = geo();
      // 左侧脸缘朝左取（dx<0），右侧朝右取（dx>0）。
      expect(delta(g, const Offset(0.33, 0.50), 'slimFace', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.67, 0.50), 'slimFace', 100).dx,
          greaterThan(0));
    });

    test('瘦脸：中轴与鼻梁附近不动', () {
      // 从鼻翼内侧起才该有位移。中线一动，出来是「瘦脸把鼻子也瘦了」。
      final g = geo();
      final d = delta(g, const Offset(0.50, 0.50), 'slimFace', 100);
      expect(d.dx.abs(), lessThan(1e-4));
    });

    test('大眼：采样朝瞳孔收，眼睛因此变大', () {
      final g = geo();
      // 左眼中心右侧的点朝左取 ⇒ 中心的内容被推向右边 ⇒ 眼裂变宽。
      expect(delta(g, const Offset(0.42, 0.40), 'bigEyes', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.58, 0.40), 'bigEyes', 100).dx,
          greaterThan(0));
      // 竖直方向同理：上眼睑下方的点朝上取。
      expect(delta(g, const Offset(0.40, 0.42), 'bigEyes', 100).dy,
          lessThan(0));
    });

    test('脸宽：正值加宽，负值收窄，方向互反', () {
      final g = geo();
      const p = Offset(0.34, 0.44);
      final wide = delta(g, p, 'faceWidth', 100).dx;
      final narrow = delta(g, p, 'faceWidth', -100).dx;
      // 加宽 = 采样朝内（内容外移）；收窄 = 采样朝外。
      expect(wide, greaterThan(0));
      expect(narrow, lessThan(0));
      expect(wide, closeTo(-narrow, 1e-9));
    });

    test('下颌线：往里收 + 往上提', () {
      final g = geo();
      final d = delta(g, const Offset(0.36, 0.50), 'jawSlim', 100);
      expect(d.dx, lessThan(0), reason: '下颌角该往中线收');
      expect(d.dy, greaterThan(0), reason: '下颌角该往上提（内容上移 = 采样朝上）');
    });

    test('下巴：正值拉长（内容下移 = 采样朝上）', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.60), 'chinLength', 100).dy,
          lessThan(0));
      expect(delta(g, const Offset(0.50, 0.60), 'chinLength', -100).dy,
          greaterThan(0));
    });

    // 下巴的作用区上界一越过下唇，整张嘴就会被拽下去、嘴形跟着变宽变扁。
    // 原来用 `_ellipse` 配 fh*0.30 的纵向半径，上界一直覆盖到上唇。
    test('下巴：下唇位置不动，只延长下巴尖', () {
      final g = geo();
      final lip = delta(g, const Offset(0.50, 0.55), 'chinLength', 100);
      final tip = delta(g, const Offset(0.50, 0.61), 'chinLength', 100);
      expect(lip.dy.abs(), lessThan(1e-3), reason: '下唇不能被下巴拽下去');
      expect(tip.dy, lessThan(0), reason: '下巴尖该往下延伸');
    });

    test('额头：眉以上内容上移，眉以下不动', () {
      final g = geo();
      final above = delta(g, const Offset(0.50, 0.33), 'foreheadHeight', 100);
      final below = delta(g, const Offset(0.50, 0.42), 'foreheadHeight', 100);
      // 内容上移 ⇔ 采样朝下（dy > 0）。v1.3.20 之前这里是反的：正向拖满
      // 发际线往下走了 41px，等于「额头」把额头压矮。
      expect(above.dy, greaterThan(0), reason: '额顶该往上顶 = 采样朝下');
      expect(below.dy.abs(), lessThan(1e-4), reason: '眉毛以下是别的部位');
    });

    // 额头只做「眉毛→额顶」这一段是不够的：`1 - smoothstep` 在额顶以上
    // 恒为 1，整片头顶（连画布边缘）都按满强度上移。真机实测把发际线
    // 以上的头发拉成一片竖向条纹——额头是变高了，代价是半张照片失真。
    test('额头：额顶以上衰减到零，头顶的头发不会被一起拉走', () {
      final g = geo();
      const fh = 0.32; // 夹具：额顶 0.30、下巴 0.62
      final nearPeak = delta(g, const Offset(0.50, 0.31), 'foreheadHeight', 100);
      final farAbove = delta(
          g, const Offset(0.50, 0.30 - fh * 0.30), 'foreheadHeight', 100);
      expect(nearPeak.dy, greaterThan(0), reason: '额顶附近该有位移');
      expect(farAbove.dy.abs(), lessThan(1e-6),
          reason: '额顶以上 0.3 个脸高已经出了衰减半径，不能还在动');
    });

    test('眼距：正值拉远，负值拉近', () {
      final g = geo();
      const leftEye = Offset(0.40, 0.40);
      expect(delta(g, leftEye, 'eyeDistance', 100).dx, greaterThan(0),
          reason: '左眼内容该往左移（采样朝右）');
      expect(delta(g, leftEye, 'eyeDistance', -100).dx, lessThan(0));
      // 两侧对称：右眼的位移符号必须相反，否则是「一只眼跑了」。
      expect(delta(g, const Offset(0.60, 0.40), 'eyeDistance', 100).dx,
          lessThan(0));
    });

    test('瘦鼻：两侧鼻翼各自朝外取，鼻翼因此收窄', () {
      final g = geo();
      expect(delta(g, const Offset(0.47, 0.475), 'noseSlim', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.53, 0.475), 'noseSlim', 100).dx,
          greaterThan(0));
      // 鼻梁本身不该被收：中线的横向位移必须是零。
      expect(delta(g, const Offset(0.50, 0.45), 'noseSlim', 100).dx.abs(),
          lessThan(1e-4));
    });

    test('唇厚：上唇上提（采样朝下）、下唇下压（采样朝上）', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.52), 'lipThick', 100).dy,
          greaterThan(0), reason: '上唇内容该上移 = 采样朝下');
      expect(delta(g, const Offset(0.50, 0.55), 'lipThick', 100).dy,
          lessThan(0), reason: '下唇内容该下移 = 采样朝上');
    });

    test('唇宽：两个嘴角各朝外，唇中不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.45, 0.53), 'lipWidth', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.55, 0.53), 'lipWidth', 100).dx,
          greaterThan(0));
      expect(delta(g, const Offset(0.50, 0.53), 'lipWidth', 100).dx.abs(),
          lessThan(0.004));
    });

    test('微笑：两个嘴角都往上提', () {
      final g = geo();
      // v1.3.20 之前这一项整条是反的，拉满两个嘴角往下垂。
      expect(delta(g, const Offset(0.45, 0.53), 'smile', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.55, 0.53), 'smile', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.45, 0.53), 'smile', -100).dy, lessThan(0));
    });

    test('苹果肌：往斜上方提', () {
      final g = geo();
      expect(delta(g, const Offset(0.33, 0.45), 'cheekbone', 100).dy,
          greaterThan(0), reason: '上提 = 采样朝下');
    });

    // ——————————— 眼睛形态（v1.3.19）———————————
    //
    // 测试点直接用 fixture 里的地标：左眼中心 (0.40,0.40)、上睑 0.385、
    // 下睑 0.415、内眼角 0.448、外眼角 0.352。用「离地标多远」而不是
    // 「大概在眼睛附近」写断言，是因为这些算子的作用区都只有零点几个
    // 瞳距宽，随手挑一个点很容易挑到作用区外面，测出来恒为 0 也照样绿。

    test('眼高：上睑往上、下睑往下，瞳孔那条线不动', () {
      final g = geo();
      // 内容位移与采样偏移相反：上睑内容上移 ⇔ 采样朝下（dy > 0）。
      expect(delta(g, const Offset(0.40, 0.385), 'eyeHeight', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.40, 0.415), 'eyeHeight', 100).dy,
          lessThan(0));
    });

    test('眼长：内眼角朝中轴让，外眼角朝太阳穴让', () {
      final g = geo();
      // 左眼内眼角内容右移（+x）⇒ 采样朝左（dx<0）；外眼角相反。
      expect(delta(g, const Offset(0.448, 0.40), 'eyeWidth', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.352, 0.40), 'eyeWidth', 100).dx,
          greaterThan(0));
      // 右眼镜像：内眼角在 x 小的那一端。
      expect(delta(g, const Offset(0.552, 0.40), 'eyeWidth', 100).dx,
          greaterThan(0));
      expect(delta(g, const Offset(0.648, 0.40), 'eyeWidth', 100).dx,
          lessThan(0));
    });

    test('眼高与眼长互不串门：上下睑不横向动，眼角不纵向动', () {
      final g = geo();
      final lid = delta(g, const Offset(0.40, 0.385), 'eyeWidth', 100);
      expect(lid.dx.abs(), lessThan(1e-6), reason: '眼长不该动上睑的横坐标');
      final corner = delta(g, const Offset(0.448, 0.40), 'eyeHeight', 100);
      expect(corner.dy.abs(), lessThan(1e-6), reason: '眼高不该动内眼角的高度');
    });

    test('眼倾：正值外眼角上提，负值下垂', () {
      final g = geo();
      // 采样朝下（dy>0）= 内容上提。
      expect(delta(g, const Offset(0.352, 0.40), 'eyeTilt', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.352, 0.40), 'eyeTilt', -100).dy,
          lessThan(0));
      // 内眼角反向：这是一个剪切，不是整体平移。
      expect(delta(g, const Offset(0.448, 0.40), 'eyeTilt', 100).dy,
          lessThan(0));
    });

    test('内眼角 / 外眼角：各自朝外开，互不影响', () {
      final g = geo();
      expect(delta(g, const Offset(0.448, 0.40), 'eyeInnerCorner', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.352, 0.40), 'eyeOuterCorner', 100).dx,
          greaterThan(0));
      // 外眼角算子在內眼角处应该是 0（半径 0.26 瞳距，够不到）。
      expect(
          delta(g, const Offset(0.448, 0.40), 'eyeOuterCorner', 100)
              .distance,
          lessThan(1e-6));
    });

    test('眼睑下至：只压下睑，上睑不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.40, 0.415), 'eyeUnderLid', 100).dy,
          lessThan(0));
      expect(delta(g, const Offset(0.40, 0.385), 'eyeUnderLid', 100).dy.abs(),
          lessThan(1e-6));
    });

    test('眼瞳：虹膜内径向放大，瞳心不动、虹膜外不动', () {
      final g = geo();
      // 瞳孔右侧 0.01 ⇒ 内容继续右移 ⇒ 采样朝左。
      expect(delta(g, const Offset(0.410, 0.40), 'pupilSize', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.40, 0.40), 'pupilSize', 100).distance,
          lessThan(1e-9));
      // 半径只有 0.11 个瞳距（≈0.022 uv），外眼角远在作用区外。
      expect(delta(g, const Offset(0.352, 0.40), 'pupilSize', 100).distance,
          lessThan(1e-9));
    });

    test('眼睛高低：正值上移', () {
      final g = geo();
      expect(delta(g, const Offset(0.40, 0.40), 'eyePosition', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.40, 0.40), 'eyePosition', -100).dy,
          lessThan(0));
    });

    // ——————————————— 眉毛（v1.3.19）———————————————

    test('眉毛粗细：上缘往上、下缘往下，眉峰那条线不动', () {
      final g = geo();
      // fixture：眉峰 (0.40,0.36)，纵向衰减带 0.007..0.018 uv。
      expect(delta(g, const Offset(0.40, 0.346), 'browThick', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.40, 0.374), 'browThick', 100).dy,
          lessThan(0));
      expect(delta(g, const Offset(0.40, 0.36), 'browThick', 100).dy.abs(),
          lessThan(1e-9), reason: '眉峰那条线是锚，动了就是整体平移');
    });

    test('眉距：正值眉头往外让，左右对称', () {
      final g = geo();
      // 左眉眉头内容左移（-x）⇒ 采样朝右（dx>0）。
      expect(delta(g, const Offset(0.45, 0.36), 'browDistance', 100).dx,
          greaterThan(0));
      expect(delta(g, const Offset(0.55, 0.36), 'browDistance', 100).dx,
          lessThan(0));
    });

    test('眉倾：正值眉尾上提', () {
      final g = geo();
      expect(delta(g, const Offset(0.31, 0.36), 'browTilt', 100).dy,
          greaterThan(0));
      // 眉头反向（剪切），并且眉尾那侧的幅度明显更大。
      final head = delta(g, const Offset(0.45, 0.36), 'browTilt', 100);
      expect(head.dy, lessThan(0));
    });

    test('眉毛高低：整条眉平移', () {
      final g = geo();
      expect(delta(g, const Offset(0.40, 0.36), 'browHeight', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.40, 0.36), 'browHeight', -100).dy,
          lessThan(0));
    });

    test('眉毛长短：只动眉尾，眉头不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.31, 0.36), 'browLength', 100).dx,
          greaterThan(0));
      expect(delta(g, const Offset(0.45, 0.36), 'browLength', 100).dx.abs(),
          lessThan(1e-6));
    });

    test('眉眼互不串门：眉毛算子在眼睛上是零，眼睛算子在眉毛上是零', () {
      final g = geo();
      for (final k in const [
        'browThick',
        'browDistance',
        'browTilt',
        'browHeight',
        'browLength',
      ]) {
        expect(delta(g, const Offset(0.40, 0.40), k, 100).distance,
            lessThan(1e-6),
            reason: '$k 漏到眼睛上了');
      }
      for (final k in const [
        'eyeHeight',
        'eyeWidth',
        'eyeUnderLid',
        'eyePosition',
      ]) {
        expect(delta(g, const Offset(0.40, 0.36), k, 100).distance,
            lessThan(1e-6),
            reason: '$k 漏到眉毛上了');
      }
    });

    // ——————————— 鼻唇与脸型（v1.3.20）———————————
    //
    // 测试点全部取 fixture 的地标本身或紧邻位置：这一批的作用区都只有
    // 零点几个瞳距，随手挑一个「大概在鼻子附近」的点很容易落在衰减外，
    // 测出来恒为 0 也照样绿。

    test('鼻梁宽：两侧边各自往外，中线严格不动', () {
      final g = geo();
      // 正值加宽 = 内容外移 = 采样朝内：左半边 dx>0、右半边 dx<0。
      expect(delta(g, const Offset(0.485, 0.445), 'noseBridge', 100).dx,
          greaterThan(0));
      expect(delta(g, const Offset(0.515, 0.445), 'noseBridge', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.50, 0.445), 'noseBridge', 100).dx.abs(),
          lessThan(1e-9), reason: '中线上位移必须为 0，否则鼻梁正中会裂开');
      // 负值收窄，方向互反。
      expect(delta(g, const Offset(0.485, 0.445), 'noseBridge', -100).dx,
          lessThan(0));
    });

    test('鼻头大小：正值把鼻头撑大（采样朝鼻尖收）', () {
      final g = geo();
      expect(delta(g, const Offset(0.51, 0.47), 'noseTipSize', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.49, 0.47), 'noseTipSize', 100).dx,
          greaterThan(0));
      expect(delta(g, const Offset(0.50, 0.47), 'noseTipSize', 100).distance,
          lessThan(1e-9), reason: '鼻尖本身不动');
    });

    test('鼻尖高低：正值上提，鼻翼几乎不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.465), 'noseTipHeight', 100).dy,
          greaterThan(0));
      // 作用区横向 0.20 个瞳距，鼻翼在 0.15 处已经在衰减带里。
      final ala = delta(g, const Offset(0.47, 0.475), 'noseTipHeight', 100);
      expect(ala.dy, lessThan(delta(g, const Offset(0.50, 0.465),
              'noseTipHeight', 100).dy));
    });

    test('鼻基底：鼻翼下方往上填，嘴唇不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.49), 'noseBase', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.50, 0.53), 'noseBase', 100).distance,
          lessThan(1e-6), reason: '鼻基底不该把嘴一起提起来');
    });

    test('上唇厚 / 下唇厚：各自只动自己那一侧', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.515), 'lipUpper', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.50, 0.515), 'lipLower', 100).dy.abs(),
          lessThan(1e-9), reason: '下唇厚不该动上唇缘');
      expect(delta(g, const Offset(0.50, 0.556), 'lipLower', 100).dy,
          lessThan(0));
      expect(delta(g, const Offset(0.50, 0.556), 'lipUpper', 100).dy.abs(),
          lessThan(1e-9), reason: '上唇厚不该动下唇缘');
    });

    test('唇峰：只抬上唇中间那一点，嘴角不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.518), 'lipPeak', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.45, 0.53), 'lipPeak', 100).distance,
          lessThan(1e-6));
    });

    test('嘴位置：整张嘴上下移，鼻子不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.535), 'mouthPosition', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.50, 0.53), 'mouthPosition', -100).dy,
          lessThan(0));
      expect(delta(g, const Offset(0.50, 0.47), 'mouthPosition', 100).distance,
          lessThan(1e-6), reason: '嘴位置不该把鼻子推走');
    });

    test('人中：只动上唇与鼻底之间，下唇不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.522), 'philtrum', 100).dy,
          greaterThan(0));
      expect(delta(g, const Offset(0.50, 0.552), 'philtrum', 100).dy.abs(),
          lessThan(1e-6), reason: '人中长度跟下唇没有关系');
    });

    test('脸长：下巴往下走，眉毛那条线不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.61), 'faceLength', 100).dy,
          lessThan(0), reason: '变长 = 下巴内容下移 = 采样朝上');
      expect(delta(g, const Offset(0.50, 0.36), 'faceLength', 100).dy.abs(),
          lessThan(1e-3), reason: '眉以上不该被拉长');
    });

    test('V 脸：下半张脸往里收 + 上提', () {
      final g = geo();
      final d = delta(g, const Offset(0.36, 0.55), 'vFace', 100);
      expect(d.dx, lessThan(0), reason: '脸缘该往中线收');
      expect(d.dy, greaterThan(0), reason: '下颌角该上提 = 采样朝下');
      // 嘴角在横向作用区内侧（0.60 个半脸宽以内），不该被拖动。
      expect(delta(g, const Offset(0.45, 0.53), 'vFace', 100).distance,
          lessThan(1e-6));
    });

    test('下巴形状：正值变尖（两侧朝中线）、负值变圆', () {
      final g = geo();
      expect(delta(g, const Offset(0.47, 0.615), 'chinPoint', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.53, 0.615), 'chinPoint', 100).dx,
          greaterThan(0));
      expect(delta(g, const Offset(0.47, 0.615), 'chinPoint', -100).dx,
          greaterThan(0));
      // 中线上位移为 0：否则正负号在 x=0 跳变，下巴正中裂一条缝。
      expect(delta(g, const Offset(0.50, 0.615), 'chinPoint', 100).dx.abs(),
          lessThan(1e-9));
    });

    test('太阳穴：往外填，眼睛不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.31, 0.35), 'temples', 100).dx,
          greaterThan(0), reason: '左边太阳穴内容左移 = 采样朝右');
      expect(delta(g, const Offset(0.69, 0.35), 'temples', 100).dx,
          lessThan(0));
      expect(delta(g, const Offset(0.40, 0.40), 'temples', 100).distance,
          lessThan(1e-6), reason: '眼睛在 0.59 个半脸宽处，作用区从 0.62 起');
    });

    test('中庭：正值把鼻子往下推，嘴唇不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.50, 0.46), 'midFace', 100).dy,
          lessThan(0), reason: '变长 = 鼻子下移 = 采样朝上');
      expect(delta(g, const Offset(0.50, 0.53), 'midFace', 100).dy.abs(),
          lessThan(1e-6), reason: '中庭不该把嘴一起推下去');
    });

    test('额头宽：眉以上横向拉，眼睛与颧骨不动', () {
      final g = geo();
      expect(delta(g, const Offset(0.35, 0.325), 'foreheadWidth', 100).dx,
          greaterThan(0));
      expect(delta(g, const Offset(0.50, 0.325), 'foreheadWidth', 100).dx.abs(),
          lessThan(1e-9));
      expect(delta(g, const Offset(0.33, 0.45), 'foreheadWidth', 100).distance,
          lessThan(1e-6), reason: '颧骨归「脸宽」管');
    });

    test('鼻唇与脸型互不串门：五组各管一处，边界处严格为 0', () {
      final g = geo();
      // 鼻子的四项都不该动到嘴唇。
      for (final k in const [
        'noseBridge',
        'noseTipSize',
        'noseTipHeight',
        'noseBase',
      ]) {
        expect(delta(g, const Offset(0.50, 0.55), k, 100).distance,
            lessThan(1e-6), reason: '$k 漏到嘴唇上了');
      }
      // 唇形的五项都不该动到鼻子。
      for (final k in const [
        'lipUpper',
        'lipLower',
        'lipPeak',
        'mouthPosition',
        'philtrum',
      ]) {
        expect(delta(g, const Offset(0.50, 0.42), k, 100).distance,
            lessThan(1e-6), reason: '$k 漏到鼻梁上了');
      }
    });
  });

  group('画幅', () {
    test('横竖构图下同一个参数的观感一致（uv 位移相同）', () {
      // 这是「短边归一化」的意义所在：横构图里 x 方向 1 个 uv 单位等于
      // aspect 个短边，所以 face 空间里算完再除回去，uv 位移正好相等——
      // 于是同一张脸竖着拍和横着拍，瘦脸的观感一样。
      //
      // 如果这里开始不相等，说明有人在某处按 uv 直接乘了系数，横构图
      // 的效果会变成竖向的两倍或一半。
      const p = Offset(0.34, 0.44);
      final square = delta(geo(), p, 'faceWidth', 100).dx;
      final wide = delta(geo(aspect: 2.0), p, 'faceWidth', 100).dx;
      expect(wide, closeTo(square, 1e-9));
      // 竖直方向也要一致：短方向本来就是 1:1，不受 aspect 影响。
      final sqY = delta(geo(), const Offset(0.50, 0.60), 'chinLength', 100).dy;
      final wideY =
          delta(geo(aspect: 2.0), const Offset(0.50, 0.60), 'chinLength', 100).dy;
      expect(wideY, closeTo(sqY, 1e-9));
    });

    test('退化的画幅比不会算出 NaN', () {
      for (final a in [0.0, -1.0, double.nan, double.infinity]) {
        final g = FaceWarpGeometry(f, aspect: a);
        final d = g.displace(const Offset(0.34, 0.44), (k) => 100);
        expect(d.dx.isFinite, isTrue, reason: 'aspect=$a 算出了 ${d.dx}');
        expect(d.dy.isFinite, isTrue, reason: 'aspect=$a 算出了 ${d.dy}');
      }
    });
  });

  group('参数键', () {
    test('每个几何键都在参数表里（写错就是一条不生效的滑杆）', () {
      // 这里只做形态检查，真正的「键必须在 schema 里」由
      // portrait_groups_test 的分类覆盖测试兜住。
      expect(FaceWarpGeometry.keys, contains('slimFace'));
      expect(FaceWarpGeometry.keys, contains('bigEyes'));
      // v1.3.34：41 → 42（补了双下巴）。
      expect(FaceWarpGeometry.keys.length, 42);
      expect(FaceWarpGeometry.keys.toSet().length, 42, reason: '有重复键');
    });

    test('anyActive 只在真的动过几何时才为真', () {
      expect(FaceWarpGeometry.anyActive((_) => 0), isFalse);
      expect(FaceWarpGeometry.anyActive((k) => k == 'smile' ? 3 : 0), isTrue);
      // 0.01 以下当成没动：那是滑杆的量化噪声，不该触发一次重烘。
      expect(FaceWarpGeometry.anyActive((k) => k == 'smile' ? 0.005 : 0),
          isFalse);
      // 非几何参数不能触发重建。
      expect(
        FaceWarpGeometry.anyActive((k) => k == 'skinSmooth' ? 100 : 0),
        isFalse,
      );
    });
  });
}
