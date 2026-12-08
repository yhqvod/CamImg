import 'frame_template.dart';

/// 内置水印模板。
///
/// 上一版的问题很具体：**所有模板都是「照片 + 一行小字」，靠换底色区分**。
/// 票根四套的骨架完全一样（照片 → 一道虚线 → 三四行字 → 右下角条码），
/// 影院存根只是把纸换成黑的。看联系表就像同一件衣服换了四种颜色。
///
/// 这一版按「一套模板只讲一个动作」重排，先定结构再定颜色：
///
/// | 模板 | 结构动作 | 一眼能认出来的东西 |
/// |---|---|---|
/// | 票根 | 照片在上、票面在下 | 一排骨白色齿孔 + 条宽不等的条码 |
/// | 复古票根 | **竖着撕**，存根在右 | 右侧竖排大标题 + 朱红印章 |
/// | 影院存根 | 上下各一排齿孔 | 金色 ADMIT ONE + 红色分级方块 |
/// | 登机牌 | 竖撕口 + 横向撕线 = L 形 | 竖排机场三字码 + 长条码 |
/// | 胶片齿孔 | 上下都留片边 | 两排骨白色齿孔 + 片边字 |
/// | 相册贴纸 | 相纸贴在纸上 | 一条半透明胶带 + 轻微歪斜的手写日期 |
/// | 明信片 | 下半张是信纸 | 竖分割线 + 三条地址线 + 邮票框 |
/// | 时间戳 | 几乎没有留白 | 压在照片里的橙色日期时间 |
/// | 顶部色带 | 色带在上、照片在下 | 反白的标题压在色带里 |
/// | 景区门票 | 表格化的信息区 | 两条横线夹一行「票价 / 有效期 / 编号」 |
/// | 副券票 | 一排**打孔**（不是撕线） | 巨大编号 |
/// | 旅程票 | 起终点线路（两点一线） | 两端地名 + 中间虚线 |
/// | 亚麻票根 | 橄榄绿衬布 + 象牙票纸 | 满宽大条码 |
/// | 邮票 | 画布四边一圈齿 | 四角各半颗齿 |
///
/// 换色是最低级的差异化，只有在结构已经不同之后才有意义。
///
/// 三条审美规矩（改模板前先读）：
/// 1. **一套模板只讲一件事**。要么厚留白、要么齿孔、要么大日期。同张图上
///    堆圆角 + 投影 + 描边 + 色块，不是设计，是把所有开关都打开。
/// 2. **字号要拉开档次**。主行 0.03～0.06 短边，副行 **0.0132**～0.018。
///    副行下限是第六十七轮定下来的：上一版大量 0.0105～0.0125，在 1080
///    宽的照片上只有 11～14px，手机上根本读不出，用户的原话是「字体感觉
///    有点小」。副行再往下调就是在省事，不是在排版。
/// 3. **装饰必须能被解释**。齿孔解释「这是可以撕的票」，胶带解释「这是
///    贴上去的照片」。解释不了的装饰（无来由的斜线、无来由的圆点）删掉。
///
/// 坐标（改参数前按两种构图各算一遍）：
/// - 留白与 `dx/dy/sizeRatio` 都以**照片短边**为基准；
/// - `line` 的坐标默认是**画布归一化**；
/// - `photoX / photoY` 打开的那一轴改成**相对照片**（0 = 照片边，>1 = 落
///   在白边里）。撕线、齿孔、照片四角的刻度线全走这一档——照片在横竖构图
///   里占画布的比例不同，用归一化坐标会左右漂。
class BuiltinFrames {
  const BuiltinFrames._();

  /// 没有任何匹配时用的兜底模板。
  static const String fallbackId = 'minimal_white';

  static const List<FrameTemplate> all = [
    // 票根家族放最前：一套「可以撕的纸」比一句参数更有画面记忆。
    ticketStub,
    retroTicket,
    cinemaStub,
    boardingPass,
    // 第六十七轮补的五套票券：换的是信息区的组织方式，不是颜色。
    scenicTicket,
    couponTicket,
    waybill,
    linenPass,
    stampTicket,
    polaroid,
    albumPrint,
    postcard,
    woodFrame,
    editorial,
    galleryTag,
    dailyCalendar,
    minimalWhite,
    filmSprocket,
    widescreen,
    subtitleBar,
    timestamp,
    duotoneBand,
    topBand,
  ];

  static FrameTemplate? byId(String? id) {
    if (id == null) return null;
    for (final t in all) {
      if (t.id == id) return t;
    }
    return null;
  }

  // ————————————————————— 纸感 —————————————————————
  //
  // 纸感这一类的共同前提：**画布就是那张纸**。所以齿孔只能打在画布边缘
  // （半个圆被裁掉，正好是「咬掉一口」），撕线只能画在照片下沿附近。
  // 想表现「纸叠在别的东西上」，就得靠投影与胶带，而不是再垫一层底色。

  /// 票根。照片在上、票面在下，中间一排骨白色齿孔——注意是**孔**，
  /// 不是虚线：真票的撕线是打出来的，边缘被咬掉一排半圆。
  ///
  /// 票面右下角是一条条宽不等的条码（`jitter`），左上是一行大号站名。
  /// 上一版这里画的是等宽虚线，缩到 1080 就是一把梳子。
  static const FrameTemplate ticketStub = FrameTemplate(
    id: 'ticket_stub',
    name: '票根',
    hint: '米黄纸票 · 齿孔撕线 · 条宽不等的条码',
    category: FrameCategory.paper,
    matchPriority: 8,
    canvas: FrameCanvas(
      top: 0.045,
      right: 0.05,
      bottom: 0.26,
      left: 0.05,
      color: '#F3EBD9',
    ),
    layers: [
      // 齿孔撕线：横向铺满，位置在照片下沿再往下 5.5%（photoY 1.055）。
      // 贴着照片画会跟照片边缘糊成一条，必须离开一截才像「另一张纸的开头」。
      // 用圆帽 + 极短实段，画出来就是一排孔。
      FrameLineLayer(
        fromX: 0.004,
        fromY: 1.055,
        toX: 0.996,
        toY: 1.055,
        photoY: true,
        lineWidth: 0.011,
        dash: 0.0016,
        gap: 0.0042,
        color: '#BCA987',
      ),
      // 撕线两端各咬掉半圆。画布边缘会把圆裁掉一半，剩下的半圆就是缺口；
      // 颜色比纸深一档，读作「孔里的阴影」。
      FrameLineLayer(
        fromX: 0.014,
        fromY: 1.055,
        toX: 0.0156,
        toY: 1.055,
        photoY: true,
        lineWidth: 0.032,
        dash: 0.0003,
        gap: 0.0003,
        roundCap: true,
        color: '#BCA987',
      ),
      FrameLineLayer(
        fromX: 0.9844,
        fromY: 1.055,
        toX: 0.986,
        toY: 1.055,
        photoY: true,
        lineWidth: 0.032,
        dash: 0.0003,
        gap: 0.0003,
        roundCap: true,
        color: '#BCA987',
      ),
      // 票面主行：站名 / 作品名。
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.128,
        font: FrameFont.serif,
        sizeRatio: 0.038,
        color: '#2B2620',
        maxWidthRatio: 0.54,
        maxLines: 1,
      ),
      // 副行：日期 + 时间。
      FrameTextLayer(
        content: '{date} · {time}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.090,
        font: FrameFont.mono,
        sizeRatio: 0.0178,
        color: '#6E644D',
        letterSpacingRatio: 0.06,
        maxLines: 1,
      ),
      // 票号行：假号 + ADMIT ONE，字距拉开像盖章。
      FrameTextLayer(
        content: 'No. 004271 · ADMIT ONE',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.058,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#8A7E63',
        letterSpacingRatio: 0.20,
        maxWidthRatio: 0.52,
        maxLines: 1,
      ),
      // 条码：条宽抖动 0.7，缩到手机上也还是一段码，不是一把梳子。
      // 位置跟着照片下沿走（photoY），横竖构图都不会撞上左边那三行字。
      FrameLineLayer(
        fromX: 0.615,
        fromY: 1.10,
        toX: 0.952,
        toY: 1.10,
        photoY: true,
        lineWidth: 0.028,
        dash: 0.0022,
        gap: 0.0060,
        jitter: 0.7,
        seed: 31,
        color: '#3A322A',
      ),
      // 条码下的四位小号，让这段码有「被扫描过」的用途感。
      FrameTextLayer(
        content: '0427 1108',
        anchor: FrameAnchor.bottomRight,
        dx: 0.05,
        dy: 0.062,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#8A7E63',
        letterSpacingRatio: 0.18,
        maxLines: 1,
      ),
    ],
  );

  /// 复古票根。**竖着撕**：存根在右侧，照片占左边一大块，右边缘一道竖排
  /// 大标题，下角盖一枚朱红印章。
  ///
  /// 这一套与现代票根的分工是结构性的，不是颜色：那边是横撕、文字横排；
  /// 这边是竖撕、文字竖排、还有一枚倾斜的印章。并排放也不会认错。
  static const FrameTemplate retroTicket = FrameTemplate(
    id: 'retro_ticket',
    name: '复古票根',
    hint: '竖撕存根 · 竖排大字 · 朱红印章',
    category: FrameCategory.paper,
    matchPriority: 6,
    canvas: FrameCanvas(
      top: 0.055,
      right: 0.24,
      bottom: 0.075,
      left: 0.05,
      color: '#EFE1BE',
    ),
    layers: [
      // 双线油墨内框：老票都是先印一圈框再印字。两道线的粗细必须差 2 倍
      // 以上，否则小尺寸下并成一条。
      FrameRectLayer(
        fullBleed: true,
        inset: 0.016,
        stroke: 0.0024,
        color: '#A57C42',
        opacity: 0.9,
      ),
      FrameRectLayer(
        fullBleed: true,
        inset: 0.028,
        stroke: 0.0009,
        color: '#A57C42',
        opacity: 0.65,
      ),
      // 竖撕线：相对照片右沿再往外 3%。
      FrameLineLayer(
        fromX: 1.03,
        fromY: 0.0,
        toX: 1.03,
        toY: 1.0,
        photoX: true,
        lineWidth: 0.010,
        dash: 0.0016,
        gap: 0.0044,
        color: '#C0A87E',
      ),
      // 撕线上下两端的缺口。
      FrameLineLayer(
        fromX: 1.03,
        fromY: 0.0,
        toX: 1.03,
        toY: 0.0016,
        photoX: true,
        lineWidth: 0.05,
        dash: 0.0003,
        gap: 0.0003,
        roundCap: true,
        color: '#C9B48C',
      ),
      FrameLineLayer(
        fromX: 1.03,
        fromY: 0.9984,
        toX: 1.03,
        toY: 1.0,
        photoX: true,
        lineWidth: 0.05,
        dash: 0.0003,
        gap: 0.0003,
        roundCap: true,
        color: '#C9B48C',
      ),
      // 存根上的竖排大标题：旋转 90°，居中，字号要顶到存根宽度的八成。
      // 竖排标题是这套的「主视觉」，缩成配角就只剩一张贴了边条的纸。
      FrameTextLayer(
        content: 'ADMIT ONE',
        anchor: FrameAnchor.centerRight,
        dx: 0.052,
        dy: 0.0,
        rotation: 90,
        font: FrameFont.mono,
        sizeRatio: 0.024,
        color: '#93392A',
        letterSpacingRatio: 0.24,
        maxLines: 1,
      ),
      // 票号也竖排，字号小一档，压在存根顶部。
      FrameTextLayer(
        content: 'No. 0427',
        anchor: FrameAnchor.topRight,
        dx: 0.118,
        dy: 0.075,
        rotation: 90,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#8A6B3C',
        letterSpacingRatio: 0.10,
        maxLines: 1,
      ),
      // 印章：一个倾斜的朱红方框，框里四个字。这是整套唯一的「斜」东西，
      // 所以别处不许再斜。宽度必须留在存根里，不能压到撕线上。
      FrameRectLayer(
        anchor: FrameAnchor.bottomRight,
        dx: 0.03,
        dy: 0.072,
        width: 0.16,
        height: 0.082,
        short: true,
        stroke: 0.0026,
        radius: 0.004,
        rotation: -7,
        color: '#A8392A',
        opacity: 0.92,
      ),
      FrameTextLayer(
        content: '当场有效',
        anchor: FrameAnchor.bottomRight,
        dx: 0.11,
        dy: 0.104,
        rotation: -7,
        align: FrameTextAlign.center,
        font: FrameFont.serif,
        sizeRatio: 0.024,
        color: '#A8392A',
        letterSpacingRatio: 0.10,
        maxLines: 1,
      ),
      // 照片下方的两行小字（画布底留白只有 0.075，字号必须小）。
      FrameTextLayer(
        content: '{date} · {time}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.05,
        dy: 0.036,
        font: FrameFont.mono,
        sizeRatio: 0.0152,
        color: '#8A7550',
        letterSpacingRatio: 0.08,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'PHOTOGRAPH · {filename}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.05,
        dy: 0.014,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#9A8A66',
        letterSpacingRatio: 0.22,
        maxWidthRatio: 0.58,
        maxLines: 1,
      ),
    ],
  );

  /// 影院存根。暗底、**上下各一排齿孔**（像一段胶片被撕下来当票），
  /// 票面中间一行大号金色 `ADMIT ONE`，右下角一块红色分级小方块。
  ///
  /// 暗底上的齿孔必须比底色**亮**：真实的齿孔是透光的，画成更深就变成
  /// 一排脏点。
  static const FrameTemplate cinemaStub = FrameTemplate(
    id: 'cinema_stub',
    name: '影院存根',
    hint: '上下齿孔 · 金色 ADMIT ONE · 分级红块',
    category: FrameCategory.dark,
    matchPriority: 5,
    canvas: FrameCanvas(
      top: 0.055,
      right: 0.05,
      bottom: 0.30,
      left: 0.05,
      color: '#14110E',
    ),
    layers: [
      FrameTextLayer(
        content: 'NOW SHOWING',
        anchor: FrameAnchor.topLeft,
        dx: 0.055,
        dy: 0.026,
        font: FrameFont.mono,
        sizeRatio: 0.0152,
        color: '#D9A94C',
        letterSpacingRatio: 0.30,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'SCREEN 03',
        anchor: FrameAnchor.topRight,
        dx: 0.055,
        dy: 0.026,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0152,
        color: '#8E7F66',
        letterSpacingRatio: 0.22,
        maxLines: 1,
      ),
      // 上齿孔：紧贴照片下沿，一整套打孔必须是一条直线。
      // 曾经 `toY: 1.045`，右端比左端低 0.015（约 24px）——齿孔斜着跨过
      // 照片下沿，跟下面那条水平的下齿孔对不上，一眼是歪的。
      FrameLineLayer(
        fromX: 0.004,
        fromY: 1.030,
        toX: 0.996,
        toY: 1.030,
        photoY: true,
        lineWidth: 0.015,
        dash: 0.0016,
        gap: 0.0060,
        color: '#6B5B45',
      ),
      // 下齿孔：贴着画布下边缘，半个孔被裁掉。
      FrameLineLayer(
        fromX: 0.004,
        fromY: 0.982,
        toX: 0.996,
        toY: 0.982,
        lineWidth: 0.015,
        dash: 0.0016,
        gap: 0.0060,
        color: '#6B5B45',
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.190,
        font: FrameFont.serif,
        sizeRatio: 0.030,
        color: '#F2E7D3',
        maxWidthRatio: 0.60,
        maxLines: 1,
      ),
      // 票面主视觉。
      FrameTextLayer(
        content: 'ADMIT ONE',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.115,
        font: FrameFont.mono,
        sizeRatio: 0.034,
        color: '#D9A94C',
        letterSpacingRatio: 0.26,
        maxWidthRatio: 0.62,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'ROW 07 · SEAT 12 · {date}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.088,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#8E7F66',
        letterSpacingRatio: 0.16,
        maxWidthRatio: 0.60,
        maxLines: 1,
      ),
      // 分级方块：短边基准，横竖构图都是正方形。
      FrameRectLayer(
        anchor: FrameAnchor.bottomRight,
        dx: 0.055,
        dy: 0.135,
        width: 0.075,
        height: 0.075,
        short: true,
        radius: 0.004,
        color: '#AF2E22',
      ),
      FrameTextLayer(
        content: '15',
        anchor: FrameAnchor.bottomRight,
        dx: 0.0925,
        dy: 0.138,
        align: FrameTextAlign.center,
        font: FrameFont.brand,
        sizeRatio: 0.028,
        color: '#FFF4E8',
        maxLines: 1,
      ),
    ],
  );

  /// 登机牌。竖撕口 + 横向撕线交成一个 L，右窄条是存根，三字码竖排在
  /// 存根顶部，长条码压在票面右下。
  ///
  /// 撕口两端各咬掉半圆——这是登机牌与普通票根最直观的区别。
  static const FrameTemplate boardingPass = FrameTemplate(
    id: 'boarding_pass',
    name: '登机牌',
    hint: 'L 形撕口 · 竖排三字码 · 长条码',
    category: FrameCategory.clean,
    canvas: FrameCanvas(
      top: 0.05,
      right: 0.19,
      bottom: 0.28,
      left: 0.05,
      color: '#FAFBFC',
    ),
    layers: [
      FrameTextLayer(
        content: 'BOARDING PASS',
        anchor: FrameAnchor.topLeft,
        dx: 0.055,
        dy: 0.028,
        font: FrameFont.mono,
        sizeRatio: 0.0152,
        color: '#1E3A5C',
        letterSpacingRatio: 0.32,
        maxLines: 1,
      ),
      // 竖撕口。
      FrameLineLayer(
        fromX: 1.02,
        fromY: 0.0,
        toX: 1.02,
        toY: 1.0,
        photoX: true,
        lineWidth: 0.008,
        dash: 0.0014,
        gap: 0.0044,
        color: '#C7CDD4',
      ),
      // 横向撕线：从左边画到竖撕口，交成 L。端头必须正好停在竖撕口上，
      // 否则会出现一条「撕到一半断掉」的线。
      FrameLineLayer(
        fromX: 0.03,
        fromY: 1.045,
        toX: 0.862,
        toY: 1.045,
        photoY: true,
        lineWidth: 0.008,
        dash: 0.0014,
        gap: 0.0044,
        color: '#C7CDD4',
      ),
      // 撕口两端的缺口（上、下、左三个方向各半圆）。
      FrameLineLayer(
        fromX: 1.02,
        fromY: 0.0,
        toX: 1.02,
        toY: 0.0016,
        photoX: true,
        lineWidth: 0.042,
        dash: 0.0003,
        gap: 0.0003,
        roundCap: true,
        color: '#D5DADF',
      ),
      FrameLineLayer(
        fromX: 1.02,
        fromY: 0.9984,
        toX: 1.02,
        toY: 1.0,
        photoX: true,
        lineWidth: 0.042,
        dash: 0.0003,
        gap: 0.0003,
        roundCap: true,
        color: '#D5DADF',
      ),
      // 存根顶部的三字码，竖排。
      FrameTextLayer(
        content: 'SZX',
        anchor: FrameAnchor.topRight,
        dx: 0.062,
        dy: 0.16,
        rotation: 90,
        font: FrameFont.brand,
        sizeRatio: 0.030,
        color: '#1E3A5C',
        letterSpacingRatio: 0.14,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'CAN',
        anchor: FrameAnchor.topRight,
        dx: 0.135,
        dy: 0.16,
        rotation: 90,
        font: FrameFont.mono,
        sizeRatio: 0.0152,
        color: '#7B8794',
        letterSpacingRatio: 0.16,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.165,
        sizeRatio: 0.032,
        color: '#17222E',
        maxWidthRatio: 0.50,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'GATE 12 · SEAT 24A',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.118,
        font: FrameFont.mono,
        sizeRatio: 0.0152,
        color: '#5B6773',
        letterSpacingRatio: 0.14,
        maxWidthRatio: 0.46,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date} · {time}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.085,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#7B8794',
        letterSpacingRatio: 0.12,
        maxWidthRatio: 0.46,
        maxLines: 1,
      ),
      // 长条码：横贯票面下半，条宽抖动。
      FrameLineLayer(
        fromX: 0.055,
        fromY: 0.955,
        toX: 0.79,
        toY: 0.955,
        lineWidth: 0.028,
        dash: 0.0020,
        gap: 0.0058,
        jitter: 0.65,
        seed: 77,
        color: '#25313C',
      ),
    ],
  );

  /// 宝丽来。相纸白、下边厚、一张纸压在上面（投影），署名是「手写」的
  /// ——所以它歪 1.6°。这一度半是整套唯一的个性，别调正。
  static const FrameTemplate polaroid = FrameTemplate(
    id: 'polaroid',
    name: '宝丽来',
    hint: '相纸白边 · 下厚留白 · 微歪的手写署名',
    category: FrameCategory.paper,
    matchPriority: 5,
    canvas: FrameCanvas(
      top: 0.058,
      right: 0.058,
      bottom: 0.21,
      left: 0.058,
      color: '#FCFBF6',
      shadow: true,
    ),
    layers: [
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.078,
        dy: 0.098,
        rotation: -1.6,
        font: FrameFont.serif,
        sizeRatio: 0.034,
        color: '#2E2C28',
        maxWidthRatio: 0.74,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.078,
        dy: 0.048,
        rotation: -1.6,
        font: FrameFont.mono,
        sizeRatio: 0.0152,
        color: '#9A9A94',
        letterSpacingRatio: 0.08,
      ),
      // 相纸型号：真宝丽来在底边右端印一个很淡的型号。
      FrameTextLayer(
        content: '600',
        anchor: FrameAnchor.bottomRight,
        dx: 0.072,
        dy: 0.040,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#C6C3BA',
        letterSpacingRatio: 0.24,
        maxLines: 1,
      ),
    ],
  );

  /// 相册贴纸。照片像一张冲印件**贴**在纸上：有投影、左上角一条半透明
  /// 胶带、右下角一行手写日期。
  ///
  /// 「贴」这个动作全靠胶带：没有它，这套就只是又一张白边照片。
  static const FrameTemplate albumPrint = FrameTemplate(
    id: 'album_print',
    name: '相册贴纸',
    hint: '冲印件贴在纸上 · 半透明胶带 · 手写日期',
    category: FrameCategory.paper,
    matchPriority: 4,
    canvas: FrameCanvas(
      top: 0.06,
      right: 0.06,
      bottom: 0.15,
      left: 0.06,
      color: '#F7F2E7',
      shadow: true,
    ),
    layers: [
      // 胶带：半透明白、斜着**骑在照片的角上**（一半压照片、一半压卡纸），
      // 不是贴在卡纸的角上。透明度必须够低（alpha 0x80）—— 上一版给了
      // 0xD9，白到不透，看起来像两块撕破的纸片。
      //
      // 位置按「旋转后的外接框」算过：中心离画布边 0.105~0.115 短边，斜 45°
      // 之后外角正好还留在画布里，不会顶到边缘被切掉。
      FrameRectLayer(
        anchor: FrameAnchor.topLeft,
        dx: 0.015,
        dy: 0.069,
        width: 0.20,
        height: 0.052,
        short: true,
        rotation: 45,
        color: '#80FFFDF2',
      ),
      // 第二条压在照片右下角上，与第一条平行——两道胶带同一个角度才像人贴的。
      // 中心要比第一条更靠照片里：底部留白比顶部宽（0.15 对 0.06），照抄
      // 第一条的偏移会让胶带整块掉进卡纸里，只剩一个小角搭在照片上。
      FrameRectLayer(
        anchor: FrameAnchor.bottomRight,
        dx: 0.015,
        dy: 0.134,
        width: 0.20,
        height: 0.052,
        short: true,
        rotation: 45,
        color: '#80FFFDF2',
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.075,
        dy: 0.088,
        rotation: -1.4,
        font: FrameFont.serif,
        sizeRatio: 0.032,
        color: '#3A342B',
        maxWidthRatio: 0.66,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.075,
        dy: 0.050,
        rotation: -1.4,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#8A8072',
        letterSpacingRatio: 0.10,
      ),
    ],
  );

  /// 明信片。下半张是信纸：一条竖分割线分开留言与地址，右边三条地址线，
  /// 右上角一枚邮票（白边 + 色块，两层的叠法就是邮票的叠法）。
  static const FrameTemplate postcard = FrameTemplate(
    id: 'postcard',
    name: '明信片',
    hint: '竖分割 · 三条地址线 · 邮票框',
    category: FrameCategory.paper,
    matchPriority: 4,
    canvas: FrameCanvas(
      top: 0.05,
      right: 0.05,
      bottom: 0.35,
      left: 0.05,
      color: '#FCF9F2',
    ),
    layers: [
      // 照片与信纸之间的一道细线，等于「这张照片是印在卡片上的」。
      FrameLineLayer(
        fromX: 0.03,
        fromY: 1.018,
        toX: 0.97,
        toY: 1.018,
        photoY: true,
        lineWidth: 0.0014,
        color: '#D9D1BF',
      ),
      // 竖分割线：从信纸顶部一直划到地址线下方，**两端留一样的余量**。
      // 原来下端只到 0.958（地址线 0.946 下面 12），上端却从 0.868 起
      // （上面 30）——一头长一头短，看着像没画完。现在上下各 0.030，
      // 线长与三条地址线整体居中。
      FrameLineLayer(
        fromX: 0.52,
        fromY: 0.868,
        toX: 0.52,
        toY: 0.976,
        lineWidth: 0.0016,
        color: '#D2C9B6',
      ),
      // 三条地址线。三条必须严格水平、等距：地址线的唯一语义就是「写字的
      // 基准线」，歪半度都会让整张明信片看着是斜的。曾经三条各写了不同的
      // `toY`（0.882 / 0.914 / 0.946），渲染出来第一条右端翘起 22px，
      // 第二条 13px，第三条才是平的——这就是「横线歪来歪去」的来源。
      // 真正需要斜线时用 `rotation` 之外的显式倾斜，别靠手写两个不同的 y。
      FrameLineLayer(
        fromX: 0.555,
        fromY: 0.898,
        toX: 0.952,
        toY: 0.898,
        lineWidth: 0.0014,
        color: '#D2C9B6',
      ),
      FrameLineLayer(
        fromX: 0.555,
        fromY: 0.922,
        toX: 0.952,
        toY: 0.922,
        lineWidth: 0.0014,
        color: '#D2C9B6',
      ),
      FrameLineLayer(
        fromX: 0.555,
        fromY: 0.946,
        toX: 0.952,
        toY: 0.946,
        lineWidth: 0.0014,
        color: '#D2C9B6',
      ),
      // 邮票：外层白边是纸，内层是图案色。两层都按短边，横竖同样是方票。
      // 白边必须描一道浅灰，不然它跟卡纸同色，邮票看上去只有中间一块红。
      FrameRectLayer(
        anchor: FrameAnchor.bottomRight,
        dx: 0.05,
        dy: 0.215,
        width: 0.17,
        height: 0.135,
        short: true,
        color: '#FFFFFF',
      ),
      FrameRectLayer(
        anchor: FrameAnchor.bottomRight,
        dx: 0.05,
        dy: 0.215,
        width: 0.17,
        height: 0.135,
        short: true,
        stroke: 0.0016,
        color: '#E0D6C2',
      ),
      FrameRectLayer(
        anchor: FrameAnchor.bottomRight,
        dx: 0.065,
        dy: 0.230,
        width: 0.14,
        height: 0.105,
        short: true,
        color: '#B0452F',
        opacity: 0.88,
      ),
      FrameTextLayer(
        content: 'POST CARD',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.300,
        font: FrameFont.mono,
        sizeRatio: 0.0160,
        color: '#B0452F',
        letterSpacingRatio: 0.38,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.205,
        font: FrameFont.serif,
        sizeRatio: 0.021,
        color: '#4A4034',
        lineHeight: 1.5,
        maxWidthRatio: 0.42,
        maxLines: 2,
      ),
      FrameTextLayer(
        content: '{date} · {time}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.115,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#8C8272',
        letterSpacingRatio: 0.10,
        maxWidthRatio: 0.40,
        maxLines: 1,
      ),
    ],
  );

  /// 装裱画框。深棕外框 + 一道金线，照片四角各一段斜刻度（像装裱的角标）。
  ///
  /// 刻度线用 `photoX/photoY` 定位在照片四角外侧，所以横竖构图都贴着角，
  /// 不会一头钻进照片里。
  static const FrameTemplate woodFrame = FrameTemplate(
    id: 'wood_frame',
    name: '装裱画框',
    hint: '深棕木框 · 受光棱 · 内侧金线',
    category: FrameCategory.paper,
    matchPriority: 3,
    canvas: FrameCanvas(
      top: 0.075,
      right: 0.075,
      // 下边比上边多一倍：装裱行规矩，卡纸下方留宽一点给签名，
      // 照片挂起来才不会「往下坠」。
      bottom: 0.185,
      left: 0.075,
      // 米色卡纸。上一版底色是深棕，结果木带最暗的一侧与底色同值，
      // 底边那条框直接融进背景里，看上去像「只有上、左、右三边的框」。
      // 卡纸比木头亮，框的四周才闭合——这也是真实装裱的样子。
      color: '#EFE8DA',
    ),
    layers: [
      // 框的三层剖面：外缘一道受光棱 → 一条宽木带（框身）→ 内侧一道
      // 金线（压边）。只用一条细线画框，缩到手机上看就是「照片外面有个框」；
      // 三层才有厚度。
      //
      // 顺序是有讲究的：inset 越大越靠里。受光棱在最外（受光的是框的外棱），
      // 金线压着照片边（装裱行话里的「压边」）。上一版三个 inset 写反了，
      // 金线跑到最外圈，框就成了一根金边铅笔线。
      FrameRectLayer(
        fullBleed: true,
        inset: 0.020,
        stroke: 0.0024,
        color: '#A98A5E',
        opacity: 0.85,
      ),
      // 木带：由外到内从亮转暗。一条平涂的棕带在导出尺寸下读不出是木头，
      // 渐变才让「光从上方来」这件事成立——四边的转角也正是靠它才有体积。
      FrameRectLayer(
        fullBleed: true,
        inset: 0.0478,
        stroke: 0.055,
        color: '#5E4630',
        color2: '#2A1B11',
        gradientAngle: 90,
      ),
      FrameRectLayer(
        fullBleed: true,
        inset: 0.0772,
        stroke: 0.0012,
        color: '#B08B4E',
        opacity: 0.9,
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.098,
        dy: 0.135,
        font: FrameFont.serif,
        sizeRatio: 0.032,
        color: '#3B342A',
        maxWidthRatio: 0.62,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.098,
        dy: 0.095,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#7A6E5C',
        letterSpacingRatio: 0.12,
      ),
    ],
  );

  // ————————————————————— 白净 —————————————————————
  //
  // 白净的关键不是「白」，是**排版秩序**：一条线、一个页码、一个竖排标题，
  // 靠位置与字号对比撑住画面。这里一套模板只允许一个「秩序元素」。

  /// 杂志跨页。左侧宽留白里竖排一行大标题，右上角页码，底部一行小字。
  static const FrameTemplate editorial = FrameTemplate(
    id: 'editorial',
    name: '杂志跨页',
    hint: '左侧竖排大标题 · 页码 · 编辑排版',
    category: FrameCategory.clean,
    canvas: FrameCanvas(
      top: 0.055,
      right: 0.055,
      bottom: 0.055,
      left: 0.19,
      color: '#FAFAF8',
    ),
    layers: [
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.centerLeft,
        dx: 0.045,
        vertical: true,
        font: FrameFont.brand,
        sizeRatio: 0.046,
        color: '#1A1A1A',
        letterSpacingRatio: 0.10,
        lineHeight: 1.1,
        maxLines: 1,
      ),
      // 页码：杂志感全靠这个不起眼的小号。
      FrameTextLayer(
        content: '01',
        anchor: FrameAnchor.topRight,
        dx: 0.055,
        dy: 0.030,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0160,
        color: '#8A8780',
        letterSpacingRatio: 0.18,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date} · {model} · {focal}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.046,
        dy: 0.032,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#9A9A96',
        letterSpacingRatio: 0.12,
        maxWidthRatio: 0.9,
        maxLines: 1,
      ),
    ],
  );

  /// 画廊标签。美术馆墙签的规矩：一张小卡片，三行字（作品名 / 年份地点 /
  /// 器材），卡片**压在照片下缘上**，靠投影说明「它是放上去的」。
  ///
  /// 上一版只是一道通栏细线加几行字——和「极简留白」几乎是同一张图，用户
  /// 一眼就说「只是换个颜色」。差别得是**多一个物件**，不是多一道线。
  static const FrameTemplate galleryTag = FrameTemplate(
    id: 'gallery_tag',
    name: '画廊标签',
    hint: '墙签卡片压在照片下缘 · 作品名 · 器材',
    category: FrameCategory.clean,
    canvas: FrameCanvas(
      top: 0.05,
      right: 0.05,
      bottom: 0.215,
      left: 0.05,
      color: '#FFFFFF',
    ),
    layers: [
      // 卡片本体。白纸压白纸只能靠投影分开，所以这里必须带 shadow。
      FrameRectLayer(
        anchor: FrameAnchor.bottomLeft,
        dx: 0.05,
        dy: 0.108,
        width: 0.34,
        height: 0.152,
        short: true,
        shadow: true,
        color: '#FFFFFF',
      ),
      // 同一位置再叠一道发丝边框：没有它，卡片边缘会和纸融掉。
      FrameRectLayer(
        anchor: FrameAnchor.bottomLeft,
        dx: 0.05,
        dy: 0.108,
        width: 0.34,
        height: 0.152,
        short: true,
        stroke: 0.0009,
        color: '#CFC8B8',
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.070,
        dy: 0.196,
        font: FrameFont.serif,
        sizeRatio: 0.026,
        color: '#1C1C1C',
        maxWidthRatio: 0.19,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date} · {time}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.070,
        dy: 0.166,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#6E6E6E',
        letterSpacingRatio: 0.08,
        maxWidthRatio: 0.19,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{model} · {focal}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.070,
        dy: 0.136,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#9C9C9C',
        letterSpacingRatio: 0.06,
        maxWidthRatio: 0.19,
        maxLines: 1,
      ),
      // 卡片下沿的登记号——墙签旁边那行小小的馆藏编号。
      FrameTextLayer(
        content: 'No. 04',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.052,
        dy: 0.078,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#B4B4B0',
        letterSpacingRatio: 0.22,
        maxLines: 1,
      ),
    ],
  );

  /// 撕页日历。上方两个装订孔、一道撕线，下方一个巨大的日期——撕页日历
  /// 这个物件最有辨识度的就是「孔 + 撕口」，而不是日期写得多大。
  ///
  /// 撕线用 `photoY: -0.010` 挂在照片上缘之外：这样横竖构图都正好落在顶部
  /// 那条留白里，写死画布比例的话有一边会切进照片。
  static const FrameTemplate dailyCalendar = FrameTemplate(
    id: 'daily_calendar',
    name: '撕页日历',
    hint: '挂钉孔 + 撕线 · 大号日期',
    category: FrameCategory.clean,
    canvas: FrameCanvas(
      top: 0.078,
      right: 0.055,
      bottom: 0.215,
      left: 0.055,
      color: '#FDFCF8',
    ),
    layers: [
      // 挂钉孔。**一个**，不是两个——墙上的撕页日历是挂在钉子上的，下面一叠
      // 页子撕掉。也顺手避开了两个坑：矩形 dx 只能朝内微调（≤0.40，绝对定位
      // 到 45% 会挂测试），而用「极短虚线段 + 圆帽」画点时，虚线是**先按理想
      // 间距数格子再等比铺满**的，格子数取决于 线长/间距 这个比值——同一个
      // 间距在横竖两版会数出 1 个或 3 个孔。居中锚点（topCenter）的 dx 恒为 0，
      // 一个方块 + 半宽圆角就是百分百居中的圆。
      FrameRectLayer(
        anchor: FrameAnchor.topCenter,
        dy: 0.026,
        width: 0.014,
        height: 0.014,
        short: true,
        radius: 0.007,
        color: '#C9BFA6',
      ),
      // 撕线。平头短口，不是圆点链——圆点读成「穿孔链条」。
      FrameLineLayer(
        fromX: 0.13,
        fromY: -0.010,
        toX: 0.87,
        toY: -0.010,
        photoY: true,
        lineWidth: 0.0030,
        dash: 0.0024,
        gap: 0.0052,
        color: '#C3BAA2',
      ),
      // 照片下沿一道发丝线，把画面和日期分开。
      FrameLineLayer(
        fromX: 0.075,
        fromY: 1.02,
        toX: 0.945,
        toY: 1.02,
        photoY: true,
        lineWidth: 0.0014,
        color: '#D8D4C8',
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomRight,
        dx: 0.062,
        dy: 0.150,
        align: FrameTextAlign.right,
        sizeRatio: 0.0180,
        color: '#6F6A5E',
        maxWidthRatio: 0.70,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date}',
        anchor: FrameAnchor.bottomRight,
        dx: 0.062,
        dy: 0.058,
        align: FrameTextAlign.right,
        font: FrameFont.serif,
        sizeRatio: 0.072,
        color: '#1F1C17',
        letterSpacingRatio: 0.01,
      ),
      FrameTextLayer(
        content: '{time}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.062,
        dy: 0.062,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#A9A498',
        letterSpacingRatio: 0.14,
      ),
    ],
  );

  /// 极简留白。均匀白边，左下参数、右下日期。最不出错的一套，
  /// 也是没有 EXIF 时的兜底。
  static const FrameTemplate minimalWhite = FrameTemplate(
    id: 'minimal_white',
    name: '极简留白',
    hint: '均匀白边 · 左下参数 · 最不出错',
    category: FrameCategory.clean,
    canvas: FrameCanvas(
      top: 0.072,
      right: 0.072,
      bottom: 0.072,
      left: 0.072,
      color: '#FFFFFF',
    ),
    layers: [
      FrameTextLayer(
        content: '{brandMark} · {focal} · {aperture} · {shutter} · {iso}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.072,
        dy: 0.034,
        font: FrameFont.mono,
        sizeRatio: 0.0152,
        color: '#8A8A8A',
        letterSpacingRatio: 0.05,
      ),
      FrameTextLayer(
        content: '{date}',
        anchor: FrameAnchor.bottomRight,
        dx: 0.072,
        dy: 0.034,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0152,
        color: '#8A8A8A',
        letterSpacingRatio: 0.1,
      ),
    ],
  );

  // ————————————————————— 暗调 —————————————————──────—

  /// 胶片齿孔。上下都留片边、两排齿孔、片边字与帧号——一段 35mm 胶片
  /// 该有的东西一件不少。上一版只有上方一排孔，看起来像贴了条虚线。
  ///
  /// 齿孔是**亮**的：胶片上的孔是透光的，画成深色就成了脏点。
  static const FrameTemplate filmSprocket = FrameTemplate(
    id: 'film_sprocket',
    name: '胶片齿孔',
    hint: '双排齿孔 · 片边字 · 帧号',
    category: FrameCategory.dark,
    canvas: FrameCanvas(
      // 135 胶片整幅宽 35mm、画幅 24mm，两侧片边各 5.5mm ≈ 0.23s。
      // 上一版只给了 0.16s：齿孔吃掉 0.083s，剩下的塞不下片边字，
      // 竖构图里那行小字被挤得几乎贴住两边。
      top: 0.20,
      right: 0.03,
      bottom: 0.20,
      left: 0.03,
      color: '#141312',
    ),
    layers: [
      // 上排齿孔。尺寸全部按真实 35mm 片（KS 齿孔）折算，画幅高 24mm = 短边：
      //   孔宽 2.794mm → 0.116s   孔高 1.981mm → 0.0825s   孔距 4.75mm → 0.198s
      //
      // 两个关键点：
      // ① **平头短口画矩形孔**。上一版用 roundCap 画成一串圆点，圆点是 8mm 片
      //    的样子；35mm 的 KS 齿孔是有直角边的长方形，平头 + 段长 0.116 正好
      //    得到 0.116×0.0825 的方块。
      // ② **孔距 0.198s，不是 0.125s**。一个 36mm 画幅只有 8 颗孔，上一版按
      //    0.125s 排出将近 20 颗，密得像是打孔器随手打的。
      //
      // y 只能是画布比例而片边是短边比例，两种构图能落脚的区间不一样宽，
      // 0.045 是横竖两版都放得下的位置；x 从 0.035 起是为了不贴着画布边。
      FrameLineLayer(
        fromX: 0.035,
        fromY: 0.045,
        toX: 0.965,
        toY: 0.045,
        lineWidth: 0.0825,
        dash: 0.116,
        gap: 0.0815,
        color: '#B9B4AC',
        opacity: 0.92,
      ),
      // 下排齿孔。
      FrameLineLayer(
        fromX: 0.035,
        fromY: 0.955,
        toX: 0.965,
        toY: 0.955,
        lineWidth: 0.0825,
        dash: 0.116,
        gap: 0.0815,
        color: '#B9B4AC',
        opacity: 0.92,
      ),
      // 片边字：厂商 / 型号 / 帧号，都在齿孔与画面之间那条带上。
      FrameTextLayer(
        content: '{brandMark} 400 · 24',
        anchor: FrameAnchor.topLeft,
        dx: 0.045,
        dy: 0.175,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#C8792F',
        letterSpacingRatio: 0.30,
        maxWidthRatio: 0.7,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '24A',
        anchor: FrameAnchor.topRight,
        dx: 0.045,
        dy: 0.175,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#6E6A63',
        letterSpacingRatio: 0.18,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{focal} · {aperture} · {shutter} · {iso}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.045,
        dy: 0.175,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#8C857C',
        letterSpacingRatio: 0.06,
        maxWidthRatio: 0.78,
        maxLines: 1,
      ),
      // 日期打在下片边上——带日期背的傻瓜机就是这么干的，也顺手占掉了
      // 右下角那一格。**别再往下塞第二行了**：dy 0.036 那行会正好落在齿孔
      // 那一排上（竖构图里尤其明显），下片边只有一行字的位置。
      FrameTextLayer(
        content: '{date}',
        anchor: FrameAnchor.bottomRight,
        dx: 0.045,
        dy: 0.175,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#6E6A63',
        letterSpacingRatio: 0.14,
        maxLines: 1,
      ),
    ],
  );

  /// 宽银幕。上下厚黑边，底部居中三行「片尾字幕」，右上角画幅标注。
  static const FrameTemplate widescreen = FrameTemplate(
    id: 'widescreen',
    name: '宽银幕',
    hint: '上下厚黑边 · 片尾字幕 · 画幅标注',
    category: FrameCategory.dark,
    canvas: FrameCanvas(
      top: 0.135,
      right: 0.03,
      bottom: 0.175,
      left: 0.03,
      color: '#0B0B0C',
    ),
    layers: [
      FrameTextLayer(
        content: '{aperture} · {shutter} · {iso}',
        anchor: FrameAnchor.bottomCenter,
        dy: 0.100,
        align: FrameTextAlign.center,
        font: FrameFont.mono,
        sizeRatio: 0.0178,
        color: '#D2D2D2',
        letterSpacingRatio: 0.22,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomCenter,
        dy: 0.062,
        align: FrameTextAlign.center,
        font: FrameFont.serif,
        sizeRatio: 0.020,
        color: '#9C9C9C',
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{model} · {focal}',
        anchor: FrameAnchor.bottomCenter,
        dy: 0.028,
        align: FrameTextAlign.center,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#6E6E6E',
        letterSpacingRatio: 0.26,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '2.39 : 1',
        anchor: FrameAnchor.topRight,
        dx: 0.045,
        dy: 0.030,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#6E6E6E',
        letterSpacingRatio: 0.30,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'SCENE 04 · TAKE 02',
        anchor: FrameAnchor.topLeft,
        dx: 0.045,
        dy: 0.030,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#6E6E6E',
        letterSpacingRatio: 0.26,
        maxLines: 1,
      ),
    ],
  );

  /// 字幕条。满幅照片，底部压一道**渐变**黑（不是硬边黑带），像影片截图
  /// 里的字幕。硬边黑带会把照片切掉一条，渐变才像画面自己暗下去。
  static const FrameTemplate subtitleBar = FrameTemplate(
    id: 'subtitle_bar',
    name: '字幕条',
    hint: '满幅 · 底部渐变字幕 · 电影截图',
    category: FrameCategory.dark,
    canvas: FrameCanvas(
      top: 0.006,
      right: 0.006,
      bottom: 0.006,
      left: 0.006,
      color: '#101010',
    ),
    layers: [
      FrameRectLayer(
        anchor: FrameAnchor.bottomCenter,
        width: 1,
        height: 0.30,
        color: '#00000000',
        color2: '#E0000000',
        gradientAngle: 90,
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomCenter,
        dy: 0.105,
        align: FrameTextAlign.center,
        sizeRatio: 0.026,
        color: '#FFFFFF',
        letterSpacingRatio: 0.04,
        maxWidthRatio: 0.84,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date} · {model}',
        anchor: FrameAnchor.bottomCenter,
        dy: 0.062,
        align: FrameTextAlign.center,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#FFFFFF',
        letterSpacingRatio: 0.12,
        opacity: 0.70,
        maxLines: 1,
      ),
    ],
  );

  /// 时间戳。几乎没有留白的细黑边相纸，橙色日期时间**压在照片里**
  /// （相机日期水印那种）。整套只有这一个动作，所以别处一律留空。
  static const FrameTemplate timestamp = FrameTemplate(
    id: 'timestamp',
    name: '时间戳',
    hint: '细黑边 · 橙色日期压在照片里',
    category: FrameCategory.dark,
    matchPriority: 4,
    canvas: FrameCanvas(
      top: 0.012,
      right: 0.012,
      bottom: 0.012,
      left: 0.012,
      color: '#0E0E0E',
    ),
    layers: [
      // 压一层极淡的渐变，让右下角的字不至于压在亮天空上看不清。
      // 必须**满宽**：只盖右下角一块的渐变会在左边缘切出一条硬线，
      // 而满宽的渐变只在顶边开始变暗，顶边 alpha 为 0，看不出边界。
      FrameRectLayer(
        anchor: FrameAnchor.bottomCenter,
        width: 1,
        height: 0.34,
        color: '#00000000',
        color2: '#8A000000',
        gradientAngle: 90,
      ),
      FrameTextLayer(
        content: '{date}',
        anchor: FrameAnchor.bottomRight,
        dx: 0.055,
        dy: 0.082,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.030,
        color: '#F2A03C',
        letterSpacingRatio: 0.04,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{time}',
        anchor: FrameAnchor.bottomRight,
        dx: 0.055,
        dy: 0.052,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.019,
        color: '#F2C89A',
        letterSpacingRatio: 0.10,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{brandMark} · {focal} · {aperture} · {iso}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.030,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#E8E2D8',
        letterSpacingRatio: 0.16,
        opacity: 0.85,
        maxWidthRatio: 0.62,
        maxLines: 1,
      ),
    ],
  );

  // ————————————————————— 彩色 —————————————————————
  //
  // 彩色这一类跟着照片取色，所以画面上必须有**一块实色**，否则「取色」
  // 只体现在一圈白边上，等于没做。

  /// 双色块。照片顶到上/左/右三边，下面是**一块实色**——取照片平均色，
  /// 自动压暗到能压白字，反白排版。
  ///
  /// 上一版三边都留了色边，结果是「照片贴在一块灰卡纸上」：底色与色带连成
  /// 一圈，看不出「两块」。留白一去掉，边界就变成硬切线，两块才成立。
  static const FrameTemplate duotoneBand = FrameTemplate(
    id: 'duotone_band',
    name: '双色块',
    hint: '照片顶边 · 一块实色 · 反白排版',
    category: FrameCategory.color,
    canvas: FrameCanvas(
      top: 0,
      right: 0,
      bottom: 0.215,
      left: 0,
      color: '#2A2422',
      colorFromPhoto: true,
    ),
    layers: [
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.118,
        font: FrameFont.brand,
        sizeRatio: 0.036,
        color: '#FFFFFF',
        maxWidthRatio: 0.68,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{model} · {focal} · {aperture}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.055,
        dy: 0.078,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#FFFFFF',
        letterSpacingRatio: 0.08,
        opacity: 0.82,
        maxWidthRatio: 0.66,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date}',
        anchor: FrameAnchor.bottomRight,
        dx: 0.055,
        dy: 0.118,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#FFFFFF',
        letterSpacingRatio: 0.1,
        opacity: 0.82,
        maxLines: 1,
      ),
    ],
  );

  /// 顶部色带。色带在上、照片在下——与「双色块」正好上下颠倒，一眼能分。
  /// 反白的标题压在色带里，色带下面还有一行小字，像一则杂志栏目。
  ///
  /// 色带必须 `fullWidth`：宽度按短边算的话，横构图里它只有画布的三分之二，
  /// 两头各露一块白，看起来像忘了铺满（用户第一眼就抓到过）。
  static const FrameTemplate topBand = FrameTemplate(
    id: 'top_band',
    name: '顶部色带',
    hint: '顶部色带 · 反白标题 · 照片在下',
    category: FrameCategory.color,
    canvas: FrameCanvas(
      top: 0.16,
      right: 0.045,
      bottom: 0.085,
      left: 0.045,
      color: '#F6F4EE',
    ),
    layers: [
      FrameRectLayer(
        anchor: FrameAnchor.topCenter,
        height: 0.16,
        fullWidth: true,
        color: '#1F4E4A',
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.topCenter,
        dy: 0.052,
        align: FrameTextAlign.center,
        font: FrameFont.brand,
        sizeRatio: 0.030,
        color: '#F4EFE4',
        letterSpacingRatio: 0.04,
        maxWidthRatio: 0.80,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'TRAVEL NOTE · {date}',
        anchor: FrameAnchor.topCenter,
        dy: 0.108,
        align: FrameTextAlign.center,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#9FC0B8',
        letterSpacingRatio: 0.34,
        maxWidthRatio: 0.86,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{model} · {focal} · {aperture} · {shutter} · {iso}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.045,
        dy: 0.030,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#8A8578',
        letterSpacingRatio: 0.04,
        maxWidthRatio: 0.82,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{filename}',
        anchor: FrameAnchor.bottomRight,
        dx: 0.045,
        dy: 0.030,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#B4AFA2',
        letterSpacingRatio: 0.16,
        maxLines: 1,
      ),
    ],
  );

  // ———————————————— 票券家族（第六十七轮）————————————————
  //
  // 参考两处真实票券设计补的五套。上一轮的票根已经用掉了四种撕法
  // （横撕 / 竖撕 / 双排齿孔 / L 形撕口），所以这一轮**不能再动撕线**，
  // 只能换信息区的组织结构：
  //
  // | 模板 | 信息区怎么组织 | 为什么值得单独一套 |
  // |---|---|---|
  // | 景区门票 | 两条横线夹一行「票价 / 有效期 / 编号」 | 票券的功能全在票价栏 |
  // | 副券票 | 一排大圆孔 + 一个巨大编号 | 打孔线 ≠ 撕线，间距差三倍 |
  // | 旅程票 | 起终点线路（两点一线） | 车票的核心是「从哪到哪」 |
  // | 亚麻票根 | 橄榄绿衬布 + 象牙票纸 + 满宽条码 | 唯一一套有「衬底」的票 |
  // | 邮票 | 画布四边一圈齿 | 四边齿，不是上下两条 |

  /// 景区门票。顶部一条墨绿票头写景点名，照片夹在中间，底部是**表格化
  /// 的信息区**：两条横线夹一行「票价 / 有效期 / 编号」。
  ///
  /// 票券上最不能省的从来不是装饰，是这三栏——一张没有票价和有效期的
  /// 票根，看起来只是「印了字的纸」。
  ///
  /// 三栏用左 / 中 / 右三种对齐压在**同一条基线**上，比三块各自居中的
  /// 文字更像「表格里填的」。上线重、下线轻也是印刷品的通例。
  static const FrameTemplate scenicTicket = FrameTemplate(
    id: 'scenic_ticket',
    name: '景区门票',
    hint: '墨绿票头 · 票价三栏 · 象牙票纸',
    category: FrameCategory.paper,
    matchPriority: 3,
    canvas: FrameCanvas(
      top: 0.130,
      right: 0.05,
      bottom: 0.26,
      left: 0.05,
      color: '#F4EDDC',
    ),
    layers: [
      // 票头：满宽色带，从画布顶边一直铺到照片上沿（0.112 = top）。
      FrameRectLayer(
        anchor: FrameAnchor.topCenter,
        width: 1,
        height: 0.130,
        fullWidth: true,
        color: '#1F3B2E',
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.topLeft,
        dx: 0.055,
        dy: 0.032,
        font: FrameFont.serif,
        sizeRatio: 0.030,
        color: '#F4EDDC',
        maxWidthRatio: 0.60,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'SCENIC AREA · ADMISSION',
        anchor: FrameAnchor.topLeft,
        dx: 0.058,
        dy: 0.082,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#C9D3C2',
        letterSpacingRatio: 0.26,
        maxWidthRatio: 0.50,
        maxLines: 1,
      ),
      // 表格上线。表格的四条边都得是真水平/真垂直——表格线一歪，
      // 里头的字即使摆正也像贴歪了。
      FrameLineLayer(
        fromX: 0.045,
        fromY: 1.050,
        toX: 0.955,
        toY: 1.050,
        photoY: true,
        lineWidth: 0.0018,
        color: '#C6B99B',
      ),
      // 表格下线（细一档）。
      FrameLineLayer(
        fromX: 0.045,
        fromY: 1.140,
        toX: 0.955,
        toY: 1.140,
        photoY: true,
        lineWidth: 0.0009,
        color: '#C6B99B',
      ),
      FrameTextLayer(
        content: '票价 ¥ 80',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.058,
        dy: 0.155,
        font: FrameFont.mono,
        sizeRatio: 0.0175,
        color: '#3A3226',
        letterSpacingRatio: 0.06,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '有效期 {date}',
        anchor: FrameAnchor.bottomCenter,
        dy: 0.155,
        align: FrameTextAlign.center,
        font: FrameFont.mono,
        sizeRatio: 0.0175,
        color: '#3A3226',
        letterSpacingRatio: 0.06,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'No. 004271',
        anchor: FrameAnchor.bottomRight,
        dx: 0.058,
        dy: 0.155,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0175,
        color: '#3A3226',
        letterSpacingRatio: 0.10,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '限当日一人一次 · 撕下副券无效',
        anchor: FrameAnchor.bottomCenter,
        dy: 0.028,
        align: FrameTextAlign.center,
        sizeRatio: 0.0155,
        color: '#8C8168',
        maxLines: 1,
      ),
    ],
  );

  /// 副券票。中间不是撕线，是**一排打出来的圆孔**——撕线是「可以撕」，
  /// 打孔线是「已经准备好撕了」，两者间距差三倍以上：撕线 4‰，打孔 15%。
  ///
  /// 副券上只有一个东西：巨大编号。真实票券的编号是功能不是装饰，
  /// 所以它当这一套唯一的大字，别的一律压小。
  static const FrameTemplate couponTicket = FrameTemplate(
    id: 'coupon_ticket',
    name: '副券票',
    hint: '一排圆孔 · 巨大编号 · 副券在下',
    category: FrameCategory.paper,
    matchPriority: 2,
    canvas: FrameCanvas(
      top: 0.05,
      right: 0.052,
      bottom: 0.305,
      left: 0.052,
      color: '#F7F1E3',
    ),
    layers: [
      // 打孔线。孔距 0.115s：横构图数出 13 颗、竖构图 9 颗，正是真实
      // 票根一排孔的数量级（票宽 80mm、孔距 8mm ⇒ 10 颗）。
      // 孔要画得比撕线粗一档（0.024 对 0.011），不然缩到手机上就只剩
      // 一串浅色小点，读不出「打孔」。
      FrameLineLayer(
        fromX: 0.014,
        fromY: 1.058,
        toX: 0.986,
        toY: 1.058,
        photoY: true,
        lineWidth: 0.024,
        dash: 0.0003,
        gap: 0.115,
        roundCap: true,
        color: '#C2AF8C',
      ),
      FrameTextLayer(
        content: 'ADMIT ONE',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.058,
        dy: 0.175,
        font: FrameFont.mono,
        sizeRatio: 0.0180,
        color: '#6E644D',
        letterSpacingRatio: 0.28,
        maxWidthRatio: 0.70,
        maxLines: 1,
      ),
      // 唯一的大字。
      FrameTextLayer(
        content: 'No. 004271',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.052,
        dy: 0.092,
        font: FrameFont.mono,
        sizeRatio: 0.046,
        color: '#2B2620',
        letterSpacingRatio: 0.02,
        maxWidthRatio: 0.72,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date} · {time}',
        anchor: FrameAnchor.bottomRight,
        dx: 0.058,
        dy: 0.042,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#8A7E63',
        letterSpacingRatio: 0.12,
        maxLines: 1,
      ),
    ],
  );

  /// 旅程票。票面中间是一条**起终点线路**：实心圆（出发）— 虚线 — 实心圆
  /// （到达），两颗圆上方各一个地名。
  ///
  /// 车票 / 船票 / 机票的信息核心从来不是日期，是「从哪到哪」。所以这一套
  /// 连条码都不放——线路图本身就是它的图形。
  static const FrameTemplate waybill = FrameTemplate(
    id: 'waybill',
    name: '旅程票',
    hint: '起终点线路 · 两端地名 · 米灰纸',
    category: FrameCategory.paper,
    matchPriority: 6,
    canvas: FrameCanvas(
      top: 0.055,
      right: 0.052,
      bottom: 0.30,
      left: 0.052,
      color: '#F2EEE3',
    ),
    layers: [
      // 线路用 photoY 1.10（跟着照片走，站在照片下沿 10% 处）。
      //
      // 试过画布归一化，不行：横构图照片高 2000、竖构图 3000，同一个
      // frac 在两版下落点差 0.077 短边，横版里线路会离开地名一百多像素。
      // 跟着照片走，两版都在「照片下沿 + 一成」的位置，和地名一起动。
      //
      // 出发站：实心圆（用极短虚线段 + 圆帽画点）。
      FrameLineLayer(
        fromX: 0.055,
        fromY: 1.10,
        toX: 0.057,
        toY: 1.10,
        photoY: true,
        lineWidth: 0.024,
        dash: 0.0003,
        gap: 0.0003,
        roundCap: true,
        color: '#2F2A22',
      ),
      // 线路本体。
      FrameLineLayer(
        fromX: 0.083,
        fromY: 1.10,
        toX: 0.917,
        toY: 1.10,
        photoY: true,
        lineWidth: 0.0022,
        dash: 0.0022,
        gap: 0.0046,
        color: '#8A8069',
      ),
      // 到达站：朱红圆点，与出发站的黑点区分「去 / 到」。
      FrameLineLayer(
        fromX: 0.943,
        fromY: 1.10,
        toX: 0.945,
        toY: 1.10,
        photoY: true,
        lineWidth: 0.024,
        dash: 0.0003,
        gap: 0.0003,
        roundCap: true,
        color: '#8A2F22',
      ),
      FrameTextLayer(
        content: '深圳',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.052,
        dy: 0.225,
        sizeRatio: 0.026,
        color: '#2F2A22',
        maxWidthRatio: 0.30,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '大鹏',
        anchor: FrameAnchor.bottomRight,
        dx: 0.052,
        dy: 0.225,
        align: FrameTextAlign.right,
        sizeRatio: 0.026,
        color: '#2F2A22',
        maxWidthRatio: 0.30,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date} · 08:42 开 · 二等座 ¥ 46',
        anchor: FrameAnchor.bottomCenter,
        dy: 0.050,
        align: FrameTextAlign.center,
        font: FrameFont.mono,
        sizeRatio: 0.0155,
        color: '#6E644D',
        letterSpacingRatio: 0.08,
        maxWidthRatio: 0.86,
        maxLines: 1,
      ),
    ],
  );

  /// 亚麻票根。灰橄榄绿衬布 + 暖象牙票纸 + 近黑油墨——票根里最「不新
  /// 不旧」的一组，比米黄更沉、比纯白更暖。
  ///
  /// 衬布只能用**一圈粗描边**画：渲染器把照片画在所有图层之前，实心矩形
  /// 会整块盖住照片，只有描边落在照片之外的那一圈里。
  ///
  /// 主视觉是照片下方那条**满宽大条码**——这一套不靠撕线也不靠齿孔，
  /// 靠「码比字大」这件事立住。
  static const FrameTemplate linenPass = FrameTemplate(
    id: 'linen_pass',
    name: '亚麻票根',
    hint: '橄榄绿衬布 · 暖象牙票纸 · 满宽条码',
    category: FrameCategory.paper,
    matchPriority: 7,
    canvas: FrameCanvas(
      top: 0.068,
      right: 0.068,
      bottom: 0.32,
      left: 0.068,
      color: '#F2EAD8',
    ),
    layers: [
      // 衬布：内缘在 0.010 + 0.032 = 0.042s，比照片留白 0.068s 小，
      // 永远不会压到照片。
      FrameRectLayer(
        fullBleed: true,
        inset: 0.010,
        stroke: 0.032,
        color: '#5C6354',
      ),
      // 满宽大条码，紧贴照片下沿——整张票根的「码区」。
      //
      // 位置只能用 photoY 且必须贴着照片：照片是 3:2，竖构图里照片高是
      // 短边的 1.5 倍、横构图只有 0.67 倍，同一个「离画布底」在三样东西
      // 之间会互相换位。贴着照片反而最稳——它跟着照片走，两版都在标题
      // 之上、编号之下。
      FrameLineLayer(
        fromX: 0.072,
        fromY: 1.03,
        toX: 0.928,
        toY: 1.03,
        photoY: true,
        lineWidth: 0.040,
        dash: 0.0026,
        gap: 0.0070,
        jitter: 0.62,
        seed: 53,
        color: '#2B2620',
      ),
      FrameTextLayer(
        content: '{custom}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.078,
        dy: 0.150,
        font: FrameFont.serif,
        sizeRatio: 0.036,
        color: '#231F1A',
        maxWidthRatio: 0.66,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date} · {time}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.078,
        dy: 0.052,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#5C5344',
        letterSpacingRatio: 0.08,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '0042 7183',
        anchor: FrameAnchor.bottomRight,
        dx: 0.078,
        dy: 0.052,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#6B6252',
        letterSpacingRatio: 0.24,
        maxLines: 1,
      ),
    ],
  );

  /// 邮票。四周一圈齿——不是上下两条，是**四边都有**。
  ///
  /// 齿的成因很具体：把一排圆点**画在画布边缘**，画布外的那一半被裁掉，
  /// 剩下的半个圆就是齿。所以四条线的坐标都取 0.0 / 1.0，一个像素都
  /// 不往内缩；`lineWidth` 是齿的直径（0.08s ≈ 真实邮票 4% 齿高 × 2）。
  ///
  /// 四角会各叠两颗齿，正好像真邮票的角（那里本来就是半个齿）。
  static const FrameTemplate stampTicket = FrameTemplate(
    id: 'stamp_ticket',
    name: '邮票',
    hint: '四边一圈齿 · 窄白边 · 右下邮资',
    category: FrameCategory.paper,
    canvas: FrameCanvas(
      top: 0.10,
      right: 0.10,
      bottom: 0.165,
      left: 0.10,
      color: '#FBF6EA',
    ),
    layers: [
      // 上齿。
      FrameLineLayer(
        fromX: 0.0,
        fromY: 0.0,
        toX: 1.0,
        toY: 0.0,
        lineWidth: 0.08,
        dash: 0.0003,
        gap: 0.080,
        roundCap: true,
        color: '#DED2B4',
      ),
      // 下齿。
      FrameLineLayer(
        fromX: 0.0,
        fromY: 1.0,
        toX: 1.0,
        toY: 1.0,
        lineWidth: 0.08,
        dash: 0.0003,
        gap: 0.080,
        roundCap: true,
        color: '#DED2B4',
      ),
      // 左齿。
      FrameLineLayer(
        fromX: 0.0,
        fromY: 0.0,
        toX: 0.0,
        toY: 1.0,
        lineWidth: 0.08,
        dash: 0.0003,
        gap: 0.080,
        roundCap: true,
        color: '#DED2B4',
      ),
      // 右齿。
      FrameLineLayer(
        fromX: 1.0,
        fromY: 0.0,
        toX: 1.0,
        toY: 1.0,
        lineWidth: 0.08,
        dash: 0.0003,
        gap: 0.080,
        roundCap: true,
        color: '#DED2B4',
      ),
      FrameTextLayer(
        content: 'CHINA',
        anchor: FrameAnchor.topCenter,
        dy: 0.056,
        align: FrameTextAlign.center,
        font: FrameFont.mono,
        sizeRatio: 0.0162,
        color: '#7A6E55',
        letterSpacingRatio: 0.42,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: 'POSTAGE ¥ 1.20',
        anchor: FrameAnchor.bottomRight,
        dx: 0.098,
        dy: 0.056,
        align: FrameTextAlign.right,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#7A6E55',
        letterSpacingRatio: 0.14,
        maxLines: 1,
      ),
      FrameTextLayer(
        content: '{date}',
        anchor: FrameAnchor.bottomLeft,
        dx: 0.098,
        dy: 0.056,
        font: FrameFont.mono,
        sizeRatio: 0.0150,
        color: '#9C9179',
        letterSpacingRatio: 0.12,
        maxLines: 1,
      ),
    ],
  );
}
