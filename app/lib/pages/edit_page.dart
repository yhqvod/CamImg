import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_widgets.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../adjust/adjust_painter.dart';
import '../adjust/adjust_schema.dart';
import '../adjust/adjust_shader.dart';
import '../adjust/adjustments.dart';
import '../adjust/body_anchor.dart';
import '../adjust/beauty_style.dart';
import '../adjust/blemish.dart';
import '../adjust/body_groups.dart';
import '../adjust/brow_shape.dart';
import '../adjust/crop.dart';
import '../adjust/curve.dart';
import '../adjust/edit_doc.dart';
import '../adjust/face_anchor.dart';
import '../adjust/face_features.dart';
import '../adjust/face_warp.dart';
import '../adjust/makeup_field.dart';
import '../adjust/seg_mask.dart';
import '../adjust/skin_tone.dart';
import '../adjust/sky_tones.dart';
import '../adjust/wrinkle_field.dart';
import '../adjust/tooth_field.dart';
import '../adjust/edit_renderer.dart';
import '../adjust/filter.dart';
import '../adjust/heal_warp.dart';
import '../adjust/image_stats.dart';
import '../adjust/lens_profile.dart';
import '../adjust/mask.dart';
import '../adjust/module_preview.dart';
import '../adjust/portrait_anchor.dart';
import '../adjust/portrait_groups.dart';
import '../adjust/portrait_items.dart';
import '../adjust/brush_mask.dart';
import '../models/photo.dart';
import '../raw/exif_reader.dart';
import '../raw/exif_writer.dart';
import '../services/ai_mask_service.dart';
import '../services/edit_clipboard.dart';
import '../services/edit_store.dart';
import '../services/gallery_service.dart';
import '../services/line_detector.dart';
import '../services/media_bridge.dart';
import '../services/preset_store.dart';
import '../widgets/adaptive_chip_row.dart';
import '../widgets/color_panels.dart';
import '../widgets/crop_controls.dart';
import '../widgets/crop_overlay.dart';
import '../widgets/curve_editor.dart';
import '../export/export_encoder.dart';
import '../frame/frame_export.dart';
import '../widgets/export_sheet.dart';
import '../widgets/eye_toggle.dart';
import '../widgets/face_pick_overlay.dart';
import '../widgets/hint_line.dart';
import '../widgets/histogram.dart';
import '../widgets/info_sheet.dart';
import '../widgets/lr_slider.dart';
import '../widgets/mask_overlay.dart';
import '../widgets/module_bar.dart';
import '../widgets/pinch_zoom.dart';
import '../widgets/quad_overlay.dart';
import '../widgets/spread_column.dart';
import '../widgets/spot_overlay.dart';
import 'preset_library_page.dart';

Color get _kBg => appTheme.bg;
Color get _kPanel => appTheme.surface;
Color get _kLine => appTheme.line;
Color get _kText => appTheme.text;
Color get _kSub => appTheme.subtext;
Color get _kAccent => appTheme.accent;
/// 模块枚举住在 adjust 层（[EditModule]），这里保留短别名，
/// 让页面里的 `_Module.xxx` 写法不用全改。
typedef _Module = EditModule;

/// 编辑页：Lightroom 手机版风格的全功能非破坏性工作区。
class EditPage extends StatefulWidget {
  final Photo photo;

  /// 桌面壳把本页当工作区子页嵌入，没有外层 Navigator 可 pop。
  /// 传了就回调它（切回图库），手机端不传仍走原来的 Navigator.pop。
  final VoidCallback? onBack;

  /// 桌面端用 Lightroom 式布局：左侧导航器/预设/历史、中央大预览、
  /// 右侧直方图 + 可折叠调整组，底部胶片条由桌面壳提供。
  ///
  /// 手机端不传（false），仍是「预览在上、面板在下」的竖屏布局。
  /// 面板内容、调整逻辑、浮层交互全部复用，只换摆放方式。
  final bool lightroom;

  /// 桌面右侧调整栏宽度。手机端用不到。
  static const double desktopPanelWidth = 330;

  /// 桌面左侧导航器栏宽度。240 让预设网格能排两列且文字不被挤断。
  static const double desktopNavWidth = 240;

  const EditPage({
    super.key,
    required this.photo,
    this.onBack,
    this.lightroom = false,
  });

  @override
  State<EditPage> createState() => _EditPageState();
}

class _EditPageState extends State<EditPage> {
  final GalleryService _gallery = GalleryService();

  Uint8List? _sourceBytes;
  ui.Image? _previewImage; // 解码后的原图（最长边 1600）
  ui.Image? _workImage; // 应用裁剪/旋转后的工作图
  ui.Image? _thumbImage; // 预设缩略图用（最长边 200）
  ui.Image? _lutImage;
  ui.Image? _linearLut;
  AdjustShader? _shader;
  AdjustShader? _thumbShader;
  AdjustShader? _exportShader;
  AdjustShader? _statsShader;

  PhotoRecord _record = PhotoRecord.empty;
  List<Filter> _customFilters = [];
  Set<String> _favorites = <String>{};
  ExifData _exif = const ExifData();

  _Module _module = _Module.presets;
  bool _panelExpanded = true;
  bool _showOriginal = false;
  bool _showHistogram = false;

  /// 面板眼睛：点按留下来的持久状态，每个模块各管各的，切模块不清空。
  /// 只影响预览，绝不写进 [_doc] —— 历史、sidecar 和导出仍带全部调整。
  final Set<EditModule> _eyeOff = <EditModule>{};

  /// 长按眼睛时临时反转的那个模块，松手立刻置回 null。
  EditModule? _eyePeek;

  /// 第一次点按时顺带教会「长按」，之后只报状态，不反复打扰。
  bool _eyeHintShown = false;

  Set<EditModule> get _eyeHiddenModules =>
      effectiveHidden(_eyeOff, _eyePeek);

  bool _eyeHidden(EditModule m) => _eyeHiddenModules.contains(m);

  /// 预览的双指缩放（照片 + 裁剪框 / 蒙版浮层一起缩放）。
  final PinchZoomController _zoomCtl = PinchZoomController();

  /// 直方图浮层的左上角位置。null = 还没拖过，用默认的左上角。
  ///
  /// 存的是「上一次拖到哪」，不落盘：这是临时摆放，不是编辑状态。
  Offset? _histPos;

  /// 四点透视的「调整态」：预览退回未变形的图并显示可拖四角。
  /// 松手提交后自动关闭，画面变成拉正的结果；离开裁剪模块也会关闭，
  /// 免得别处一直显示一张没应用透视的图。
  bool _quadAdjusting = false;
  String? _feedback;
  int _colorTab = 0;
  int _curveChannel = 0;

  /// 蒙版面板里当前选中的那个（下标，对应 `_doc.masks`）。
  /// 画面上的拖动只作用于它，其余蒙版画成半透明作为参照。
  int _activeMask = 0;

  /// 本机 AI 蒙版推理中。Core ML 跑 1024² 要一两秒，
  /// 期间对应按钮显示进度，避免用户以为点击没生效又点一次。
  bool _aiMaskBusy = false;
  String _aiBusyLabel = '';

  /// 「叠加预览」：把哪个蒙版的覆盖范围在画面上染色显示（下标，对应
  /// `_doc.masks`）。null = 不显示。点蒙版卡片切换——点同一个卡片两次
  /// 就关掉，方便对比「加了蒙版」和「没加」的差别。
  int? _maskPeek;

  /// 画笔蒙版的权重纹理：笔触一变就要重新栅格化，渲染入口都读这张图。
  ui.Image? _brushTexture;
  String _brushSig = '';
  bool _brushBusy = false;
  bool _brushPending = false;

  /// 正在画的那一笔（松手时才算进历史，拖动过程不记）。
  BrushStroke? _liveStroke;

  /// 修复画笔的偏移场与液化的位移场。
  ///
  /// 和画笔权重纹理一样是「随文档变就重建」的产物，但重建代价低得多：
  /// 只有落一个章才會变，拖滑杆不动它。
  ui.Image? _healTexture;
  ui.Image? _warpTexture;
  String _fieldSig = '';
  bool _fieldBusy = false;
  bool _fieldPending = false;

  /// 面部整形位移场。自带缓存，只在地标或 13 个几何参数变化时重烘——
  /// 拖磨皮、亮度、蒙版都不会碰它。
  ///
  /// 单独放一个对象而不是两个 ui.Image：它要记住「这张是按什么参数烘的」，
  /// 而那正是 [_fieldSig] 管不到的东西（几何参数不在 fieldSig 里时，
  /// 拖瘦脸滑杆画面会完全不动，而且查起来像渲染坏了）。
  final FaceWarpCache _faceWarp = FaceWarpCache();

  /// 语义分割掩码（RGBA = 皮肤 / 头发 / 衣服 / 背景），96×96。
  ///
  /// 一次识别就给全部「按区域生效」的功能用：磨皮 / 匀肤 / 美白 / 肤色
  /// 冷暖吃 R 通道，头发柔顺吃 G、衣服平整吃 B、背景虚化吃 A。
  ///
  /// 它只在检测到人像之后才有值，且**不随任何滑杆变化**——所以不进
  /// [_fieldSig]，重建时机只有「换照片」和「点重新识别」两处。
  ui.Image? _segImage;

  /// 掩码的类别图（内存里那份，和 [_segGrid] 同源）。
  ///
  /// 为什么要分成「类别图」与「ui.Image」两份：类别图能存进文档，
  /// 图片不能。渲染用后者、落盘用前者，两者由 [SegMask] 互转。
  Uint8List? _autoSegGrid;

  /// 瑕疵分布图（[BlemishField] 的产物）：R 痘 / G 斑 / B 亮斑。
  ///
  /// 和 [_segImage] 一样只活在内存里——文档里存的是**位置表**
  /// （`doc.blemish`），纹理按它在需要时重建。所以重开编辑页、相册批量
  /// 导出、相框页缩略图都能画出同一批痘。
  ui.Image? _blemishImage;

  /// 检测出来的斑点（内存态）。推祛痘滑杆时按它写进 `doc.blemish`——
  /// 和 segGrid 同一个约定：不在打开照片时就改写文档，只有用户真的调了
  /// 这一组参数才落盘。
  List<BlemishSpot> _blemishSpots = const [];

  /// 牙齿掩码（[ToothField] 的产物）：R = 这个像素是牙的权重。
  ///
  /// 和瑕疵图一样只活在内存里，但**不落盘**——掩码本身就是从
  /// `FaceFeatures` 的内唇四点 + 工作图算出来的，重开编辑页按同一份输入
  /// 重算得到同一张图，存它只会让 sidecar 胖一倍。
  ui.Image? _toothImage;

  /// 妆区图（[MakeupField]）：纯几何，跟着人脸特征走。
  /// 口红 / 腮红 / 眼影 / 祛妆 / 唇纹五处共用，所以只要有特征就一直留着。
  ui.Image? _makeupImage;

  /// 纹路图（[WrinkleField]）：要跑 DoG，按需生成——九项祛纹里有一根
  /// 被拖起来才做，否则「打开照片」就要白等 300ms。
  ui.Image? _wrinkleImage;

  /// 纹路检测是否正在跑。九项祛纹共用一张图，所以并发入口只有一个：
  /// 用户快速把两根祛纹滑杆都拖起来时，第二根不该再排一次检测。
  bool _wrinkleBusy = false;


  /// 修复画笔 / 液化的工具设置。
  double _dabRadius = 0.035;
  double _dabStrength = 0.92;
  /// 取样方向：0 = 上，1 = 右，2 = 下，3 = 左。默认向上（痘印周围通常
  /// 还是同一块皮肤，命中率最高）。
  int _dabDirection = 0;
  double _warpRadius = 0.10;
  /// 0 = 推，1 = 收（瘦脸），2 = 放（大眼）。
  int _warpMode = 0;

  /// 人像工作区是否打开。
  ///
  /// 人像不是「第十个调整模块」，而是一套独立的修脸工作区：进来之后
  /// 底部栏整条换成「皮肤 / 五官 / 妆容」，[module] 固定为
  /// [EditModule.beauty]，出口是左下角的「调整」。
  bool _portraitMode = false;

  /// 进人像之前停在哪个模块，退出时回到原处。
  EditModule _portraitReturn = EditModule.presets;

  /// 人像分类：0 皮肤、1 五官、2 妆容。
  ///
  /// 三项分类比原来的「基础 / 五官」两页更贴近拍照的人怎么想问题：
  /// 皮肤是整片的事，五官是某个部位的事，妆容是「加点颜色」。
  int _portraitTab = 0;

  /// 身形工作区是否打开。
  ///
  /// 和人像是**两间房**，不是同一间的两个抽屉：美颜改的是脸（五官比例、
  /// 肤色、妆容），身形改的是躯干与四肢（宽窄、长度）。两者的锚点、
  /// 依赖、失败原因完全不一样，混在一个底栏里会互相干扰。

  /// 进身形之前停在哪个模块，退出时回到原处。

  /// 二级分类的下标（面部第 0..3 层、身形第 0..3 层）。
  ///
  /// 一级分类共用一个下标，切一级分类时归零：每个一级分类的二级层次
  /// 数量与含义都不一样（脸型 vs 整体），记住上一个分类停在哪一层只会
  /// 让人一进来看到莫名其妙的滑杆。
  int _portraitSub = 0;

  /// 项行里当前选中的参数键——面板下半截显示**这一项**的滑杆。
  ///
  /// v1.3.24 起人像面板不再「一屏罗列全部滑杆」，而是「一行圆形图标 +
  /// 一根滑杆」：图标那一行是让人扫的，滑杆只给选中的那一项。像素蛋糕
  /// 那一类 App 的人像面板都是这个结构，原因是项太多——面部重塑一层
  /// 二十四项，一屏摆不下二十四根滑杆，摆下了也找不到。
  ///
  /// 存**键**而不是下标：加参数、调顺序之后下标会指向别人，而用户心里
  /// 记的是「我刚才在调黑眼圈」。键在 schema 里不存在时（删过参数）由
  /// [_portraitSelected] 回退到第一项，不会崩。
  String? _portraitItem;

  /// 当前调的是哪一侧：-1 画面左 / 0 双侧 / +1 画面右。
  ///
  /// 只对 [FaceWarpGeometry.sidedKeys] 那十四项有意义（眼睛九项 + 眉形五
  /// 项）。一只眼大一只小是真实存在的不对称，共用一个滑杆时用户**没有
  /// 任何办法**把它们调成一样大——所以这几项必须能分开调。
  ///
  /// 存的是「当前在编辑哪个槽」，不是「值」：双侧写 `<key>`，单侧写
  /// `<key>.L` / `<key>.R`，后者非零时覆盖前者（见 face_warp 的 sideValue）。
  int _portraitSide = 0;

  /// 自动检测到的身形锚点（内存态，不落盘）。
  ///
  /// 和人脸锚点同样的规矩：轮廓分析结果不是一次编辑，不写进文档、
  /// 不进历史、不进 sidecar。只有真的推了身形滑杆才跟着参数落盘。
  BodyAnchor? _autoBody;

  /// 已经跑过一次身形检测（无论成败），避免每进一次面板都扫一遍。
  bool _bodyTried = false;

  /// 正在跑轮廓分析。同步原生计算，要给转圈反馈。
  bool _bodyBusy = false;

  /// 自动检测到的人脸锚点（内存态，不落盘）。
  ///
  /// 打开照片就在后台跑一次，不需要用户点任何按钮。它不写进 [EditDoc]，
  /// 因为「这张照片有人脸」不是一次编辑——进历史、进 sidecar、进撤销栈
  /// 都会让用户莫名其妙。真正要出片时（推了五官滑杆）才写进文档。
  FaceAnchor? _autoFace;

  /// 从 478 点压出来的 24 个地标（内存态）。面部重塑的位移场按它算。
  ///
  /// 和 [_autoFace] 一起在 [_detectFace] 里填。落盘的那份在
  /// [EditDoc.faceFeatures]——只有用户真的推了几何滑杆才会写进去，
  /// 「这张照片有脸」本身不算一次编辑。
  FaceFeatures? _autoFeatures;

  /// 最近一次人像感知的**原始结果**（478 点 / 33 点 / 分割）。
  ///
  /// 内存态，不落盘：它是所有修饰功能的几何字典，太重（上千个浮点）
  /// 而且随时可以由一次检测重建。落盘的只有从上头派生出来的
  /// `_autoFace` / `_autoBody` 那两个十几标量的小对象。
  PortraitAnchor? _portrait;

  /// 产生 [_portrait] 时的画面宽高比。眼距、眼半径这些「按短边归一化」
  /// 的量都要用它换算，画面变了就得重算。
  double _portraitAspect = 1.0;

  /// [_portrait] 是按哪份文档算的。裁剪 / 旋转之后坐标系就变了，
  /// 旧点必须作废——否则眼睛会落在离脸半米远的地方。
  EditDoc? _portraitDoc;


  /// 正在跑人脸检测。检测是同步原生计算，要给个转圈反馈。
  bool _faceBusy = false;

  /// 已经自动检测过一次（无论成败）。避免重复跑：一张风景照每次进面板
  /// 都检测一遍，每次都要转两秒圈。
  bool _faceTried = false;

  /// 必须要有人脸锚点才生效的美颜参数。
  ///
  /// 其余几项（磨皮 / 均匀 / 美白 / 肤色）是整片皮肤的处理，没有锚点也能
  /// 跑；这些是「某个部位」的，着色器按 `uFaceOn` 整组门控。
  ///
  /// 几何键从 [FaceWarpGeometry.keys] 现算，不手抄。上一轮这里是手写的
  /// 常量表，加面部重塑那十一项时漏了同步——编辑页有 `FaceWarpGeometry`
  /// 直接算，看不出任何异常；而相框页、批量导出、编辑缩略图走的是
  /// `EditRenderer.render`，那里只认这张表，于是**预览大眼瘦脸、成品退回
  /// 椭圆**。手抄的表迟早再漏一次，改成派生。
  static final Set<String> _faceKeys = {
    ...FaceWarpGeometry.keys,
    'brightEyes',
    'darkCircle',
    // 祛红眼和亮眼同一套几何（巩膜椭圆），只是改动方式不同：一个提亮、
    // 一个去红。它不需要地标，也不需要瑕疵图，但需要人脸锚点。
    'redEye',
    'teethWhite',
    'blush',
    'sculpt',
    'lipTint',
    'lipHue',
    // 眉妆四项：颜料本身只需要人脸锚点，但色带是沿「眉头 / 眉峰 / 眉尾」
    // 三点画的——三点来自地标，所以它们同时也属于「得把地标写进文档」
    // 的那一类（见 [_setParam] 里的 writesFeat）。
    ...browShapeKeys,
  };

  /// 单侧参数键（`xxx.L` / `xxx.R`）所属的主键。
  ///
  /// 锚点落盘、置灰判定、项行「已改过」全部按主键走：`bigEyes.L` 不是
  /// schema 里的参数，`_faceKeys.contains('bigEyes.L')` 恒为 false，直接
  /// 拿原键判断会让「只调左眼」不写人脸锚点——预览有效，导出没效果。
  static String _mainKeyOf(String key) =>
      (key.endsWith('.L') || key.endsWith('.R'))
          ? key.substring(0, key.length - 2)
          : key;

  /// 单侧覆盖的槽位键。`side` 为 -1 / +1。
  static String _sideSlotOf(String key, int side) =>
      '$key.${side < 0 ? 'L' : 'R'}';

  /// 所有美颜参数（含「整片皮肤」那几项）。
  ///
  /// 从 schema 现算而不是手抄：以后再加一个美颜参数，这里自动跟上，
  /// 不会出现「新滑杆推了但掩码没落盘、批量导出少一档效果」。
  static final Set<String> _beautyKeys = {
    for (final p in AdjustSchema.params)
      if (p.group == AdjustGroup.beauty) p.key,
  };

  /// 需要身形锚点才能算的参数。
  ///
  /// 和 [_faceKeys] 同一个理由：推了这些滑杆就必须把锚点写进文档，否则
  /// 导出时着色器拿不到身形位置，出片没有身形效果（预览正常、成品原样）。
  /// 需要瑕疵图才能生效的三项。推它们时必须把检测结果写进文档，
  /// 否则相框页 / 批量导出 / 缩略图（走 EditRenderer）会拿不到斑点。
  static const Set<String> _blemishKeys = {
    'blemish',
    'blemishSpot',
    'blemishShine',
    // 线状的两项共用瑕疵图的 A 通道。它们也必须进这张表：写它们的时候
    // 同样要先有位置表，否则「只在 A 通道里有内容」的那部分导出就丢了。
    'blemishVein',
    'blemishTape',
  };

  /// 线状瑕疵里「偏红」与「偏亮」两类在 [BlemishSpot.channel] 上的取值。
  static const int _veinChannel = 3;
  static const int _tapeChannel = 4;

  static const Set<String> _bodyKeys = {
    'bodyAuto',
    'waistLength',
    'slimNeck',
    'neckLength',
    'swanNeck',
    'rightShoulder',
    'shoulderWidth',
    'smallHead',
    'slimWaist',
    'slimArm',
    'slimThigh',
    'slimShank',
    'lengthenLeg',
    'legThigh',
    'legShank',
    'heighten',
  };

  /// 手点定位的进度：0 = 没在进行，1 = 等点左眼，2 = 等点右眼。
  int _facePickStage = 0;

  /// 上一次「一键风格」**实际写入**的键。
  ///
  /// 切档时要把它减掉本档的键全部复位——否则「自然」里会留着「上镜」的
  /// 妆。只记实际写入的那些（[styleApplicableKeys] 过滤后的），不记
  /// `style.values.keys`：没地标那些键根本没写过，复位它们等于把用户
  /// 手动调过的值抹成 0。
  ///
  /// 只在内存里，不落盘。重启之后这份为空，切档退化成「只覆盖本档的键，
  /// 不清上一档」——用户看到的仍是自己上次的结果，不会凭空少东西。
  Set<String> _appliedStyleKeys = const {};

  /// 手点时记录下的第一只眼睛（画面归一化）。
  Offset? _facePickFirst;

  /// 笔刷工具设置：落笔时快照进这一笔，之后改只影响新笔触。
  double _brushRadius = 0.06;
  double _brushFlow = 0.8;
  double _brushHardness = 0.5;
  bool _brushErase = false;
  String _filterGroup = '全部';
  ImageStats _stats = ImageStats.empty;
  ExportOptions _exportOptions = ExportOptions.defaults;

  bool _loading = true;
  bool _exporting = false;
  String? _loadError;

  Timer? _feedbackTimer;
  Timer? _saveTimer;
  Timer? _statsTimer;
  Timer? _workTimer;
  int _lutToken = 0;

  // 3D LUT 绑定：主预览用 _cubeBinding，预设缩略图按 filterId 缓存
  CubeLutBinding? _cubeBinding;
  String? _cubeBindingKey;
  final Map<String, CubeLutBinding> _filterLuts = {};

  /// 预设自带色调曲线的查找表缓存：缩略图也得按预设自己的曲线渲染，
  /// 否则 KIRINOMA 这类「影调全靠曲线」的预设，缩略图会和实际效果差很远。
  final Map<String, ui.Image> _filterCurveLuts = {};

  EditDoc get _doc => _record.doc;

  /// build 时同步执行：编辑文档的 LUT 引用变了才异步加载纹理。
  void _syncCubeBinding() {
    final id = _doc.lutId;
    final key = id == null ? 'none' : '$id|${_doc.lutStrength}';
    if (key == _cubeBindingKey) return;
    _cubeBindingKey = key;
    _cubeBinding = null;
    if (id == null) return;
    () async {
      final binding = await EditRenderer.cubeBinding(_doc);
      if (!mounted || _cubeBindingKey != key) return;
      setState(() => _cubeBinding = binding);
    }();
  }

  /// 预加载自定义预设里引用的 3D LUT 与色调曲线，
  /// 让预设缩略图也能显示真实滤镜效果。
  Future<void> _loadFilterLuts([List<Filter>? source]) async {
    final list = source ?? _customFilters;
    for (final f in list) {
      if (f.lutId != null && !_filterLuts.containsKey(f.id)) {
        final binding = await EditRenderer.cubeBinding(
          EditDoc(lutId: f.lutId, lutStrength: 100),
        );
        if (binding != null) _filterLuts[f.id] = binding;
      }
      if (!f.curves.isDefault && !_filterCurveLuts.containsKey(f.id)) {
        final image = await f.curves.buildLut();
        if (!mounted) {
          image.dispose();
          return;
        }
        _filterCurveLuts[f.id] = image;
      }
    }
    if (mounted) setState(() {});
  }

  /// 打开「预设与 LUT」二级页面。
  ///
  /// 以前这里弹的是一个底部面板，导入完就关掉，看不到库里到底有什么。
  /// 现在管理归管理（我的 → 预设与 LUT），编辑页只负责「回到编辑」，
  /// 所以进来出去都要重新读一次预设列表，新导入的才能立刻出现在分组里。
  Future<void> _openPresetFiles() async {
    final importedAny = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const PresetLibraryPage()),
    );
    final list = await PresetStore.instance.load();
    if (!mounted) return;
    setState(() => _customFilters = list);
    await _loadFilterLuts(list);
    if (importedAny == true && mounted) {
      setState(() => _filterGroup = '导入');
      _toast('已导入新预设，可在「导入」分组套用');
    }
  }

  /// 最终生效的手动 + 预设调整；对比原图时归零，眼睛关掉的面板也抹平。
  /// 这里只喂预览（含直方图），导出走 [_effectiveIgnoringBeforeAfter]。
  Adjustments get _effective {
    if (_showOriginal) return Adjustments.zero;
    return previewAdjustments(_previewDoc, _customFilters);
  }

  /// 导出 / 统计用的真实调整量，**不受眼睛开关影响**。
  Adjustments get _effectiveIgnoringBeforeAfter =>
      previewAdjustments(_doc, _customFilters);

  /// 实际生效的人脸锚点。
  ///
  /// 文档里有的优先（用户手点、或推过五官参数后写进去的那份），否则用
  /// 打开照片时后台自动检测到的。着色器、浮层、导出读的都是这一个。
  FaceAnchor? get _effectiveFace => _doc.face ?? _autoFace;

  /// 身形锚点：优先用文档里那份（推过身形参数后写进去的），否则用内存里
  /// 这份自动检测的结果。
  BodyAnchor? get _effectiveBody => _doc.body ?? _autoBody;

  /// 面部整形用的地标：文档里那份优先（跟着照片走的），否则用内存里刚
  /// 检测到的。和 [_effectiveFace] 同一个优先级——两者必须一致，否则
  /// 「解析式降级」和「位移场」会锚在不同位置。
  FaceFeatures? get _effectiveFeatures =>
      _doc.faceFeatures ?? _autoFeatures;

  /// 送进着色器的文档：只在「文档里没人脸、但自动检测到了」时补一个锚点。
  ///
  /// 补出来的是一份副本，绝不写回 [_doc]——「这张照片有人脸」不是一次
  /// 编辑，写进去会让每张人像一打开就多一条历史，导出与 sidecar 也跟着变。
  EditDoc get _renderDoc =>
      withDetectedBody(withDetectedFace(_doc, _autoFace, _autoFeatures), _autoBody);

  /// 预览用文档：被眼睛关掉的模块在这里被抹平，真实 [_doc] 一字不改。
  EditDoc get _previewDoc =>
      previewDocWithout(_renderDoc, _eyeHiddenModules, _customFilters);

  /// 面板滑杆显示的值：手动 + 预设叠加后的**有效值**。
  /// 套用预设后全部面板的滑杆一起移动到预设值（Lightroom 行为）；
  /// 眼睛与对比原图只影响画面，不挪滑杆。
  Adjustments get _panelAdjustments =>
      panelAdjustments(_doc, _customFilters);

  /// 曲线查找表：关掉曲线面板时直接用线性表，不必真的重算一张 LUT。
  ui.Image get _previewCurveLut {
    final linear = _linearLut!;
    if (_showOriginal || _eyeHidden(EditModule.curve)) return linear;
    return _lutImage ?? linear;
  }

  /// 3D LUT 归「预设」面板管。
  CubeLutBinding? get _previewCube =>
      (_showOriginal || _eyeHidden(EditModule.presets))
          ? null
          : _cubeBinding;

  List<Mask> get _previewMasks =>
      (_showOriginal || _eyeHidden(EditModule.mask))
          ? const <Mask>[]
          : _doc.masks;

  ui.Image? get _previewBrush =>
      (_showOriginal || _eyeHidden(EditModule.mask)) ? null : _brushTexture;

  ui.Image? get _previewHeal =>
      (_showOriginal || _eyeHidden(EditModule.heal)) ? null : _healTexture;

  ui.Image? get _previewWarp =>
      (_showOriginal || _eyeHidden(EditModule.liquify)) ? null : _warpTexture;

  /// 叠加预览要染色的那个蒙版；不满足显示条件时一律 null。
  ///
  /// 面板收起、按住「看原图」、蒙版被眼睛关掉这几种情况下都必须关掉叠加，
  /// 否则用户会看到一层颜色却怎么调都没效果，误以为是 bug。
  Mask? get _peekMaskOrNull {
    final i = _maskPeek;
    if (i == null || i < 0 || i >= _doc.masks.length) return null;
    if (_module != _Module.mask || !_panelExpanded) return null;
    if (_showOriginal || _eyeHidden(EditModule.mask)) return null;
    final m = _doc.masks[i];
    if (!m.enabled) return null;
    return m;
  }

  /// 叠加染色的 24 位 RGB。着色器只取颜色，不透明度由着色器按权重给，
  /// 这样半透明效果跟蒙版本身的过渡（羽化 / 亮度区间）严格同步。
  int get _maskPeekRgb {
    final i = _maskPeek;
    if (i == null || i < 0 || i >= _doc.masks.length) return 0xFF5F6D;
    return _maskColorOf(i).toARGB32() & 0xFFFFFF;
  }

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    // 感知模型三个加起来常驻两三百 MB。不在这里放掉，连开几张照片就会被
    // 系统回收掉整个 Activity（表现是「翻两张图 App 就没了」）。
    // 下次进编辑页重新装载，约 200 ms，用户感知不到。
    MediaBridge.releasePerception();
    _flushSave();
    _feedbackTimer?.cancel();
    _saveTimer?.cancel();
    _statsTimer?.cancel();
    _workTimer?.cancel();
    _previewImage?.dispose();
    _thumbImage?.dispose();
    _lutImage?.dispose();
    _linearLut?.dispose();
    _brushTexture?.dispose();
    _healTexture?.dispose();
    _warpTexture?.dispose();
    _faceWarp.clear();
    _segImage?.dispose();
    _blemishImage?.dispose();
    _toothImage?.dispose();
    _makeupImage?.dispose();
    _wrinkleImage?.dispose();
    for (final img in _filterCurveLuts.values) {
      img.dispose();
    }
    _zoomCtl.dispose();
    final work = _workImage;
    if (work != null && work != _previewImage) work.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      _sourceBytes = await _loadBytes();
      _previewImage = await _decode(_sourceBytes!, maxDim: 1600);
      _thumbImage = await _decode(_sourceBytes!, maxDim: 200);
      _shader = await AdjustShader.load();
      _thumbShader = await AdjustShader.load();
      _exportShader = await AdjustShader.load();
      _statsShader = await AdjustShader.load();
      _linearLut = await CurveSet.linear.buildLut();
      _customFilters = await PresetStore.instance.load();
      _favorites = await PresetStore.instance.loadFavorites();
      await _loadFilterLuts(_customFilters);
      _exif = await ExifReader.read(widget.photo.path);

      var rec = await EditStore.instance.load(widget.photo.path);
      if (rec.history.isEmpty) {
        rec = rec.copyWith(
          history: [
            HistoryEntry(
              label: '导入照片',
              time: DateTime.now(),
              doc: rec.doc,
            ),
          ],
          historyIndex: 0,
        );
      }
      _record = rec;

      _lutImage = await _doc.curves.buildLut();
      _workImage = await _prepareWork();
      // 文档里带着掩码（上次编辑过美颜）就先建纹理：自动检测要几十到几百
      // 毫秒，这期间画面不该先按「没有掩码」的样子渲染一遍再跳回来。
      final storedSeg = _doc.segGrid;
      if (storedSeg != null) _segImage = await SegMask.toImage(storedSeg);
      // 瑕疵位置表同理，而且这里更要紧：自动检测可能因为工作图还没就绪
      // 而这一轮没跑出结果，那时三项祛瑕会直接置灰、提示「皮肤本来就干净」——
      // 用户上次明明修过，重开却说没瑕疵。先把存下来的位置表恢复出来。
      final storedSpots = BlemishField.decode(_doc.blemish);
      if (storedSpots.isNotEmpty) {
        _blemishSpots = storedSpots;
        _blemishImage = await BlemishField.textureOf(storedSpots);
      }
      if (mounted) setState(() => _loading = false);
      _scheduleStats();
      _scheduleBrush();
      _flushSave();
      // 打开照片就在后台检测一次人脸。用户不需要知道这回事，也不该为了
      // 用个瘦脸先去点一颗「识别」按钮——进人像时锚点已经在手上了。
      // 不 await：检测要几十到几百毫秒，不能挡住已有画面。
      _detectFace(silent: true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = '加载失败：$e';
        });
      }
    }
  }

  Future<Uint8List> _loadBytes() async {
    // 与照片库 / 大图预览共用 RAW 预览字节缓存，避免重复解析 IFD 和读 6MB 预览。
    return EditRenderer.sourceBytes(widget.photo, fullSize: true);
  }

  /// 等比缩放解码：只按最长边限制，绝不拉伸破坏宽高比。
  Future<ui.Image> _decode(Uint8List bytes, {int? maxDim}) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (int iw, int ih) {
        if (maxDim == null) return const ui.TargetImageSize();
        final longest = math.max(iw, ih);
        if (longest <= maxDim) return const ui.TargetImageSize();
        final scale = maxDim / longest;
        return ui.TargetImageSize(
          width: (iw * scale).round(),
          height: (ih * scale).round(),
        );
      },
    );
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  Future<ui.Image> _prepareWork() async {
    // 四点调整态要显示「未拉正、未裁切」的原画面，四角手柄才能和 corners
    // 的归一化坐标一一对应。否则用户是在已经变形/裁过的图上拖角，
    // 提交后内容会整体偏移。旋转、翻转、角度保留（视觉上仍与最终一致）。
    //
    // 裁剪模块同理：显示**未裁切**的整幅画面，取景框叠在上面。
    // 原来这里直接用 _doc.crop，预览就是「已经裁完的结果」，于是根本没有
    // 「把照片拖到取景框里」这件事可做——那正是用户报的第 7 条。
    final CropSpec spec;
    if (_eyeHidden(EditModule.crop) && !_quadAdjusting) {
      // 关掉「裁剪」面板的效果 = 看完全没动过几何的原始构图。
      // 四点调整态例外：拖角坐标依赖保留旋转的那张图，不能被换掉。
      spec = CropSpec.identity;
    } else if (_quadAdjusting) {
      spec = _doc.crop.copyWith(
        rect: const ui.Rect.fromLTWH(0, 0, 1, 1),
        perspectiveV: 0,
        perspectiveH: 0,
        clearCorners: true,
      );
    } else if (_module == _Module.crop && _panelExpanded) {
      // 保留旋转 / 翻转 / 角度 / 透视：取景框的归一化坐标就是按这个
      // 画面算的，少应用一项框就会和内容错位。
      // 只在面板展开时这么做——面板收起意味着「看结果」，该显示裁完的画面。
      spec = _doc.crop.copyWith(rect: const ui.Rect.fromLTWH(0, 0, 1, 1));
    } else {
      spec = _doc.crop;
    }
    if (spec.isIdentity) return _previewImage!;
    return CropRenderer.apply(_previewImage!, spec, maxDim: 1600);
  }

  // ————————————————————————— 状态更新 / 历史 / 持久化 —————————————————————————

  void _apply(
    EditDoc next, {
    String? historyLabel,
    bool rebuildLut = false,
    bool rebuildWork = false,
  }) {
    // 裁剪 / 旋转 / 透视一变，人脸锚点就整体偏了：它是相对**当前画面**
    // 的归一化坐标，不是相对原图。留着一个半错的位置，五官效果会跑到
    // 头发或背景上，而且看起来像是「效果有 bug」。清掉更诚实——
    // 重新定位只要点一次「自动」。
    if (next.crop != _doc.crop) {
      if (next.face != null) next = next.copyWith(clearFace: true);
      // 身形锚点是「第几行是腰」，裁剪后行号整体变了，留着比清掉更糟：
      // 收腰会收到胸上，而且看不出是坐标错了。
      if (next.body != null) next = next.copyWith(clearBody: true);
    }
    var rec = _record.copyWith(doc: next);
    if (historyLabel != null) {
      final base = rec.historyIndex >= 0 &&
              rec.historyIndex + 1 < rec.history.length
          ? rec.history.sublist(0, rec.historyIndex + 1)
          : List<HistoryEntry>.from(rec.history);
      base.add(HistoryEntry(
        label: historyLabel,
        time: DateTime.now(),
        doc: next,
      ));
      rec = rec.copyWith(history: base, historyIndex: base.length - 1);
    }
    if (!mounted) return;
    setState(() => _record = rec);
    if (rebuildLut) _rebuildLut();
    if (rebuildWork) _scheduleWork();
    _scheduleSave();
    _scheduleStats();
    _scheduleBrush();
  }

  void _commitHistory(String label) => _apply(_doc, historyLabel: label);

  void _jumpTo(int index) {
    if (index < 0 || index >= _record.history.length) return;
    final entry = _record.history[index];
    setState(() {
      // 历史里的某个状态可能没有四点，调整态不能跨历史存续，
      // 否则预览会一直停在「未拉正」的画面上。
      _quadAdjusting = false;
      _record = _record.copyWith(
        doc: entry.doc,
        historyIndex: index,
      );
    });
    _rebuildLut();
    _scheduleWork();
    _scheduleSave();
    _scheduleStats();
    _scheduleBrush();
    _onFeedback('已回到：${entry.label}');
  }

  bool get _canUndo => _record.historyIndex > 0;
  bool get _canRedo =>
      _record.historyIndex >= 0 &&
      _record.historyIndex < _record.history.length - 1;

  void _undo() => _canUndo ? _jumpTo(_record.historyIndex - 1) : null;
  void _redo() => _canRedo ? _jumpTo(_record.historyIndex + 1) : null;

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), () => _flushSave());
  }

  /// 立即落盘。返回前必须 await，否则大图页会读到旧 sidecar。
  Future<void> _flushSave() async {
    _saveTimer?.cancel();
    try {
      await EditStore.instance.save(widget.photo.path, _record);
    } catch (_) {}
  }

  void _rebuildLut() {
    final token = ++_lutToken;
    final curves = _doc.curves;
    curves.buildLut().then((lut) {
      if (!mounted || token != _lutToken) {
        lut.dispose();
        return;
      }
      final old = _lutImage;
      setState(() => _lutImage = lut);
      if (old != null && old != _linearLut) old.dispose();
      _scheduleStats();
    });
  }

  void _scheduleWork() {
    _workTimer?.cancel();
    _workTimer = Timer(const Duration(milliseconds: 140), () async {
      final image = await _prepareWork();
      if (!mounted) return;
      final old = _workImage;
      setState(() => _workImage = image);
      if (old != null && old != _previewImage) old.dispose();
      // 裁剪 / 旋转会改变画面比例，画笔权重纹理得按新比例重画。
      _scheduleBrush();
    });
  }

  void _scheduleStats() {
    if (!_showHistogram || _thumbImage == null || _linearLut == null) return;
    _statsTimer?.cancel();
    _statsTimer = Timer(const Duration(milliseconds: 260), () async {
      final thumb = _thumbImage;
      final shader = _statsShader;
      if (thumb == null || shader == null || !mounted) return;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final s = shader.configure(
        thumb,
        _previewCurveLut,
        _effective,
        cube: _previewCube,
        // 直方图要反映最终画面，蒙版也参与其中；眼睛关掉时一起消失。
        masks: _previewMasks,
        brush: _previewBrush,
        heal: _previewHeal,
        warp: _previewWarp,
        // 直方图用**已缓存的那一份**，不按缩略图尺寸重烘：位移场是 uv 空间
        // 的低频场，跟分辨率无关，重烘一次只是为了把 aspect 从 1.3333
        // 改成 1.3332，白烧十几毫秒。
        faceWarp: _faceWarp.image,
        faceWarpRect: _faceWarp.rect,
        segMask: _segImage,
        blemish: _blemishImage,
        tooth: _toothImage,
        makeup: _makeupImage,
        wrinkle: _wrinkleImage,
        face: _effectiveFace,
        body: _effectiveBody,
        features: _effectiveFeatures,
      );
      canvas.drawRect(
        Rect.fromLTWH(0, 0, thumb.width.toDouble(), thumb.height.toDouble()),
        Paint()..shader = s,
      );
      final picture = recorder.endRecording();
      final rendered = await picture.toImage(thumb.width, thumb.height);
      final stats = await ImageStats.compute(rendered, step: 1);
      rendered.dispose();
      if (mounted) setState(() => _stats = stats);
    });
  }

  void _onFeedback(String? text) {
    _feedbackTimer?.cancel();
    if (!mounted) return;
    setState(() => _feedback = text);
    if (text != null) {
      _feedbackTimer = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _feedback = null);
      });
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 1)),
    );
  }

  // ————————————————————————— 功能动作 —————————————————————————

  Future<void> _autoAdjust() async {
    final thumb = _thumbImage;
    if (thumb == null) return;
    final stats = await ImageStats.compute(thumb, step: 1);
    final result = autoAdjustments(stats);
    _apply(_doc.copyWith(adjustments: result), historyLabel: '自动调整');
    _onFeedback('已应用自动调整');
  }

  /// 一键摆平：找出画面里最明显的那条线（水平或竖直），把它拉正。
  ///
  /// 检测跑在**当前工作图**上，所以用户已经裁过、旋过也没关系——算出来的
  /// 是相对当前画面的残余倾斜，角度直接叠加到现有的 [CropSpec.angle] 上。
  Future<void> _autoStraighten({required bool vertical}) async {
    final image = _workImage ?? _previewImage;
    if (image == null) return;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      _toast('读取画面失败');
      return;
    }
    final rgba =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);

    if (vertical) {
      final lines = LineDetector.detectVerticals(
        rgba: rgba,
        width: image.width,
        height: image.height,
      );
      if (lines.isEmpty ||
          lines.first.strength < StraightenResult.kMinVerticalConfidence) {
        _onFeedback('没找到明显的竖直线');
        return;
      }
      // 竖直线「底部往右偏 +几度」就要顺时针转几度，与水平线符号相反。
      _applyStraighten(lines.first.angle, '自动竖直');
    } else {
      final result = LineDetector.detectLevel(
        rgba: rgba,
        width: image.width,
        height: image.height,
      );
      if (!result.isReliable) {
        _onFeedback('没找到明显的水平线');
        return;
      }
      _applyStraighten(result.correction, '自动水平');
    }
  }

  /// 把摆平角度叠加到当前角度上（限幅 ±45°，与滑块一致）。
  void _applyStraighten(double delta, String label) {
    final next = (_doc.crop.angle + delta).clamp(-45.0, 45.0);
    if ((next - _doc.crop.angle).abs() < 0.05) {
      _onFeedback('画面已经是正的');
      return;
    }
    _apply(
      _doc.copyWith(crop: _doc.crop.copyWith(angle: next)),
      historyLabel: label,
    );
    _scheduleWork();
    final sign = delta >= 0 ? '+' : '';
    _onFeedback('$label ${sign}${delta.toStringAsFixed(1)}°');
  }

  void _copySettings() {
    EditClipboard.instance.copy(_doc, widget.photo.fileName);
    _toast('已复制编辑设置');
  }

  void _pasteSettings() {
    final copied = EditClipboard.instance.doc;
    if (copied == null) {
      _toast('剪贴板里还没有设置');
      return;
    }
    _apply(copied,
        historyLabel: '粘贴设置', rebuildLut: true, rebuildWork: true);
    _toast('已粘贴来自 ${EditClipboard.instance.source} 的设置');
  }

  void _restoreOriginal() {
    setState(() => _quadAdjusting = false);
    _apply(EditDoc.zero,
        historyLabel: '还原为原图', rebuildLut: true, rebuildWork: true);
    _toast('已还原为原图（可在历史里找回）');
  }

  void _createVersion() {
    final versions = List<VersionEntry>.from(_record.versions)
      ..add(VersionEntry(
        name: '版本 ${_record.versions.length + 1}',
        time: DateTime.now(),
        doc: _doc,
      ));
    setState(() => _record = _record.copyWith(versions: versions));
    _scheduleSave();
    _toast('已创建版本快照');
  }

  void _applyVersion(VersionEntry v) {
    _apply(v.doc,
        historyLabel: '切换到 ${v.name}',
        rebuildLut: true,
        rebuildWork: true);
  }

  Future<void> _savePresetDialog() async {
    final controller = TextEditingController(
        text: '我的预设 ${_customFilters.length + 1}');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kPanel,
        title: Text('保存为预设',
            style: TextStyle(color: _kText, fontSize: 16)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: _kText, fontSize: 14),
          decoration: InputDecoration(
            hintText: '预设名称',
            hintStyle: TextStyle(color: _kSub),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final created = await PresetStore.instance.create(name, _doc);
    final list = await PresetStore.instance.load();
    setState(() {
      _customFilters = list;
      _filterGroup = '我的';
    });
    _apply(_doc.copyWith(filterId: created.id, strength: 100),
        historyLabel: '保存预设：$name');
    _toast('已保存预设「$name」');
  }

  Future<void> _deletePreset(Filter f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kPanel,
        title: Text('删除预设',
            style: TextStyle(color: _kText, fontSize: 16)),
        content: Text('确定删除「${f.name}」？',
            style: TextStyle(color: _kSub, fontSize: 13)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await PresetStore.instance.remove(f.id);
    final list = await PresetStore.instance.load();
    final favorites = await PresetStore.instance.loadFavorites();
    if (!mounted) return;
    setState(() {
      _customFilters = list;
      _favorites = favorites;
      if (_doc.filterId == f.id) {
        _record = _record.copyWith(doc: _doc.copyWith(filterId: 'none'));
      }
    });
    _scheduleSave();
  }

  // ————————————————————————— 收藏 / 预设菜单 —————————————————————————

  Future<void> _toggleFavorite(Filter f) async {
    final added = await PresetStore.instance.toggleFavorite(f.id);
    final ids = await PresetStore.instance.loadFavorites();
    if (!mounted) return;
    setState(() => _favorites = ids);
    _toast(added ? '已收藏「${f.name}」' : '已取消收藏「${f.name}」');
  }

  Future<void> _showPresetMenu(Filter f) async {
    final fav = _favorites.contains(f.id);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _kPanel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: _kText,
                          fontSize: 14,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    f.builtin ? '内置预设' : (f.group == '导入' ? '导入预设' : '我的预设'),
                    style: TextStyle(color: _kSub, fontSize: 10.5),
                  ),
                ],
              ),
            ),
            _menuTile(
              icon: fav ? Icons.star : Icons.star_border,
              color: fav ? Color(0xFFFFC53D) : null,
              label: fav ? '取消收藏' : '加入收藏',
              onTap: () => Navigator.pop(ctx, 'fav'),
            ),
            if (!f.builtin)
              _menuTile(
                icon: Icons.drive_file_rename_outline,
                label: '重命名',
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
            if (!f.builtin)
              _menuTile(
                icon: Icons.delete_outline,
                color: const Color(0xFFFF6B6B),
                label: '删除预设',
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'fav':
        await _toggleFavorite(f);
      case 'rename':
        await _renamePreset(f);
      case 'delete':
        await _deletePreset(f);
    }
  }

  Widget _menuTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    final c = color ?? _kSub;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 18, color: c),
            SizedBox(width: 12),
            Text(label, style: TextStyle(color: color == null ? _kText : c, fontSize: 13.5)),
          ],
        ),
      ),
    );
  }

  Future<void> _renamePreset(Filter f) async {
    final controller = TextEditingController(text: f.name);
    controller.selection =
        TextSelection(baseOffset: 0, extentOffset: f.name.length);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kPanel,
        title: Text('重命名预设',
            style: TextStyle(color: _kText, fontSize: 16)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: _kText, fontSize: 14),
          decoration: InputDecoration(
            hintText: '预设名称',
            hintStyle: TextStyle(color: _kSub),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await PresetStore.instance.rename(f.id, name);
    final list = await PresetStore.instance.load();
    if (!mounted) return;
    setState(() => _customFilters = list);
    _toast('已重命名为「$name」');
  }

  Future<void> _showInfo() async {
    await showInfoSheet(
      context,
      photo: widget.photo,
      record: _record,
      exif: _exif,
      pixelWidth: _previewImage?.width ?? 0,
      pixelHeight: _previewImage?.height ?? 0,
    );
  }

  Future<void> _export() async {
    // 还在四角调整态就先收尾：否则预览停在未变形画面，而导出用的是
    // 已经带 corners 的文档，用户会以为「看到的」和「出片的」不一致。
    _finishQuadEditing();
    final options = await showExportSheet(
      context,
      initial: _exportOptions,
      fileName: widget.photo.fileName,
      photo: widget.photo,
    );
    if (options == null) return;
    setState(() {
      _exportOptions = options;
      _exporting = true;
    });
    try {
      final targetDim = options.maxDim > 0 ? options.maxDim : null;
      final full = await _decode(_sourceBytes!, maxDim: targetDim);
      final work = _doc.crop.isIdentity
          ? full
          // 裁切后的成品长边上限。原来是 4096：一张 6000×4000 裁掉一半还有
          // 3000，看着够；但 33MP 的原图裁一半仍是 4100+，会被硬压回 4096，
          // 出片比「不裁」还软。跟批量导出对齐到同一个上限。
          : await CropRenderer.apply(full, _doc.crop,
              maxDim: (targetDim ?? FrameExport.exportSourceMaxDim).toDouble());
      if (!identical(full, work)) full.dispose();
      try {
        final flipY = !identical(work, full);
        // 只渲染一次，TIFF 与 JPEG/PNG 共用同一张成品：
        // 以前两条分支各渲染一遍，色域转换也要跟着做两遍。
        var rendered = await _renderToImage(
          work,
          _effectiveIgnoringBeforeAfter,
          flipImageY: flipY,
        );
        try {
          // 相框在色域转换之前合成；加完留白成品尺寸会变大，EXIF 里的
          // PixelX/YDimension 必须用合成后的尺寸。
          final framed = await FrameExport.composeFor(
            rendered,
            options,
            exif: _exif,
            fileName: widget.photo.fileName,
            photoPath: widget.photo.path,
          );
          if (framed != null) {
            rendered.dispose();
            rendered = framed.image;
          }
          final outWidth = rendered.width;
          final outHeight = rendered.height;
          ExifMeta? meta;
          if (options.writesExif) {
            meta = ExifMeta.fromExif(_exif,
                width: outWidth,
                height: outHeight,
                artist: options.authorOrNull,
                copyright: options.copyrightOrNull);
          }
          final encoded =
              await ExportEncoder.encode(rendered, options, meta: meta);
          // 只有 JPEG 需要单独传 APP1：PNG 不带 EXIF，TIFF 由写入器自己装。
          Uint8List? app1;
          if (options.format == 'jpeg' && meta != null) {
            app1 = ExifWriter.buildApp1(meta);
          }
          await _gallery.saveToGallery(
            encoded.bytes,
            _outputFileName(options),
            format: options.format,
            quality: options.quality,
            exif: app1,
            icc: encoded.icc,
          );
        } finally {
          rendered.dispose();
        }
      } finally {
        work.dispose();
      }
      _toast('已导出到相册（Pictures/CamImg）');
    } catch (e) {
      _toast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// 把调整参数渲染到一张新图上（不编码）。
  Future<ui.Image> _renderToImage(
    ui.Image image,
    Adjustments adj, {
    bool flipImageY = false,
  }) async {
    // 导出用的画笔权重按成品尺寸重新栅格化（预览那张只有 1024，
    // 直接放大到 2048 出片，笔触边缘会发糊）。
    final brush = await EditRenderer.brushTextureFor(
      _doc.masks,
      aspect: image.width / image.height,
      maxDim: 2048,
    );
    // 导出时按成品尺寸重烘偏移场：预览那张按 512/256 烘，放大到 33MP
    // 会因为双线性插值把修复的边缘拉出一圈糊边。这两个纹理的尺寸是
    // **固定的**（不随 maxDim 变），因为它们是「低频场」，不是细节。
    final heal =
        await EditRenderer.healTextureFor(_doc.dabs, aspect: image.width / image.height);
    final warp =
        await EditRenderer.warpTextureFor(_doc.warps, aspect: image.width / image.height);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final s = _exportShader!.configure(
      image,
      _lutImage ?? _linearLut!,
      adj,
      cube: _cubeBinding,
      // 导出必须带上全部蒙版，否则「预览看到的」和「出片的」不一致。
      masks: _doc.masks,
      flipImageY: flipImageY,
      brush: brush,
      heal: heal,
      warp: warp,
      // 位移场是 uv 空间的，与成品分辨率无关，直接复用预览那份。
      faceWarp: _faceWarp.image,
      faceWarpRect: _faceWarp.rect,
      segMask: _segImage,
      blemish: _blemishImage,
      tooth: _toothImage,
      makeup: _makeupImage,
      wrinkle: _wrinkleImage,
      face: _effectiveFace,
      body: _effectiveBody,
      features: _effectiveFeatures,
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Paint()..shader = s,
    );
    final picture = recorder.endRecording();
    final rendered = await picture.toImage(image.width, image.height);
    // 笔刷纹理在 picture 光栅化前不能释放，否则会画成空白。
    brush?.dispose();
    heal?.dispose();
    warp?.dispose();
    return rendered;
  }

  String _outputFileName(ExportOptions o) {
    final base = widget.photo.fileName;
    final dot = base.lastIndexOf('.');
    final stem = dot > 0 ? base.substring(0, dot) : base;
    return '$stem${o.suffix}.${o.extension}';
  }

  // ————————————————————————— 模块 / 重置 —————————————————————————

  /// 身形定位。用户点「重新识别」，或首次进入身形面板时跑。
  ///
  /// 以前这里走的是「背景泛洪 + 逐行宽度剖面」，要猜头顶、猜腰、猜裆，
  /// 换一张照片就得重调；现在直接用 33 个骨骼点：肩 11/12、髋 23/24、
  /// 膝 25/26、踝 27/28，真实关节位置，不猜。
  ///
  /// [silent] = 后台自动跑：不弹提示、不写历史、不覆盖文档里已有的锚点。
  Future<void> _detectBody({bool silent = false, bool force = false}) async {
    if (_bodyBusy) return;
    setState(() => _bodyBusy = true);
    try {
      final p = await _cachedOrRunPerception(force: force);
      if (!mounted) return;
      final anchor = p?.asBody();
      setState(() {
        _bodyTried = true;
        _autoBody = anchor;
      });
      if (!silent) {
        if (anchor == null) {
          _onFeedback('没识别到人体 · 需要站姿或坐姿的全身 / 半身照');
        } else {
          _onFeedback('已定位身形（${anchor.coverage == 'full' ? '全身' : '半身'}）');
        }
      }
      if (anchor == null) return;
      // 文档里的锚点永远跟着**最新一次识别**走。它是派生数据（哪一行是腰、
      // 第几行是裆），不是用户调的参数，但渲染和「滑杆灰不灰」看的都是
      // 文档里那一份。
      if (_doc.body != anchor) {
        if (silent) {
          _apply(_doc.copyWith(body: anchor));
        } else {
          _apply(_doc.copyWith(body: anchor), historyLabel: '识别身形');
        }
      }
    } catch (e) {
      if (mounted && !silent) _onFeedback('身形识别失败：$e');
    } finally {
      if (mounted) setState(() => _bodyBusy = false);
    }
  }


  /// 进入人像工作区。
  ///
  /// 换的是**整条底部栏**（模块栏 → 皮肤/五官/妆容）和面板内容，不是
  /// 在模块栏里多点一个高亮项。这是「人像单独拿出来」在交互上的落点：
  /// 用户不会再把美颜当成调色滑杆组的一部分。
  void _enterPortrait() {
    if (_portraitMode) return;
    final prev = _module;
    final wasQuad = _quadAdjusting;
    final wasCropView = prev == _Module.crop && _panelExpanded;
    setState(() {
      _portraitReturn = prev == _Module.beauty ? _Module.presets : prev;
      _portraitMode = true;
      _module = _Module.beauty;
      _panelExpanded = true;
      // 四点调整态不能跨模块存续：拖角的坐标依赖那张没变形的画面。
      _quadAdjusting = false;
      _eyePeek = null;
      _feedback = null;
    });
    if (wasQuad) {
      _scheduleWork();
      _commitHistory('四点透视校正');
    } else if (wasCropView) {
      _scheduleWork();
    }
    // 打开照片时已经自动检测过；这里只兜「上次没跑成」的情况。
    if (!_faceTried) _detectFace();
  }

  /// 退出人像，回到进人像之前那个模块。
  void _exitPortrait() {
    if (!_portraitMode) return;
    final back = _portraitReturn;
    setState(() {
      _portraitMode = false;
      _module = back;
      _facePickStage = 0;
      _facePickFirst = null;
      _feedback = null;
    });
    // 回到裁剪要显示「整幅画面 + 取景框」，得重算工作图。
    if (back == _Module.crop) _scheduleWork();
  }

  void _selectModule(_Module m) {
    final wasQuad = _quadAdjusting;
    final wasCropView = _module == _Module.crop && _panelExpanded;
    final expanded = _module == m ? !_panelExpanded : true;
    // 调整态只在「裁剪模块 + 面板展开」时有意义；离开等价于自动完成。
    final keepQuad = wasQuad && m == _Module.crop && expanded;
    setState(() {
      _module = m;
      _panelExpanded = expanded;
      _quadAdjusting = keepQuad;
      // 长按对比还没松手就切了模块，别让临时反转漏到新面板上。
      _eyePeek = null;
      _feedback = null;
    });
    final nowCropView = m == _Module.crop && expanded;
    if (wasQuad && !keepQuad) {
      _scheduleWork();
      _commitHistory('四点透视校正');
    } else if (wasCropView != nowCropView) {
      // 进出「裁剪取景态」要换预览内容：取景态显示整幅画面 + 取景框，
      // 其他时候显示裁完的结果。不重算的话画面会停在上一态。
      _scheduleWork();
    }
  }

  /// 这一组里有没有改动。
  ///
  /// 用 [_portraitTouched] 而不是直接比基础值：`bigEyes.R = 100` 时按基础值
  /// 判是「没动过」，「重置」按钮就是灰的、点下去没反应——而画面明明是歪的。
  bool _groupChanged(AdjustGroup g) =>
      AdjustSchema.of(g).any(_portraitTouched);

  bool _hasEdits(_Module m) {
    switch (m) {
      case _Module.presets:
        return _doc.filterId != 'none' || _doc.lutId != null;
      case _Module.light:
        return _groupChanged(AdjustGroup.light);
      case _Module.color:
        return _groupChanged(AdjustGroup.color) ||
            _groupChanged(AdjustGroup.mix);
      case _Module.effects:
        return _groupChanged(AdjustGroup.effects);
      case _Module.detail:
        return _groupChanged(AdjustGroup.detail);
      case _Module.optics:
        return _groupChanged(AdjustGroup.optics);
      case _Module.calibration:
        return _groupChanged(AdjustGroup.calibration);
      case _Module.beauty:
        // 按「当前可见项」判，跟重置的范围严格一致：在「鼻唇」（全 0）
        // 时按钮该是灰的，而不是因为别的二级分类调过就亮着、点了却没反应。
        // 单侧覆盖也算改动（见 [_groupChanged]）。
        return portraitParams(_portraitTab, sub: _portraitSub)
            .any(_portraitTouched);
      case _Module.heal:
        return _doc.dabs.isNotEmpty;
      case _Module.liquify:
        return _doc.warps.isNotEmpty;
      case _Module.curve:
        return !_doc.curves.isDefault;
      case _Module.crop:
        return !_doc.crop.isIdentity;
      case _Module.mask:
        return _doc.hasMask;
      case _Module.history:
        return false;
    }
  }

  void _resetModule(_Module m) {
    switch (m) {
      case _Module.presets:
        // 预设除了 filterId，还会在套用时把曲线、蒙版写进文档。
        // 只清 filterId 会出现「重置了预设，曲线和蒙版还留着」——
        // 用户看到的就是「重置按钮没反应」。
        final residue = presetResidue(_doc, _customFilters);
        _apply(presetResetDoc(_doc, _customFilters),
            historyLabel: residue.any ? '重置预设（含曲线与蒙版）' : '重置预设',
            rebuildLut: residue.curves);
      case _Module.light:
        _resetGroups(const {AdjustGroup.light}, '重置光线');
      case _Module.color:
        _resetGroups(const {AdjustGroup.color, AdjustGroup.mix}, '重置颜色');
      case _Module.effects:
        _resetGroups(const {AdjustGroup.effects}, '重置效果');
      case _Module.detail:
        _resetGroups(const {AdjustGroup.detail}, '重置细节');
      case _Module.optics:
        _resetGroups(const {AdjustGroup.optics}, '重置光学');
      case _Module.calibration:
        _resetGroups(const {AdjustGroup.calibration}, '重置校准');
      case _Module.beauty:
        // 面板标题实时写着「面部 · 眼睛 · 4 项」，重置就只清这 4 项。
        //
        // 这里以前用 `isNested` 判「是不是身形」，面部拆出二级分类之后
        // 也跟着进了「重置身形」分支，去清 AdjustGroup.body——面部的 11 项
        // 全在 beauty 组里，于是点重置什么都不变（实测大眼停在 100）。
        final group = portraitGroups[_portraitTab];
        final nested = group.isNested;
        final sub = nested ? _portraitSub.clamp(0, group.subTabs.length - 1) : 0;
        final keys = portraitParams(_portraitTab, sub: sub)
            .map((p) => p.key)
            .toList(growable: false);
        final preset =
            BuiltinFilters.resolve(_doc.filterId, _customFilters).adjustments;
        final scope = nested
            ? '${group.title} · ${group.subTabs[sub].title}'
            : group.title;
        _applyEffective(
          _panelAdjustments.flattenKeys(preset, _doc.strength / 100, keys),
          historyLabel: '重置$scope',
        );
      case _Module.heal:
        _apply(_doc.copyWith(dabs: const []), historyLabel: '清除修复点');
      case _Module.liquify:
        _apply(_doc.copyWith(warps: const []), historyLabel: '清除液化');
      case _Module.curve:
        _apply(_doc.copyWith(curves: CurveSet.linear),
            historyLabel: '重置曲线', rebuildLut: true);
      case _Module.crop:
        _apply(_doc.copyWith(crop: CropSpec.identity),
            historyLabel: '重置裁剪', rebuildWork: true);
      case _Module.mask:
        _apply(_doc.copyWith(clearMask: true), historyLabel: '移除蒙版');
      case _Module.history:
        break;
    }
  }

  /// 把若干分组的**有效值**抹回默认（重置本模块）。
  /// 套着预按时不能只清手动值——预设对这些参数的贡献要用
  /// [Adjustments.flattenGroup] 一起减掉，重置后才真的回到默认。
  void _resetGroups(Set<AdjustGroup> groups, String label) {
    final preset =
        BuiltinFilters.resolve(_doc.filterId, _customFilters).adjustments;
    final s = _doc.strength / 100;
    var a = _doc.adjustments;
    for (final g in groups) {
      a = a.flattenGroup(preset, s, g);
    }
    _apply(_doc.copyWith(adjustments: a), historyLabel: label);
  }

  /// 面板上的滑杆 / 色轮都工作在「有效值」空间：用户拖到的位置就是
  /// 眼睛看到的位置。这里换算回手动值写进文档——手动值 = 有效值 -
  /// 预设增量 × 强度，叠加后精确落在拖到的位置上。
  void _applyEffective(Adjustments effective, {String? historyLabel}) {
    _apply(
        _doc.copyWith(
            adjustments: panelManual(_doc, _customFilters, effective)),
        historyLabel: historyLabel);
  }

  /// 单个参数拖到某个有效值。
  ///
  /// [clearSides] 用于「在双侧模式里拖一个已经被单侧覆盖过的参数」：两侧
  /// 都有覆盖值时基础值根本不起作用，不清掉就是「滑杆在动、画面不动」。
  /// 用户拖双侧本来表达的就是「我要两边一起变」。
  static bool _isWrinkleKey(String key) =>
      key == 'crowFeet' || key.endsWith('Line');

  /// 修饰项 → 该顺带抬起来的主项（键 + 默认值）。
  ///
  /// 名单里的人都是**修饰**：它们只改主项的形态或色相，主项为 0 时读到
  /// 的是一片空白。真机实测过一遍——「眼影色 / 瞳色 / 色号 / 眉峰 /
  /// 眉粗细 / 眉色 / 保留阴影 / 边缘收边 / 虚化焦点」这 9 根拖到 93，
  /// 照片区**零像素变化**，滑杆数字照动。用户点「色号」本来就是想看
  /// 颜色，不该要求他先把「口红」也推上去——那是把实现细节出给用户。
  ///
  /// 只在主项还停在默认位时才带出来：主项已经有值就说明用户自己调过，
  /// 这时候改他的值属于「滑杆自己动了」。
  static const Map<String, ({String key, double value})> _modifierMaster = {
    'eyeShadowHue': (key: 'eyeShadow', value: 55),
    'contactHue': (key: 'contactLens', value: 55),
    'lipHue': (key: 'lipTint', value: 55),
    'browArch': (key: 'browTint', value: 55),
    'browWeight': (key: 'browTint', value: 55),
    'browTone': (key: 'browTint', value: 55),
    'bgFocus': (key: 'bgBlur', value: 45),
    'bgShadow': (key: 'bgSwap', value: 55),
    'bgEdge': (key: 'bgSwap', value: 55),
    // v1.3.54：上面九项只覆盖了「妆容 / 背景」。真机上一路拖下来，颗粒大小、
    // 锐化半径、质感、长腿比例、颜色分级色相、晕影羽化……全都「数字在动、
    // 画面不动」——它们除号左边那个量本来就是 0，乘出来还是 0。
    // 逐项用离屏矩阵量过（test/param_matrix_test.dart），这里一次性补齐。
    'skinDetail': (key: 'skinSmooth', value: 50),
    'grainSize': (key: 'grain', value: 45),
    'grainFrequency': (key: 'grain', value: 45),
    'sharpenRadius': (key: 'sharpen', value: 45),
    'sharpenDetail': (key: 'sharpen', value: 45),
    'sharpenMasking': (key: 'sharpen', value: 45),
    'colorNoiseDetail': (key: 'colorNoise', value: 50),
    'colorNoiseSmooth': (key: 'colorNoise', value: 50),
    'legThigh': (key: 'lengthenLeg', value: 50),
    'legShank': (key: 'lengthenLeg', value: 50),
    'catchAngle': (key: 'catchLight', value: 55),
    'gradeHueH': (key: 'gradeSatH', value: 40),
    'gradeHueS': (key: 'gradeSatS', value: 40),
    'gradeHueM': (key: 'gradeSatM', value: 40),
    'gradeBalance': (key: 'gradeSatH', value: 40),
    'vignetteFeather': (key: 'vignette', value: 45),
    'skyTone': (key: 'skyAmt', value: 60),
    'skyDepth': (key: 'skyAmt', value: 60),
  };

  /// 按需生成纹路图（只在第一次需要时跑一次 DoG）。
  Future<void> _ensureWrinkle() async {
    if (_wrinkleBusy || _wrinkleImage != null) return;
    final work = _workImage;
    final feats = _effectiveFeatures;
    if (work == null || feats == null || !feats.isValid) return;
    _wrinkleBusy = true;
    try {
      final field = await WrinkleField.detect(image: work, face: feats);
      if (!mounted) return;
      final old = _wrinkleImage;
      setState(() => _wrinkleImage = field?.texture);
      if (old != null && old != _wrinkleImage) {
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
      debugPrint('[face] wrinkle(on-demand) coverage=${field?.coverage}');
    } finally {
      _wrinkleBusy = false;
    }
  }

  void _setParam(String key, double value, {bool clearSides = false}) {
    // 祛纹九项要一张纹路图，而它在识别时**不一定**已经生成：识别那一刻
    // 九根滑杆都还是 0，`wantWrinkle` 为假，DoG 没跑。所以这里补一次
    // 按需生成——否则「第一次拖抬头纹什么都不发生，再拖才动」，
    // 用户会以为功能坏了（这种「第二次才生效」的 bug 最难自证）。
    if (_isWrinkleKey(key) && value.abs() > 0.5) _ensureWrinkle();
    var eff = _panelAdjustments.withValue(key, value);
    // 修饰项自动带出主项，否则「拖了没反应」（见 [_modifierMaster]）。
    if (value.abs() > 0.5) {
      final master = _modifierMaster[key];
      if (master != null && eff.get(master.key).abs() <= 0.5) {
        eff = eff.withValue(master.key, master.value);
      }
    }
    if (clearSides) {
      eff = eff.withValue('$key.L', 0).withValue('$key.R', 0);
    }
    // 五官参数一离开默认值，就得把锚点写进文档：自动检测到的那份只活在
    // 内存里，不落盘的话导出时着色器拿不到人脸位置，出片会没有五官效果。
    // 磨皮 / 美白这类整片皮肤的项不需要锚点，不因为一次磨皮就多存一个人脸。
    final auto = _autoFace;
    final autoBody = _autoBody;
    final autoFeat = _autoFeatures;
    final autoSeg = _autoSegGrid;
    // 单侧键按主键判断：`bigEyes.L` 也要落人脸锚点。
    final mainKey = _mainKeyOf(key);
    final writesFace = _faceKeys.contains(mainKey) && _doc.face == null && auto != null;
    final writesBody =
        _bodyKeys.contains(mainKey) && _doc.body == null && autoBody != null;
    // 派生数据也要落盘，而且是**分头判**：
    // - features 决定位移场能不能烘，不存就只有椭圆瘦脸；
    // - segGrid 决定磨皮"只磨脸"还是"连背景一起磨"，不存就在相框页/批量
    //   导出里退回颜色判据。
    // 两者都只在自己缺的时候补一次，不会每次推滑杆都重写。
    final writesFeat =
        _faceKeys.contains(mainKey) && _doc.faceFeatures == null && autoFeat != null;
    final writesSeg =
        _beautyKeys.contains(mainKey) && _doc.segGrid == null && autoSeg != null;
    // 瑕疵位置表：检测结果只在内存里，不写文档的话相框页与批量导出会
    // 「痘还在」。同样只在自己缺的时候补一次。
    final writesBlemish = _blemishKeys.contains(mainKey) &&
        (_doc.blemish == null || _doc.blemish!.isEmpty) &&
        _blemishSpots.isNotEmpty;
    if (writesFace || writesBody || writesFeat || writesSeg || writesBlemish) {
      _apply(_doc.copyWith(
        face: writesFace ? auto : null,
        body: writesBody ? autoBody : null,
        faceFeatures: writesFeat ? autoFeat : null,
        segGrid: writesSeg ? autoSeg : null,
        blemish:
            writesBlemish ? BlemishField.encode(_blemishSpots) : null,
        adjustments: panelManual(_doc, _customFilters, eff),
      ));
      return;
    }
    _applyEffective(eff);
  }

  /// 纯皮肤那几项：不需要任何锚点，没检测到人脸也照常生效。
  ///
  /// 一键风格要靠它区分「这一档还能用」和「这一档得先有人脸」——没有
  /// 人脸时仍然该把皮肤修干净，只是五官与光影那部分跳过。
  static const Set<String> _skinOnlyKeys = {
    'beautyAuto',
    'skinSmooth',
    'skinEven',
    'skinWhiten',
    'skinWarm',
  };

  /// 一键风格里当前**无效**的键。
  ///
  /// 与 [_portraitDisabledKeys] 同一套判据，但覆盖全部分类——一键档会
  /// 同时动皮肤、五官、气色与妆，只看当前那一层会漏。
  ///
  /// 没检测到人脸时禁掉「除纯皮肤之外的全部美颜项」而不是只禁几何项：
  /// 丰盈六项、红润、口红在着色器里同样按 `uFaceOn` 门控，写进它们只会
  /// 让面板显示「有值但画面不动」——用户只会得出「这个 App 坏了」。
  Set<String> _styleDisabledKeys() {
    final hasFace = _effectiveFace?.isValid ?? false;
    if (!hasFace) {
      return {
        for (final k in _beautyKeys)
          if (!_skinOnlyKeys.contains(k)) k,
      };
    }
    final ff = _effectiveFeatures;
    // 祛瑕三项在一键档里也有值，但没有瑕疵图时它们什么都不做——写进去
    // 只会让「点完一键、痘还在」变成一个哑谜。所以也进禁用集合。
    final noSpots = _blemishSpots.isEmpty ? _blemishKeys : const <String>{};
    final needGeo = (ff != null && ff.isValid)
        ? const <String>{}
        // 眉妆和位移场那十一个一样吃地标：没有三点就画不出色带。
        : <String>{...portraitFieldOnlyKeys, ...browShapeKeys};
    return {...needGeo, ...noSpots};
  }

  /// 套用一档「一键风格」。
  ///
  /// 三步，顺序不能换：
  /// 1. **先把上一档写过、这一档不管的键复位**。不复位的话「自然」里会
  ///    留着「上镜」的妆——用户点了一个轻档，脸上还挂着上一档的口红，
  ///    会以为按钮没反应。复位范围只取 [_appliedStyleKeys]，不取「全部
  ///    档位的键并集」：后者会把用户自己手调过、但任何一档都不含的项
  ///    一并抹成 0（例如只调过「V 脸」的人点一下「自然」）。
  /// 2. **写入本档的值**。走 [styleValueFor] 夹范围，参数范围以后收窄
  ///    也不会写进一个被着色器钳住的值。
  /// 3. **补齐锚点**。和 [_setParam] 同一条规则：自动检测到的人脸 / 地标
  ///    / 掩码只活在内存里，不落盘的话预览正常、导出原样。一键档动的是
  ///    一整套，漏这一步等于「一键之后出片没效果」。
  void _applyBeautyStyle(BeautyStyle style) {
    final keys = styleApplicableKeys(style, _styleDisabledKeys());
    if (keys.isEmpty) {
      _onFeedback('这一档要人脸才生效：先点上面的「定位人脸」');
      return;
    }
    var eff = _panelAdjustments;
    for (final k in _appliedStyleKeys) {
      if (!keys.contains(k)) eff = eff.withValue(k, AdjustSchema.byKey[k]!.def);
    }
    for (final k in keys) {
      eff = eff.withValue(k, styleValueFor(style, k));
    }

    final touchesFace = keys.any(_faceKeys.contains);
    final autoFace = _autoFace;
    final autoFeat = _autoFeatures;
    final autoSeg = _autoSegGrid;
    final writesFace = touchesFace && _doc.face == null && autoFace != null;
    final writesFeat =
        touchesFace && _doc.faceFeatures == null && autoFeat != null;
    final writesSeg = keys.any(_beautyKeys.contains) &&
        _doc.segGrid == null &&
        autoSeg != null;
    var next = _doc;
    if (writesFace || writesFeat || writesSeg) {
      next = next.copyWith(
        face: writesFace ? autoFace : null,
        faceFeatures: writesFeat ? autoFeat : null,
        segGrid: writesSeg ? autoSeg : null,
      );
    }
    _apply(
      next.copyWith(
          adjustments: panelManual(_doc, _customFilters, eff)),
      historyLabel: '风格：${style.title}',
    );
    _appliedStyleKeys = keys.toSet();
    final skipped = style.values.length - keys.length;
    _onFeedback(skipped > 0
        ? '${style.title} · ${keys.length} 项（$skipped 项缺人脸已跳过）'
        : '${style.title} · ${keys.length} 项 · 历史里可撤销');
  }

  /// 套用一种眉妆走向（面板上叫「妆感」四档）。
  ///
  /// 比一键风格简单一档：四种走向写的是**同一组四个键**，所以不需要记
  /// 「上一档写过哪些、要复位哪些」——后一档自然把前一档的值全盖掉
  /// （这也是 `brow_shape.dart` 里要求每档写满四个键的原因）。
  ///
  /// 仍然要补锚点，理由和 [_setParam] 一样：自动检测到的人脸 / 地标只活在
  /// 内存里，不落盘的话预览正常、导出原样。
  void _applyBrowShape(BrowShape shape) {
    if (_portraitDisabledKeys.containsAll(shape.values.keys)) {
      // 按钮真名是「重新识别」（面板头上那个徽章点开的也是它）。老文案
      // 写的「定位人脸」在界面上早就不存在了，用户照着找会找不到。
      _onFeedback('这四档要人脸地标：先点「重新识别」或「手动指定」');
      return;
    }
    var eff = _panelAdjustments;
    for (final k in shape.values.keys) {
      eff = eff.withValue(k, browShapeValueFor(shape, k));
    }
    final autoFace = _autoFace;
    final autoFeat = _autoFeatures;
    final writesFace = _doc.face == null && autoFace != null;
    final writesFeat = _doc.faceFeatures == null && autoFeat != null;
    var next = _doc;
    if (writesFace || writesFeat) {
      next = next.copyWith(
        face: writesFace ? autoFace : null,
        faceFeatures: writesFeat ? autoFeat : null,
      );
    }
    _apply(
      next.copyWith(adjustments: panelManual(_doc, _customFilters, eff)),
      historyLabel: '眉形：${shape.title}',
    );
    _onFeedback('${shape.title} · ${shape.tip}');
  }

  /// 套用一种肤色。
  ///
  /// 比眉形简单：这四项都**不需要人脸锚点**（皮肤美化整格是「整片处理」，
  /// 靠颜色与分割掩码，不靠 478 点），所以不用补 `face` / `faceFeatures`，
  /// 也不存在「没识别就点不动」的分支。
  ///
  /// 四档写满四个键（含 0），后一档自然把前一档盖掉——这是
  /// `skin_tone.dart` 里要求每档写满的原因。
  void _applySkinTone(SkinTone tone) {
    var eff = _panelAdjustments;
    for (final k in tone.values.keys) {
      eff = eff.withValue(k, skinToneValueFor(tone, k));
    }
    _apply(
      _doc.copyWith(adjustments: panelManual(_doc, _customFilters, eff)),
      historyLabel: '肤色：${tone.title}',
    );
    _onFeedback('${tone.title} · ${tone.tip}');
  }

  /// 套用一种天色。
  ///
  /// 与肤色档同一套写法：三档写满三个键（色调 / 强度 / 浓度），后一档把
  /// 前一档盖掉。**不需要人脸锚点**——天空判据靠分割掩码与颜色，锚点只
  /// 用来定「哪边是上」，没有它也能按上半画面工作。
  void _applySkyTone(SkyTone tone) {
    var eff = _panelAdjustments;
    for (final k in tone.values.keys) {
      eff = eff.withValue(k, skyToneValueFor(tone, k));
    }
    _apply(
      _doc.copyWith(adjustments: panelManual(_doc, _customFilters, eff)),
      historyLabel: '天空：${tone.title}',
    );
    _onFeedback('${tone.title} · ${tone.tip}');
  }


  /// 只重置当前通道的曲线（曲线的「重置」和「全部重置」必须分开：
  /// 调完红通道发现不对，不该连亮度曲线一起扔掉）。
  void _resetCurveChannel() {
    _apply(
      _doc.copyWith(
        curves: _doc.curves.withChannel(_curveChannel, ToneCurve.linear),
      ),
      historyLabel: '重置${CurveSet.channelNames[_curveChannel]}曲线',
      rebuildLut: true,
    );
  }

  // ————————————————————————— UI —————————————————————————

  @override
  Widget build(BuildContext context) {
    _syncCubeBinding();
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) => PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _flushSave();
      },
      child: Scaffold(
        backgroundColor: _kBg,
        body: SafeArea(
          child: themedSurface(
            child: LayoutBuilder(
              builder: (context, constraints) {
                // 桌面 Lightroom 骨架：左右折叠面板 + 中央大预览。
                // 顶部仍用手机那一条（返回/撤销/直方图/原图/导出），底部
                // 模块栏和参数面板都不画——它们变成左右栏里的折叠组。
                if (widget.lightroom) return _buildLightroomBody();
                // 人像面板按内容收（见 [_portraitPanelHeight]），
                // 其它模块仍按 6/10 撑开。
                final panelH = _portraitMode
                    ? _portraitPanelHeight(constraints.maxHeight)
                    : _panelHeightFor(constraints.maxHeight);
                return Column(
                  children: [
                    _buildTopBar(),
                    Expanded(
                      key: const ValueKey('camimg.previewSlot'),
                      child: _buildPreview(),
                    ),
                    if (_panelExpanded) _buildPanel(panelH),
                    _buildToolBar(),
                  ],
                );
              },
            ),
          ),
        ),
      ),
      ),
    );
  }

  // ── 桌面 Lightroom 骨架 ──────────────────────────────────────────────
  // 只搬位置，不造参数：每个折叠组展开后画的还是 [_buildPanelHeader] +
  // [_buildPanelBody]，模块切换还是 [_selectModule]，眼睛/重置/浮层全照旧。

  /// 右侧调整栏的折叠组。顺序照 Lightroom 的「基本 → 曲线 → 细节 → 镜头
  /// 校正 → 效果 → 校准」，后面接 CamImg 自己的局部工具。
  static const List<_Module> _lrAdjustGroups = [
    _Module.light,
    _Module.color,
    _Module.curve,
    _Module.effects,
    _Module.detail,
    _Module.optics,
    _Module.calibration,
    _Module.crop,
    _Module.mask,
    _Module.heal,
    _Module.liquify,
  ];

  Widget _buildLightroomBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTopBar(),
        Expanded(
          key: const ValueKey('camimg.previewSlot'),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: EditPage.desktopNavWidth,
                child: _buildLightroomNav(),
              ),
              VerticalDivider(width: 1, color: _kLine),
              Expanded(child: _buildPreview()),
              VerticalDivider(width: 1, color: _kLine),
              SizedBox(
                width: EditPage.desktopPanelWidth,
                child: _buildLightroomAdjust(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 折叠组的标题行：点一下调 [_selectModule]，和手机底部模块栏同一套
  /// 展开规则（点当前组收起，点别的组展开）。
  Widget _lrGroupHeader(_Module m, {required bool expanded}) {
    final active = _module == m && expanded;
    final changed = _hasEdits(m);
    return InkWell(
      onTap: () => _selectModule(m),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        color: active ? appTheme.selectedColors.fill : Colors.transparent,
        child: Row(
          children: [
            Icon(
              expanded && active ? Icons.expand_less : Icons.chevron_right,
              size: 15,
              color: active ? _kAccent : _kSub,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                _moduleTitle(m),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? appTheme.selectedColors.text : _kText,
                ),
              ),
            ),
            if (changed)
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: _kAccent,
                  shape: BoxShape.circle,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 窄栏（210px）专用的面板头：完整 [_buildPanelHeader] 塞不下，
  /// 这里只保留标题和该模块真正需要的操作，回调仍是原来那几个。
  Widget _lrNarrowHeader(_Module m) {
    return SizedBox(
      height: 36,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _moduleTitle(m),
                style: TextStyle(color: _kText, fontSize: 12),
              ),
            ),
            if (m == _Module.presets)
              IconButton(
                tooltip: '存为预设',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(Icons.add, size: 16, color: _kSub),
                onPressed: _savePresetDialog,
              ),
            if (m == _Module.history)
              IconButton(
                tooltip: '创建版本',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(Icons.bookmark_add_outlined, size: 16, color: _kSub),
                onPressed: _createVersion,
              ),
          ],
        ),
      ),
    );
  }

  /// 左栏：导航器（缩略图）+ 预设 + 历史记录。
  Widget _buildLightroomNav() {
    final t = appTheme;
    return Container(
      color: t.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: Text('导航器',
                style: TextStyle(
                    color: _kText, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: AspectRatio(
              aspectRatio: 3 / 2,
              child: Container(
                decoration: BoxDecoration(
                  color: t.bar,
                  border: Border.all(color: t.line, width: 0.6),
                ),
                child: _previewImage == null
                    ? const SizedBox()
                    : FittedBox(
                        fit: BoxFit.contain,
                        child: SizedBox(
                          width: _previewImage!.width.toDouble(),
                          height: _previewImage!.height.toDouble(),
                          child: RawImage(image: _previewImage!),
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          _lrGroupHeader(_Module.presets,
              expanded: _module == _Module.presets && _panelExpanded),
          if (_module == _Module.presets && _panelExpanded)
            SizedBox(
              height: 330,
              child: Column(
                children: [
                  _lrNarrowHeader(_Module.presets),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: _buildPanelBody(),
                    ),
                  ),
                ],
              ),
            ),
          _lrGroupHeader(_Module.history,
              expanded: _module == _Module.history && _panelExpanded),
          if (_module == _Module.history && _panelExpanded)
            SizedBox(
              height: 240,
              child: Column(
                children: [
                  _lrNarrowHeader(_Module.history),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: _buildPanelBody(),
                    ),
                  ),
                ],
              ),
            ),
          const Spacer(),
        ],
      ),
    );
  }

  /// 右栏：直方图 + 可折叠调整组。展开的那一组画真实面板头与面板体。
  Widget _buildLightroomAdjust() {
    final t = appTheme;
    return Container(
      color: t.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                Text('直方图',
                    style: TextStyle(
                        color: _kText,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600)),
                const Spacer(),
                if (_stats.red.isNotEmpty)
                  SizedBox(
                    height: 54,
                    width: 180,
                    child: HistogramPanel(stats: _stats),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: t.line),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final m in _lrAdjustGroups) ...[
                    _lrGroupHeader(m,
                        expanded: _module == m && _panelExpanded),
                    if (_module == m && _panelExpanded)
                      SizedBox(
                        height: 360,
                        child: Column(
                          children: [
                            _buildPanelHeader(),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12),
                                child: _buildPanelBody(),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    final t = appTheme;
    // 顶栏是一整块深色条（编辑部网格 / 霓虹工作台 / 影院沉浸都是），
    // 纸白底上挑的墨色压上去会消失，所以前景按顶栏自己的底色算。
    final barInk = t.inkOn(t.glass ? t.surface : t.bar);
    return Container(
      height: _topBarH,
      decoration: BoxDecoration(
        color: t.glass ? t.surface.withValues(alpha: 0.72) : t.bar,
        border: t.hardEdges
            ? Border.all(color: t.border, width: 0.8)
            : Border(bottom: BorderSide(color: t.line, width: 0.6)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back_ios_new, size: 18),
            color: barInk.text,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32),
            onPressed: () async {
              await _flushSave();
              if (!mounted) return;
              if (widget.onBack != null) {
                widget.onBack!();
              } else {
                Navigator.pop(context, true);
              }
            },
          ),
          Expanded(
            child: Center(
              child: Text(
                // 这里只放文件名。参数反馈（「没找到明显的竖直线」「角度
                // +0.4°」）以前顶掉文件名显示在这一格，标题突然变成一句
                // 提示，看起来像文件被改名了。反馈改成预览区底部的小胶囊。
                widget.photo.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: barInk.subtext,
                ),
              ),
            ),
          ),
          _topIcon(Icons.undo, '撤销', _canUndo ? _undo : null),
          _topIcon(Icons.redo, '重做', _canRedo ? _redo : null),
          _topIcon(
            Icons.bar_chart,
            '直方图',
            () {
              setState(() => _showHistogram = !_showHistogram);
              _scheduleStats();
            },
            active: _showHistogram,
          ),
          _buildMoreMenu(),
          GestureDetector(
            onTapDown: (_) => setState(() => _showOriginal = true),
            onTapUp: (_) => setState(() => _showOriginal = false),
            onTapCancel: () => setState(() => _showOriginal = false),
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 8),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: _showOriginal
                    ? appTheme.selectedColors.fill
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 6),
              ),
              child: Text(
                '原图',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _showOriginal
                      ? appTheme.selectedColors.text
                      : appTheme.inkOn(
                          appTheme.glass ? appTheme.surface : appTheme.bar)
                          .subtext,
                ),
              ),
            ),
          ),
          _topIcon(Icons.ios_share, '导出', _exporting ? null : _export,
              loading: _exporting),
        ],
      ),
    );
  }

  Widget _topIcon(IconData icon, String tooltip, VoidCallback? onTap,
      {bool active = false, bool loading = false}) {
    final ink = appTheme.inkOn(
        appTheme.glass ? appTheme.surface : appTheme.bar);
    return IconButton(
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      onPressed: onTap,
      icon: loading
          ? SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: appTheme.highlight),
            )
          : Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color:
                    active ? appTheme.selectedColors.fill : Colors.transparent,
                borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 6),
              ),
              child: Icon(
                icon,
                size: 18,
                color: onTap == null
                    ? ink.faint
                    : active
                        ? appTheme.selectedColors.text
                        : ink.text,
              ),
            ),
    );
  }

  Widget _buildMoreMenu() {
    return PopupMenuButton<String>(
      padding: EdgeInsets.zero,
      icon: Icon(Icons.more_horiz, size: 19, color: _kText),
      color: _kPanel,
      onSelected: (value) {
        switch (value) {
          case 'copy':
            _copySettings();
          case 'paste':
            _pasteSettings();
          case 'version':
            _createVersion();
          case 'presetFiles':
            _openPresetFiles();
          case 'info':
            _showInfo();
          case 'restore':
            _restoreOriginal();
          // 收藏的**标记**不再画在画面上（用户要求编辑页保持干净的取景画面），
          // 但动作保留——菜单文案本身就带状态，「取消收藏 / 标记为收藏」
          // 一眼能看出当前是什么，改完也有 toast。
          case 'flag':
            setState(() =>
                _record = _record.copyWith(flagged: !_record.flagged));
            _scheduleSave();
            _toast(_record.flagged ? '已标记为收藏' : '已取消收藏');
          case 'rate':
            setState(() => _record = _record.copyWith(
                rating: (_record.rating + 1) % 6));
            _scheduleSave();
            _toast('星级：${_record.rating}');
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'copy', child: _MenuItem('复制编辑设置')),
        const PopupMenuItem(value: 'paste', child: _MenuItem('粘贴编辑设置')),
        const PopupMenuItem(value: 'version', child: _MenuItem('创建版本')),
        const PopupMenuItem(
            value: 'presetFiles', child: _MenuItem('预设与 LUT 管理')),
        const PopupMenuItem(value: 'info', child: _MenuItem('照片信息')),
        PopupMenuItem(
          value: 'flag',
          child: _MenuItem(_record.flagged ? '取消收藏' : '标记为收藏'),
        ),
        PopupMenuItem(
          value: 'rate',
          child: _MenuItem('星级：${_record.rating}（点击循环）'),
        ),
        const PopupMenuItem(value: 'restore', child: _MenuItem('还原为原图')),
      ],
    );
  }

  Widget _buildPreview() {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: _kAccent, strokeWidth: 2),
      );
    }
    if (_loadError != null) {
      return Center(
          child: Text(_loadError!,
              style: TextStyle(color: _kSub, fontSize: 12)));
    }
    final image = _workImage ?? _previewImage!;
    final lut = _previewCurveLut;
    // 直方图浮层要按「预览区实际大小」夹取位置，所以这里量一次尺寸。
    return LayoutBuilder(
      builder: (context, box) {
        final viewport = Size(box.maxWidth, box.maxHeight);
        final histPos = _histClamped(viewport);
        // 裁剪模块里显示「未裁切」的整幅画面 + 可拖取景框，
        // 其余模块显示裁剪后的结果。两者的宽高比都由 image 自己给出。
        final showCropFrame = _module == _Module.crop &&
            _panelExpanded &&
            !_quadAdjusting &&
            !_eyeHidden(EditModule.crop) &&
            image.width > 0 &&
            image.height > 0;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPressStart: (_) => setState(() => _showOriginal = true),
          onLongPressEnd: (_) => setState(() => _showOriginal = false),
          onDoubleTap: _zoomCtl.reset,
          child: Stack(
            children: [
              // 双指缩放包在「照片 + 各种浮层」外面：裁剪框、四角框、蒙版
              // 跟着画面一起缩放，坐标映射才不会错位。单指手势不经过它
              // （见 [PinchZoomView]），所以拖框、画笔照常可用。
              Positioned.fill(
                child: PinchZoomView(
                  controller: _zoomCtl,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.contain,
                            child: SizedBox(
                              width: image.width.toDouble(),
                              height: image.height.toDouble(),
                              child: CustomPaint(
                                painter: AdjustPainter(
                                  image: image,
                                  curveLut: lut,
                                  shader: _shader!,
                                  adjustments: _effective,
                                  cube: _previewCube,
                                  masks: _previewMasks,
                                  brush: _previewBrush,
                                  heal: _previewHeal,
                                  warp: _previewWarp,
                                  faceWarp: _faceWarp.image,
                                  faceWarpRect: _faceWarp.rect,
                                  segMask: _segImage,
                                  blemish: _blemishImage,
                                  tooth: _toothImage,
                                  makeup: _makeupImage,
                                  wrinkle: _wrinkleImage,
                                  face: _effectiveFace,
                                  // 身形锚点必须和导出用同一份：预览漏传过一次，
                                  // 结果「拖滑杆画面不动、导出却有变化」。
                                  body: _effectiveBody,
                                  // 眉妆要靠地标画色带，同样必须和导出同源。
                                  features: _effectiveFeatures,
                                  // 用「画的到底是不是预览原图」判断，而不是看 crop 是否
                                  // 为空——裁剪是异步重渲染的，拖滑杆时两者会短暂不同步。
                                  flipImageY: !identical(image, _previewImage),
                                  // 叠加预览：只有蒙版模块、面板展开、没按「看原图」
                                  // 且蒙版本身没被眼睛关掉时才染色。
                                  peekMask: _peekMaskOrNull,
                                  peekColor: _maskPeekRgb,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      // 裁剪取景框：可拖可缩放。以前这里是一层只画的网格，
                      // 只能靠面板里的边距滑杆挪框，手指在画面上拖没反应。
                      if (showCropFrame)
                        Positioned.fill(
                          child: CropOverlay(
                            rect: _doc.crop.rect,
                            imageAspect: image.width / image.height.toDouble(),
                            aspect: CropRatios.normalizedAspect(
                              label: _doc.crop.ratioLabel,
                              srcSize: Size(
                                _previewImage!.width.toDouble(),
                                _previewImage!.height.toDouble(),
                              ),
                              quarterTurns: _doc.crop.quarterTurns % 4,
                            ),
                            isPinching: () => _zoomCtl.isPinching,
                            onChanged: (r) => _apply(_doc.copyWith(
                                crop: _doc.crop.copyWith(rect: r))),
                            onCommit: () {
                              // 裁剪模块的预览本来就是整幅画面，改 rect 不
                              // 影响它，所以松手才重算一次工作图。
                              _scheduleWork();
                              _commitHistory('裁剪取景');
                            },
                          ),
                        ),
                      // 四点透视：草稿只在组件内部更新，松手才写进编辑文档。
                      // 此时 _prepareWork 已把预览退回未变形的画面，坐标严格对应。
                      if (_module == _Module.crop &&
                          _panelExpanded &&
                          _quadAdjusting &&
                          _doc.crop.corners != null)
                        Positioned.fill(
                          child: QuadOverlay(
                            corners: _doc.crop.corners!,
                            aspectRatio: image.width / image.height,
                            onCommit: _commitQuad,
                            onFeedback: _onFeedback,
                          ),
                        ),
                      // 蒙版可视化：可拖动中心点，几何量与着色器共用同一套归一化坐标
                      if (_module == _Module.mask &&
                          _panelExpanded &&
                          !_showOriginal &&
                          !_eyeHidden(EditModule.mask) &&
                          _doc.hasMask)
                        Positioned.fill(
                          child: MaskOverlay(
                            masks: _doc.masks,
                            activeIndex: _activeIndex,
                            aspectRatio: image.width / image.height,
                            onChanged: (i, cx, cy) => _updateMaskAt(
                                i, _doc.masks[i].copyWith(cx: cx, cy: cy)),
                            onCommit: () => _commitHistory('调整蒙版位置'),
                            brushRadius: _brushRadius,
                            brushFlow: _brushFlow,
                            brushHardness: _brushHardness,
                            brushErase: _brushErase,
                            onBrushStart: _brushStart,
                            onBrushUpdate: _brushUpdate,
                            onBrushEnd: _brushEnd,
                          ),
                        ),
                      // 修复画笔 / 液化的画面交互层。与蒙版叠加互斥：
                      // 两者都要吃掉拖动，同时在场会抢手势。
                      if (_module == _Module.heal &&
                          _panelExpanded &&
                          !_showOriginal &&
                          !_eyeHidden(EditModule.heal))
                        Positioned.fill(
                          child: SpotOverlay(
                            aspectRatio: image.width / image.height,
                            radius: _dabRadius,
                            accent: _kAccent,
                            markerRadius: _dabRadius * 0.45,
                            markers: [
                              for (final d in _doc.dabs)
                                Offset(d.x, d.y),
                            ],
                            onStamp: _stampHeal,
                            onCommit: () => _commitHistory('修复画笔'),
                          ),
                        ),
                      if (_module == _Module.liquify &&
                          _panelExpanded &&
                          !_showOriginal &&
                          !_eyeHidden(EditModule.liquify))
                        Positioned.fill(
                          child: SpotOverlay(
                            aspectRatio: image.width / image.height,
                            radius: _warpRadius,
                            accent: _kAccent,
                            onStamp: _stampWarp,
                            onCommit: () => _commitHistory('液化'),
                          ),
                        ),
                      // 人脸定位层：**只在手动指定时出现**。
                      // 自动识别是全自动的，识别完不在画面上留一个框——
                      // 编辑页的取景画面要保持干净（用户明确要求过）。
                      // 手点的那两颗点必须看得见，所以这时才挂这一层。
                      if (_module == _Module.beauty &&
                          _panelExpanded &&
                          !_showOriginal &&
                          !_eyeHidden(EditModule.beauty) &&
                          _facePickStage > 0)
                        Positioned.fill(
                          child: FacePickOverlay(
                            aspectRatio: image.width / image.height,
                            accent: _kAccent,
                            face: _effectiveFace,
                            first: _facePickFirst,
                            picking: _facePickStage > 0,
                            onTap: (p) =>
                                _pickFacePoint(StrokePoint(p.dx, p.dy)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_showHistogram && _stats.red.isNotEmpty)
                Positioned(
                  left: histPos.dx,
                  top: histPos.dy,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    // 长按空实现：把「按住看原图」的手势从父层抢过来，
                    // 否则手指在直方图上停一下，画面就会闪成原图。
                    onLongPressStart: (_) {},
                    onPanStart: (_) => setState(() => _histPos = histPos),
                    onPanUpdate: (d) => setState(() {
                      _histPos = _clampHist(
                        (_histPos ?? histPos) + d.delta,
                        viewport,
                      );
                    }),
                    child: HistogramPanel(stats: _stats),
                  ),
                ),
              if (_showOriginal)
                const Positioned(
                  top: 12,
                  left: 0,
                  right: 0,
                  child: Center(child: _OriginalBadge()),
                ),
                // 放大后给一个明确的倍数与复位入口：双击虽然能复位，
                // 但「双击」这件事本身看不见，得有个地方告诉用户现在放大了。
                // 只订阅缩放控制器，手势期间不会把整页重建一遍。
                //
                // 注意 [Positioned] 必须在外、AnimatedBuilder 在内：这个 Stack
                // 的其他子级全是 Positioned，一旦出现一个「未定位」的子级
                // （收起时返回的 SizedBox.shrink），Stack 就会按它算自身宽度
                // ——宽度被算成 0，整个预览区就画不出来了。
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: AnimatedBuilder(
                    animation: _zoomCtl,
                    builder: (context, _) {
                      if (!_zoomCtl.isZoomed) return const SizedBox.shrink();
                      return GestureDetector(
                        onTap: _zoomCtl.reset,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${_zoomCtl.scale.toStringAsFixed(1)}× · 点此复位',
                            style: const TextStyle(
                                color: Colors.white, fontSize: 10),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              // 人像入口：**不放在底部模块栏里**。
              //
              // 美观 / 光线 / 颜色那排是「整幅画面怎么调」，人像是「这张脸
              // 怎么修」，两件事。放在同一条栏里，用户会把它当成第十个调色
              // 滑杆组（这正是这轮要修的）。入口钉在画面右下角，进人像之后
              // 整条底栏换掉，出口是底栏左边的「调整」。
              if (!_portraitMode && !_showOriginal)
                Positioned(right: 10, bottom: 10, child: _portraitEntry()),
              // 操作反馈：底部浮出的小胶囊。放预览区而不是顶栏，既不占
              // 文件名，也离被操作的地方更近（角度、自动摆平都在画面上）。
              if (_feedback != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  // 放大时左下角有「N× · 点此复位」胶囊，反馈要往上让开，
                  // 否则两个胶囊会叠在一起。Positioned 必须在外层，里面
                  // 不能再套 Positioned（这里只改内边距）。
                  child: AnimatedBuilder(
                    animation: _zoomCtl,
                    builder: (context, _) => Padding(
                      padding: EdgeInsets.only(
                          bottom: _zoomCtl.isZoomed ? 44 : 12),
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            constraints: BoxConstraints(
                              // 右下角有「人像」入口（约 76 宽 + 10 边距），
                              // 提示胶囊左右各让开一半，别压住它。
                              maxWidth: box.maxWidth - 200,
                            ),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.66),
                              borderRadius: BorderRadius.circular(
                                  appTheme.hardEdges ? 2 : 20),
                            ),
                            child: Text(
                              _feedback!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// 把直方图左上角夹进预览区，保证它永远整块可见、不压到面板外面。
  Offset _clampHist(Offset raw, Size area) {
    const w = HistogramPanel.defaultWidth;
    const h = HistogramPanel.defaultHeight;
    const pad = 6.0;
    final maxX = math.max(pad, area.width - w - pad);
    final maxY = math.max(pad, area.height - h - pad);
    return Offset(
      raw.dx.clamp(pad, maxX),
      raw.dy.clamp(pad, maxY),
    );
  }

  /// 没拖过的时候放在左上角；拖过就按当前预览区重新夹一次
  /// （面板展开/收起、切横竖屏都会改预览区大小）。
  Offset _histClamped(Size area) =>
      _clampHist(_histPos ?? const Offset(10, 12), area);

  /// 顶栏与底栏高度，[_panelHeightFor] 用它算可用高度。
  static const double _topBarH = 50;

  /// 模块栏高度。图标 + 一行文字基础 72；系统字体放大时只让「文字多出的
  /// 那部分」加上去——整条按倍数放大会把预览区吃掉太多。
  ///
  /// 2.0 倍字号时若还是 72，「历史记录」会被折成两行再被栏高裁掉一半。
  double get _toolBarH {
    final scale = MediaQuery.textScalerOf(context).scale(1.0);
    return 72 + (10 * scale - 10).clamp(0.0, 22.0);
  }

  /// 参数控制区的目标高度：所有模块共用一个值。
  ///
  /// 以前每个模块各写一个固定像素（曲线只有 254，曲线图再被压成 132 高
  /// 的横条），既太扁，切换模块时预览区还会跟着一跳一跳。
  ///
  /// 现在统一按可用高度算，取 6/10（用户要求「至少占页面内容高度的
  /// 6/10」）。基数是「去掉顶栏与底栏之后的可视区」而不是整个 SafeArea：
  /// 用整个高度算会让预览区只剩两百多，图就没法看了。下限 320 兜住矮屏，
  /// 上限 0.72 兜住预览区不被压没。
  double _panelHeightFor(double contentHeight) {
    final usable =
        math.max(0.0, contentHeight - _topBarH - _toolBarH);
    final target = usable * 0.6;
    final minH = math.min(320.0, usable * 0.62);
    final maxH = usable * 0.72;
    return target.clamp(minH, maxH);
  }

  /// 人像面板的高度：**按内容收，不按 6/10 撑**。
  ///
  /// 其它模块仍是「滑杆列表」，需要高度；人像面板 v1.3.24 起是
  /// 「一根滑杆 + 一行图标」，内容只有一百七八十 dp。继续按 6/10 撑开
  /// 的话，中间会空出两百多 dp——用户看到的是「面板没做完」。
  ///
  /// 像素蛋糕那一类 App 的人像面板也只是一条贴着底部的短条：**图片才是
  /// 主体**，工具不该占掉六成屏幕。所以进人像时预览区会变大一次，这是
  /// 刻意的，不是布局抖动。
  ///
  /// 下限 150 兜住空分类（牙齿美化只有一项），上限仍是 [_panelHeightFor]：
  /// 系统字号放到 2 倍时内容会长高，但不能把预览吃光。
  double _portraitPanelHeight(double contentHeight) {
    final scale = MediaQuery.textScalerOf(context).scale(1.0);
    final bump = (scale - 1.0).clamp(0.0, 1.0);
    final group = portraitGroups[_portraitTab];
    double want;
    if (group.isPreset) {
      // 预设格是「风格胶囊 + 四档说明」两段（状态行在识别成功时已收进
      // 面板头，见 [_portraitStatusRowShown]）。
      //
      // 字号一放大，四颗三字胶囊就从一行变两行（AdaptiveChipRow 兜住
      // 换行），说明区被挤到只剩两行——真机上「奶油肌 / 写真」两句直接
      // 消失。所以这一格的补偿系数最大（120dp 满补）。
      //
      // 174 而不是 158：默认字号下四行说明也放不下。模拟器（1080×2400，
      // dpr 2.625）实测面板底边在 2147px，而第四行「写真 · …」的字框是
      // 2108..2150、下面还要 10dp 内边距（26px），差 11dp——那一行被齐着
      // 字腰切断，读起来像排版坏了（说明区是可滚的，但没有滚动提示，
      // 用户只会当成裁切）。158+16=174 留出 5dp 余量。
      want = 174.0 + 120.0 * bump;
      if (_portraitStatusRowShown) want += 56.0;
    } else {
      // 190 → 208：真机 1080×2400（dpr 2.625）上这一格的实际内容比 190
      // 高 17dp，底部项行的图标与名称被切掉一截——debug 包里直接画着
      // 「BOTTOM OVERFLOWED BY 17 PIXELS」，release 里是静默裁掉，
      // 表现为「项行文字只露一半」。17dp 的预览区代价换标签完整。
      // 一格的固定内容：滑杆 46 + 提示 31（定两行，见 [_portraitHintLine]）
      // + 项行 64 + 间距与余量 12 + 面板上下留白 8。
      //
      // 旧版这里是 208（状态行 56 + 滑杆 46 + 提示 16 + 项行 62 + 余量）。
      // 这一轮把状态行收进面板头（见 [_faceBadgeable]）、提示行定高、项行
      // 从 62 抬到 64 的尝试被退回了：面板高度是按内容累加算出来的，多
      // 出来的 2dp 会一像素一像素往外顶（debug 包连报三次溢出：17 → 5.6
      // → 2.6 像素）。项行回到 62，面板 185 就有约 2dp 余量。
      // 188 而不是 186：v1.3.34 给「面部重塑 · 脸型」补到 13 项之后，真机
      // 上这一格报 `BOTTOM OVERFLOWED BY 0.689 PIXELS`——黄黑相间的溢出条
      // 直接盖在预览区底边上（release 里静默裁掉，表现为项行文字少半行）。
      // 0.689 说明只差不到一像素，但面板高度是整数，只能整档抬。
      want = 188.0;
      // 状态行真出现时才加它的高度；判据与内容用同一个 getter，避免
      // 「按有状态行算高度、实际没画」的空当。
      if (_portraitStatusRowShown) want += 56.0;
      if (group.isNested) want += 34; // 二级胶囊行
      // 眉形四档只在眉妆那一页：别的二级页不多留这 38dp，否则预览区
      // 白矮一截，而那里根本没有内容要占。
      if (showsBrowShapeRow(group, _portraitSub)) want += 38;
      // 肤色四档只在「皮肤美化」那一格（判据是数据，见 [showsSkinToneRow]）。
      if (showsSkinToneRow(group)) want += 38;
      // 天色四档只在「背景环境 · 天空」那一页。判据同样是数据（这一页的
      // 参数里有没有三档要写的全部键），切换到头发/衣物页时不多留这 38dp。
      if (showsSkyToneRow(
          portraitParams(_portraitTab, sub: _portraitSub).map((p) => p.key))) {
        want += 38;
      }
      // 双眼不对称提示行只在差异超过 6% 时出现，但高度必须先留出来：
      // 不留的话它会挤掉项行，用户点完「一键拉平」找不到下面那一行。
      // 实测「图标 + 两行状态 + 眼距说明」合计约 68dp，比通用状态行高一截。
      if (group.title == '眼部美化') want += 40;
      // 眼睛 / 眉形多一行「作用：双侧｜左｜右」。不加这一段，那一行会被
      // 提示行与项行挤掉——真机上看到的是滑杆贴着项行、三态开关消失。
      final sel = _portraitSelected(
          portraitParams(_portraitTab, sub: _portraitSub));
      if (sel != null && FaceWarpGeometry.uiSidedKeys.contains(sel.key)) {
        want += 40 + 8.0 * bump;
      }
      want += 34.0 * bump; // 状态行与项名会各涨一行
    }
    return want.clamp(150.0, _panelHeightFor(contentHeight));
  }

  Widget _buildPanel(double height, {bool side = false}) {
    final t = appTheme;
    return Container(
      // 稳定 key：收起/展开时这一格会从 Column 里消失，不带 key 的话
      // Flutter 会把「模块栏」就地复用到这个下标的元素上，栏里的横向
      // 滚动位置随之丢失（见 [ModuleBar] 的说明）。
      //
      // 高度由 [_panelHeightFor] 统一给出：所有模块一致，切模块预览区不跳。
      key: const ValueKey('camimg.adjustPanel'),
      height: side ? null : height,
      width: side ? EditPage.desktopPanelWidth : null,
      decoration: BoxDecoration(
        color: t.glass ? t.surface.withValues(alpha: 0.82) : t.surface,
        // 桌面侧栏贴右边，分隔线画在左侧；手机端仍是底边分隔 + 顶部圆角。
        border: side
            ? Border(left: BorderSide(color: t.line, width: 0.6))
            : (t.hardEdges
                ? Border.all(color: t.border, width: 0.8)
                : Border(top: BorderSide(color: t.line, width: 0.6))),
        borderRadius: !side && t.radius > 8
            ? BorderRadius.vertical(top: Radius.circular(t.radius))
            : null,
        boxShadow: !side && t.layout == AppLayout.soft
            ? [BoxShadow(color: t.text.withValues(alpha: 0.08), blurRadius: 14)]
            : null,
      ),
      child: Column(
        children: [
          _buildPanelHeader(),
          Expanded(
            child: Padding(
              // 设计规范：屏幕左右边距 16（与面板标题、预设网格一致）。
              // 「滑杆要长」靠的是轨道两端内缩只有 10px + 数值列 30px，
              // 不是把内容顶到屏幕边上——上一轮压到 6 让文字几乎贴边。
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: _buildPanelBody(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPanelHeader() {
    final edited = _hasEdits(_module);
    return SizedBox(
      // 标题行跟着字号长：定高 38 在大字体下会把标题和右侧按钮压扁。
      height: MediaQuery.textScalerOf(context).scale(38),
      child: Padding(
        // 与面板内容、预设网格统一：左右 16。
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(_moduleTitle(_module),
                style: TextStyle(
                    color: _kText, fontSize: 13.5, fontWeight: FontWeight.w600)),
            const SizedBox(width: 6),
            // 眼睛紧跟标题（用户要的就是「标题后面」）。说明文字改成
            // Expanded + 省略号，免得加上按钮后长提示把右侧操作挤出屏幕。
            if (hasEyeToggle(_module)) _buildEyeButton(edited),
            if (hasEyeToggle(_module)) const SizedBox(width: 7),
            Expanded(
              child: Text(
                _moduleHint(_module),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _kSub, fontSize: 10.5),
              ),
            ),
            // 人像：人脸状态常驻在这里（见 [_faceBadgeable]）。放在「重置」
            // 左边，是因为它属于「画面对不对」这一类信息，与重置同在右侧
            // 一列，不打断左边的标题—分类说明这条阅读线。
            if (_module == _Module.beauty && _faceBadgeable) ...[
              const SizedBox(width: 6),
              _faceBadge(),
            ],
            if (_module == _Module.light)
              TextButton(
                onPressed: _autoAdjust,
                style: _smallButtonStyle(),
                child: const Text('自动', style: TextStyle(fontSize: 11.5)),
              ),
            if (_module == _Module.presets) ...[
              IconButton(
                tooltip: '预设与 LUT 管理',
                padding: EdgeInsets.zero,
                constraints:
                    BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(Icons.folder_open_outlined,
                    size: 17, color: _kSub),
                onPressed: _openPresetFiles,
              ),
              TextButton(
                onPressed: _savePresetDialog,
                style: _smallButtonStyle(),
                child: const Text('存为预设',
                    style: TextStyle(fontSize: 11.5)),
              ),
            ],
            if (_module == _Module.history)
              TextButton(
                onPressed: _createVersion,
                style: _smallButtonStyle(),
                child: const Text('创建版本',
                    style: TextStyle(fontSize: 11.5)),
              ),
            // 曲线模块的两个重置都放进了面板上部（见 _buildCurveBody）：
            // 「重置此通道」离曲线更近，「全部重置」和它并排才好比较区别。
            if (_module != _Module.history && _module != _Module.curve)
              _resetChip(edited),
          ],
        ),
      ),
    );
  }

  ButtonStyle _smallButtonStyle() => TextButton.styleFrom(
        foregroundColor: _kAccent,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );

  /// 面板头的「重置」。
  ///
  /// 以前是一个**裸文字** TextButton：有改动时染成强调色，没改动时染成 faint。
  /// 真机上「没改动」的形态只剩一行暗字，形状完全没有——放在「已识别」胶囊
  /// 右边，被读成一行说明文字而不是一个可点的入口。用户的原话就是
  /// 「眼部与美妆两页没有重置入口」，而那时按钮其实一直在那儿，只是
  /// 暗到看不出是按钮。
  ///
  /// 所以这里改成常驻描边胶囊：**轮廓一直画**（无可重置时描边用分隔线色），
  /// 有改动时才把描边、底色、文字一起点亮成强调色。这样「能不能点」仍然
  /// 一眼可读（颜色），「这里有个按钮」也永远成立（形状）。
  Widget _resetChip(bool edited) {
    final t = appTheme;
    final ink = edited ? _kAccent : t.faint;
    return Semantics(
      button: true,
      enabled: edited,
      label: edited ? '重置「${_moduleTitle(_module)}」' : '当前没有可重置的调整',
      child: GestureDetector(
        onTap: edited ? () => _resetModule(_module) : null,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: edited ? _kAccent.withValues(alpha: 0.14) : null,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: edited ? _kAccent.withValues(alpha: 0.55) : t.line,
              width: 0.8,
            ),
          ),
          child: Text(
            '重置',
            style: TextStyle(
              color: ink,
              fontSize: 11.5,
              fontWeight: edited ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEyeButton(bool edited) => EyeToggleButton(
        hidden: _eyeHidden(_module),
        edited: edited,
        panelName: _moduleTitle(_module),
        onToggle: (hidden) => _setEye(_module, hidden),
        onPeek: (holding) => _peekEye(_module, holding),
      );

  /// 点按：持久开关。只是预览状态，不进 [_apply]，所以历史、sidecar、
  /// 导出都不受影响；关着眼睛出片照样带全部调整。
  void _setEye(EditModule m, bool hidden) {
    setState(() {
      if (hidden) {
        _eyeOff.add(m);
      } else {
        _eyeOff.remove(m);
      }
      _eyePeek = null;
    });
    _refreshEyePreview(m);
    final teachPeek = !_eyeHintShown && hidden;
    _eyeHintShown = true;
    _onFeedback(
      '${hidden ? '已隐藏' : '已恢复'}「${_moduleTitle(m)}」效果'
      '${teachPeek ? ' · 长按眼睛可临时对比' : ''}',
    );
  }

  /// 长按：临时反转。松手回到点按留下的状态。
  void _peekEye(EditModule m, bool holding) {
    if (!mounted) return;
    setState(() => _eyePeek = holding ? m : null);
    _refreshEyePreview(m);
  }

  void _refreshEyePreview(EditModule m) {
    // 裁剪改变的是工作图本身（异步重渲染），其余模块只需重画 shader。
    if (m == EditModule.crop) _scheduleWork();
    _scheduleStats();
  }

  String _moduleTitle(_Module m) => switch (m) {
        _Module.presets => '预设',
        _Module.light => '光线',
        _Module.color => '颜色',
        _Module.effects => '效果',
        _Module.detail => '细节',
        _Module.beauty => '人像',
        _Module.heal => '修复画笔',
        _Module.liquify => '液化',
        _Module.curve => '曲线',
        _Module.crop => '裁剪',
        _Module.mask => '蒙版',
        _Module.optics => '光学',
        _Module.calibration => '校准',
        _Module.history => '历史记录',
      };

  /// 底部提示条上人像分类的说明。
  ///
  /// 二级分类必须说到**当前这一层**：只写「面部」的话，用户在脸型页和
  /// 鼻唇页看到的提示一模一样，等于没写。
  ///
  /// **不再带分类名前缀（v1.3.32）**：面板头右侧多了「已识别」徽章之后，
  /// 提示行只剩十五六个字的宽度，「皮肤美化 · 只动肤色与质感，不动背景」
  /// 被截成「…质感，不…」。分类名在下面分类栏里已经高亮着，前缀是纯冗余，
  /// 去掉之后每个分类的说明都能整句显示完。
  String get _portraitHint {
    final g = portraitGroups[_portraitTab];
    if (g.isPreset) {
      return '${beautyStyles.length} 档预设，点一下给一套';
    }
    if (!g.isNested) {
      // 按**标题**分支而不是下标：下标是位置，位置会变；标题是身份，
      // 加分类不会串味。没列到的分组一律用它自己那句 hint（数据里带着
      // 「这一格改什么」的说明），不再有 `_ =>` 兜底串味的问题。
      return _portraitGroupWhat(g);
    }
    final tabs = g.subTabs;
    if (tabs.isEmpty) return g.title;
    final i = _portraitSub.clamp(0, tabs.length - 1);
    return '${tabs[i].title} · ${tabs[i].keys.length} 项';
  }

  /// 每个分类「这一格在改什么」的一句话。
  ///
  /// v1.3.24 之前这里是个 `switch (g.title)` 加 `_ =>` 兜底，加分类就串味。
  /// 现在写成一张表 + 键名兜底：表里没有的分组退回「N 项」，至少不会说错。
  String _portraitGroupWhat(PortraitGroup g) => switch (g.title) {
        '皮肤美化' => '只动肤色与质感，不动背景',
        '祛除瑕疵' => '一个个抹掉，互不影响',
        '祛纹' => '把凹陷的阴影提起来',
        '丰盈提拉' => '只改光影，不动轮廓',
        '眼部美化' => '眼形与眼神，走位移场',
        '眉形' => '只搬像素，不改颜色',
        '美妆' => '在皮肤上加颜色',
        '牙齿美化' => '只提白，不改形状',
        '表情管理' => '只动嘴角弧度',
        '背景环境' => '只碰掩码圈定的那一块',
        _ => '${g.keys.length} 项',
      };

  String _moduleHint(_Module m) => switch (m) {
        _Module.presets => '${_visibleFilters().length} 款风格 · 可调强度',
        _Module.light => '曝光 / 影调 / 黑白场',
        _Module.color => '白平衡 · 混色 · 分级',
        _Module.effects => '纹理 / 清晰度 / 颗粒 / 晕影',
        _Module.detail => '锐化与降噪',
        _Module.beauty => _portraitHint,
        _Module.heal => _doc.dabs.isEmpty
            ? '点掉痘印与杂点 · 自动取样'
            : '${_doc.dabs.length} 处修复 · 可逐点撤销',
        _Module.liquify => _doc.warps.isEmpty
            ? '推 / 收 / 放 · 手动画位移场'
            : '${_doc.warps.length} 次推挤 · 不损耗画质',
        _Module.curve => 'RGB 与单通道曲线',
        _Module.crop => '比例 / 旋转 / 翻转',
        _Module.mask => _doc.masks.isEmpty
            ? '线性渐变 · 径向局部调整'
            : '${_doc.masks.length} 个蒙版 · 点卡片看覆盖范围',
        _Module.optics => '色差 / 镜头暗角 / 畸变',
        _Module.calibration => '红 / 绿 / 蓝原色 · 阴影色调',
        _Module.history => '${_record.history.length} 步 · ${_record.versions.length} 个版本',
      };

  Widget _buildPanelBody() {
    switch (_module) {
      case _Module.presets:
        return _buildPresetsBody();
      case _Module.light:
        return _sliderList(AdjustSchema.of(AdjustGroup.light));
      case _Module.effects:
        return _sliderList(AdjustSchema.of(AdjustGroup.effects));
      case _Module.detail:
        return _sliderList(AdjustSchema.of(AdjustGroup.detail));
      case _Module.optics:
        return _opticsBody();
      case _Module.calibration:
        return CalibrationPanel(
          adjustments: _panelAdjustments,
          onChanged: _applyEffective,
          onFeedback: _onFeedback,
          onCommit: () => _commitHistory('校准调整'),
        );
      case _Module.color:
        return _buildColorBody();
      case _Module.curve:
        return _buildCurveBody();
      case _Module.crop:
        return _buildCropBody();
      case _Module.mask:
        return _buildMaskBody();
      case _Module.beauty:
        return _buildBeautyBody();
      case _Module.heal:
        return _buildHealBody();
      case _Module.liquify:
        return _buildLiquifyBody();
      case _Module.history:
        return _buildHistoryBody();
    }
  }

  Widget _sliderList(List<AdjustParam> params, {Set<String> disabled = const {}}) {
    // 间距随高度增长 + 整体垂直居中，规则集中在 [SpreadColumn]：
    // 细节（两项）、白平衡（四项）这些参数少的模块以前挤在面板上半截，
    // 底下一大片空底，正是「明明空间很大控件却挤在一起」的来源。
    //
    // 标签列宽度按**本面板最长的标签**统一算一次，所有行共用：
    // 之前每行按自己的字数收缩，轨道起点就跟着变，值为 0 的拇指各自落在
    // 不同的 x 上（用户一眼就看出来了）。同一面板内必须左端对齐。
    final labelWidth = sliderLabelWidth(params.map((p) => p.label), fontSize: 11);
    // 数值列同样按本面板最长数字串实测一次：曝光这类保留两位小数的行
    // 不会再折行，各行轨道右端也保持同一条竖线。
    final valueWidth = sliderValueWidth(
      params.map((p) => (min: p.min, max: p.max, decimals: p.decimals)),
    );
    return SpreadColumn(
      children: [
        for (final p in params)
          _slider(p,
              labelWidth: labelWidth,
              labelFontSize: 11,
              valueWidth: valueWidth,
              enabled: !disabled.contains(p.key)),
      ],
    );
  }

  /// 人像面板：状态行 → 选中项滑杆 → 项行（圆形图标）。
  ///
  /// **v1.3.24 的结构改成「项行 + 一根滑杆」。** 之前是「当前分类的滑杆
  /// 全列」：皮肤五项还好，面部重塑一层二十四项，一屏摆不下，滑着找滑杆
  /// 的过程里人记不住哪根是哪根；而分类再多几格之后，每一格都短了，
  /// 「一屏滑杆」那种排法更显得空。
  ///
  /// 新结构照像素蛋糕：**上面一根滑杆（给选中的那一项），下面一行圆形
  /// 图标（可以横滑）**。图标行是让人「扫」的——二十四个两字词排成一行，
  /// 一眼能找到目标；滑杆只出现一根，轨道宽、行程长，拖起来准。
  ///
  /// 顺序是「滑杆在上、图标在下」，与像素蛋糕一致：手指落在屏幕下半部
  /// 时，最下面是图标（要频繁点），上面才是要拖的轨道。
  Widget _buildBeautyBody() {
    final group = portraitGroups[_portraitTab];
    // 人像预设不列参数：它给的是四档「一次性」的配方。
    if (group.isPreset) {
      return Column(
        children: [
          // 预设格是单独一条返回路径，状态行的判据要跟主路径一致：
          // 漏了这里就会出现「头上有『已识别』徽章、下面又铺一整行
          // 相同的话」——真机上就是这么看到的。
          if (_portraitStatusRowShown) _faceStatusRow(),
          _beautyStyleRow(),
          Expanded(child: _presetHint(group)),
        ],
      );
    }
    final params = portraitParams(_portraitTab, sub: _portraitSub);
    final disabled = _portraitDisabledKeys;
    final selected = _portraitSelected(params);
    return Column(
      children: [
        // 状态行跟着**依赖什么**走，不跟着「是不是二级分类」走：
        // 身形靠骨骼点、面部靠 478 点、背景靠分割，说的不是一件事。
        //
        // 人脸这一条在「识别成功且不忙」时**不占行**：那一整行（标题 +
        // 「眼距 30.5% 短边 · 脸型与五官全部可用」+ 重新识别按钮）几乎
        // 每格都是同一句话，切十个分类就重复十遍，白白吃掉 68dp 的
        // 预览区高度。这时状态收进面板头的小徽章（见 [_faceBadge]）。
        // 只有「没识别到 / 正在识别 / 手点拾取中」才铺开讲原因——那正是
        // 用户需要看说明和按钮的时候。
        if (_portraitStatusRowShown) ...[
          if (_portraitTab == _portraitBodyTab)
            _bodyStatusRow()
          else if (group.title == '背景环境')
            _segStatusRow()
          else
            _faceStatusRow(),
        ],
        if (group.isNested) _portraitSubTabs(),
        // 眉形四档只在「眉妆」那一页出现，**不是每个二级页都挂**。
        //
        // 它写的是 browTint / browArch / browWeight / browTone 四个**妆面**
        // 参数（补浓、眉峰、线宽、冷暖），所以归美妆没错；但 v1.3.32 之前
        // 的判据是「这一格是不是美妆」，于是切到眼影、眼线、口红时，顶上
        // 那四颗「原眉 平眉 挑眉 柳叶」照样常驻——当前页在改眼睛，眼睛
        // 上方却一直挂着四个眉毛选项，看着像这一页也在改眉。
        //
        // 判据用**数据**（[showsBrowShapeRow]），不用二级下标：下标是位置，
        // 加一个二级页就错位，而且不报错。
        if (showsBrowShapeRow(group, _portraitSub)) _browShapeRow(),
        // 肤色四档：只在「皮肤美化」这一格。
        //
        // 为什么不是每格都挂：这四颗写的是 skinWhiten / skinWarm /
        // skinEven / skinGloss 四个键，它们只属于皮肤美化——挂到祛纹、
        // 面部重塑那一格上，用户会以为点「粉白」能改脸型。
        //
        // 判据用 [showsSkinToneRow]（看这一格的键），不看分类标题：
        // 标题是给人看的文案，改文案不该悄悄改掉行为（眉形四档那次
        // 常驻就是因为判据写成了标题）。
        if (showsSkinToneRow(group)) _skinToneRow(),
        // 天色四档：只在「背景环境 · 天空」这一页。判据与高度共用
        // [showsSkyToneRow]，避免「留了 38dp 却没画」或反之。
        if (showsSkyToneRow(
            portraitParams(_portraitTab, sub: _portraitSub)
                .map((p) => p.key))) _skyToneRow(),
        // 双眼不对称提示：只在眼部美化、且差异超过 6% 时出现。
        //
        // 「一只眼大一只眼小，怎么调成一样大」是真人会问的问题，而共用一个
        // 滑杆时**没有答案**。所以检测出差异就给一个一键入口，比让用户
        // 自己在「左/右」之间反复猜要好。
        if (group.title == '眼部美化') _eyeAsymmetryRow(),
        const SizedBox(height: 6),
        // 滑杆在上：只有选中项那一根，标签列宽度按**整组**算，切换项时
        // 轨道起点不跟着跳（每行各算一次会让拇指左右横移一格）。
        //
        // **不要包 `Expanded`**：弹性子项拿走「剩下的高度」，剩下的比自己
        // 需要的小时 Column 就溢出，滑杆会画到提示行与项行上面——真机上
        // 看到的是「提示文字压在滑杆中间」。这里按自然高度排，多出来的
        // 空间给下面的 `Spacer`，提示行与项行照样贴底。
        _portraitItemSlider(params, selected, disabled),
        const Spacer(),
        if (_portraitItemHint(selected, disabled) != null)
          _portraitHintLine(_portraitItemHint(selected, disabled)!),
        _portraitItemRow(params, selected, disabled),
        const SizedBox(height: 6),
      ],
    );
  }

  /// 项行里选中哪一项。
  ///
  /// 优先用 [_portraitItem]，但**必须落在当前这一组的键里**：换分类之后
  /// 上一个分类的键还在（比如从「眼部美化」切到「牙齿美化」），直接沿用
  /// 会让滑杆显示成别的项的标签。
  ///
  /// 没有选中项时选**第一个非默认值的项**，其次第一项。选非默认值的理由：
  /// 用户点了「奶油肌」或手动调过某一项，再进这一格时应该直接看到他刚改
  /// 的那一项，而不是永远停在第一项。
  AdjustParam? _portraitSelected(List<AdjustParam> params) {
    if (params.isEmpty) return null;
    for (final p in params) {
      if (p.key == _portraitItem) return p;
    }
    for (final p in params) {
      if (_portraitTouched(p)) return p;
    }
    return params.first;
  }

  /// 这一项有没有被动过——**含只调了单侧**的情形。
  ///
  /// 只读基础值会漏掉「只调了左眼」：那时基础值仍是 0，项行不亮、也不
  /// 会被选为默认项，用户切回来就找不到自己刚改的那一项了。
  bool _portraitTouched(AdjustParam p) {
    final adj = _panelAdjustments;
    if (portraitItemTouched(p.key, adj.get(p.key), p.def)) return true;
    if (!FaceWarpGeometry.uiSidedKeys.contains(p.key)) return false;
    for (final s in const ['L', 'R']) {
      if (adj.get('${p.key}.$s').abs() > 1e-6) return true;
    }
    return false;
  }

  /// 选中项的单根滑杆。项被置灰时仍然显示（并说明原因），不是藏起来——
  /// 藏起来之后用户会以为「这一格没有这个功能」。
  Widget _portraitItemSlider(
      List<AdjustParam> params, AdjustParam? p, Set<String> disabled) {
    if (p == null) return const SizedBox.shrink();
    final labelWidth = sliderLabelWidth(params.map((e) => e.label), fontSize: 11);
    final valueWidth = sliderValueWidth(
      params.map((e) => (min: e.min, max: e.max, decimals: e.decimals)),
    );
    // 只有眼睛九项与眉形五项有「左右」这个语义。脸宽、鼻子给个左右开关
    // 只会让人以为能单侧调——拖了没反应比没有更糟。
    final sided = FaceWarpGeometry.uiSidedKeys.contains(p.key);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sided) _portraitSideRow(p),
        _slider(p,
            labelWidth: labelWidth,
            labelFontSize: 11,
            valueWidth: valueWidth,
            enabled: !disabled.contains(p.key),
            bindKey: sided && _portraitSide != 0
                ? _sideSlotOf(p.key, _portraitSide)
                : null,
            // 双侧模式下拖动 = 想两边一起变，顺手把单侧覆盖清掉，
            // 否则基础值被挡住、画面一动不动。
            clearSides: sided && _portraitSide == 0),
      ],
    );
  }

  /// 「双侧 / 左 / 右」三态。
  ///
  /// 选了单侧之后，滑杆读写的是 `<key>.L` / `<key>.R` 这个独立槽位，所以
  /// 左眼拖到 80 时右眼一格都不动——这正是「一只眼大一只眼小，调成一样
  /// 大」需要的操作。
  Widget _portraitSideRow(AdjustParam p) {
    return _presetRow(
      icon: Icons.compare_arrows,
      label: '作用',
      chips: [
        for (final (side, title) in const [(0, '双侧'), (-1, '左'), (1, '右')])
          _presetChip(
            title: title,
            selected: _portraitSide == side,
            onTap: () => _setPortraitSide(side, p),
          ),
      ],
    );
  }

  /// 切换作用侧。
  ///
  /// 进单侧时若目标槽还是空的，**先把当前有效值抄过去**：从「双侧 60」
  /// 切到「左」，滑杆应该停在 60（屏幕上就是这个效果），而不是跳到 0
  /// 让用户以为左眼被清零了。
  void _setPortraitSide(int side, AdjustParam p) {
    if (side != 0) {
      final slot = _sideSlotOf(p.key, side);
      if (_panelAdjustments.get(slot).abs() < 0.002) {
        final v = _panelAdjustments.get(p.key);
        if (v.abs() >= 0.002) _setParam(slot, v);
      }
    }
    setState(() => _portraitSide = side);
  }

  /// 选中项的说明：置灰时给原因，否则给 hint（很多项没有 hint 就不占行）。
  String? _portraitItemHint(AdjustParam? p, Set<String> disabled) {
    if (p == null) return null;
    if (disabled.contains(p.key)) {
      // 祛瑕三项单独给原因：「没检测到瑕疵」和「没定位到人脸」是两件
      // 完全不同的事，共用一句「先定位人脸」会让人对着有脸的照片发呆。
      if (p.key == 'blemishVein') {
        return '没找到红血丝 · 面颊与鼻翼的细纹都还正常';
      }
      if (p.key == 'blemishTape') {
        return '没找到双眼皮贴 · 上眼皮没有那条胶带反光';
      }
      if (_blemishKeys.contains(p.key) && _blemishSpots.isEmpty) {
        return '没检测到明显瑕疵（痘 / 斑 / 油光）· 皮肤本来就干净';
      }
      // 美妆四页缺地标时，说**这一项**要哪种点。整页判会串味：唇颊页
      // 同时有口红（唇点）与卧蚕（眼点），整页判「眼睛」之后，拖腮红
      // 的人读到的是「需要眼睛地标」，跟手上这根滑杆对不上。
      if (portraitGroups[_portraitTab].title == '美妆') {
        return _landmarkReasonFor(p.key);
      }
      return _disabledReason;
    }
    // 线状两项**不报数字**：一条血丝会被拆成十几个采样点写进文档，
    // 直接拿点数说「已找到 240 段红血丝」是把「点」当「段」——用户数一
    // 数脸上只有七八条，就会开始怀疑这个数字是编的。
    if (p.key == 'blemishVein') {
      return '已找到红血丝痕迹 · ${p.hint}';
    }
    if (p.key == 'blemishTape') {
      return '已找到胶带反光 · ${p.hint}';
    }
    if (p.key == 'redEye') {
      return '${p.hint} · 靠巩膜位置与 R/G 判据，不依赖检测结果';
    }
    if (_blemishKeys.contains(p.key)) {
      return '已找到 ${_blemishSpots.length} 处瑕疵 · ${p.hint}';
    }
    // 「双侧」时若某一侧另有覆盖值，明说一句：否则用户把「双侧」从 8 拉到
    // 40，发现右眼纹丝不动，只会觉得这个滑杆坏了——其实是右眼被单侧值
    // 挡住了（这是分侧存储的必然结果，只能讲清楚，不能靠隐藏解决）。
    if (_portraitSide == 0 && FaceWarpGeometry.uiSidedKeys.contains(p.key)) {
      // 「有覆盖」= 槽位里是**非零值**，不是「跟基础值不同」。按后者判，
      // 基础值 8、两侧都是 0 时会误报「两侧都已单独设定（0 / 0）」。
      final overrides = <String, double>{
        for (final side in const ['L', 'R'])
          if (_panelAdjustments.get('${p.key}.$side').abs() >= 0.002)
            side: _panelAdjustments.get('${p.key}.$side'),
      };
      if (overrides.length == 2) {
        return '两侧都已单独设定（${overrides.values.map((v) => v.round()).join(' / ')}）'
            '· 此滑杆暂时不生效';
      }
      if (overrides.length == 1) {
        final e = overrides.entries.first;
        final which = e.key == 'L' ? '左' : '右';
        final other = e.key == 'L' ? '右' : '左';
        return '$which侧另设 ${e.value.round()} · $other侧仍听这一根';
      }
    }
    return p.hint;
  }

  /// 项行：一行圆形图标 + 两三个字的项名，可横滑。
  ///
  /// 三种状态各有含义，而且**都要能看出来**：
  /// - 选中：实心高光圆 + 反色图标；
  /// - 改过（值偏离默认）：图标用高光色（未选中时也亮着）——这样用户扫
  ///   一眼就知道这一格里哪几项被动过，不必一项项点开看；
  /// - 置灰：图标与文字降到提示色，点了不响应（置灰的项点了没反应比
  ///   「点了没效果」更容易理解）。
  Widget _portraitItemRow(
      List<AdjustParam> params, AdjustParam? selected, Set<String> disabled) {
    final bg = _kPanel;
    final ink = appTheme.inkOn(bg);
    final adj = _panelAdjustments;
    // 格宽按**整格数**均分，不写死。
    //
    // 写死 58dp 时，360dp 宽的行只放得下 6.2 格：第 7 个图标连着下面两个
    // 字被切掉一半（真机上「美…」「祛红…」就是这么来的），看起来像渲染
    // 坏了，而不像「还能往右滑」。改成先按最小格宽算出能放几整格，再让
    // 格宽均分整行——初始状态永远是若干完整的圆，一眼就知道还有没有下一页
    // （露出的半个圆边正是「可横滑」的提示，但文字不再被切）。
    //
    // 最小格宽跟字号一起放大：系统字号 1.35 倍时两字项名会顶到格边，
    // 不跟着放大就得靠省略号，五个字的项名会变成「眼睑…」。
    final scale = MediaQuery.textScalerOf(context).scale(1.0);
    return LayoutBuilder(builder: (context, box) {
      final fit = (box.maxWidth / (54.0 * scale)).floor().clamp(4, 9);
      final cell = box.maxWidth / fit;
      return SizedBox(
        // 62：圆 34 + 间隙 4 + 两字标签 12.6 + 上内边距 5 ≈ 56，留 6 的呼吸。
        // 不能给到 64——面板高度是按内容算的（见 [_portraitPanelHeight]），
        // 多出来的 2dp 会一像素一像素地往外顶，debug 包直接画出溢出条。
        height: 62 * scale,
        child: ListView.builder(
          // 项行也是横向列表，同样会「一点就回到最左边」：面板收起时整个面板
          // 连元素一起被移除，展开时重新建一条，滚动位置归零。用户滑到「大眼」
          // 想对比一下原图，回来又得重滑一次。
          //
          // 存储桶按**分类 + 二级**分开：每个分类记自己的位置，切回去还是
          // 原来那一屏（不同分类的项数不同，共用一个桶会让短分类落在一个
          // 空位的偏移上）。
          key: PageStorageKey<String>(
              'camimg.portraitItems.$_portraitTab.$_portraitSub'),
          scrollDirection: Axis.horizontal,
          // itemExtent 而不是让每个 item 自己宽：格宽来自上面的均分，
          // 每个 item 都用同一份，滚动时不会忽然换个宽。
          itemExtent: cell,
          padding: EdgeInsets.zero,
          itemCount: params.length,
          itemBuilder: (context, i) {
            final p = params[i];
            final on = selected != null && selected.key == p.key;
            final off = disabled.contains(p.key);
            final touched = _portraitTouched(p) && !off;
            // **图标和文字要分两个前景色：它们的底色不一样。**
            // - 图标压在圆里（选中时圆是实心高光），要 `inkOn(highlight)`；
            // - 文字压在面板底上，选中时要用高光本身（青色字压在深底上）。
            //
            // 两者共用一个 fg 会二选一地看不见：共色取深墨 → 圆里能看见、
            // 文字压在深底上看不见（真机上「磨皮」两个字直接消失）；共色取
            // 青色 → 文字能看见、圆里的图标消失（上一版的纯青色圆）。
            final iconFg = off
                ? ink.faint
                : on
                    ? appTheme.inkOn(appTheme.highlight).text
                    : touched
                        ? readableOn(appTheme.highlight, bg, min: 3.0)
                        : ink.subtext;
            final textFg = off
                ? ink.faint
                : on || touched
                    ? readableOn(appTheme.highlight, bg, min: 4.5)
                    : ink.subtext;
            return GestureDetector(
              onTap: off
                  ? null
                  : () {
                      setState(() {
                        _portraitItem = p.key;
                        // 换项就回到双侧：在「大眼」上选了左眼，点「眼高」
                        // 却还是单侧，会让人以为眼高也分左右而拖不出效果。
                        _portraitSide = 0;
                      });
                      _onFeedback(
                          '${p.label} ${_formatValue(p, adj.get(p.key))}');
                    },
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: EdgeInsets.only(top: 5 * scale),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      // 圆与字号一起放大：只放大文字会让两字项名顶到圆边上，
                      // 视觉上像圆变小了。
                      width: 34 * scale,
                      height: 34 * scale,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: on
                            ? appTheme.highlight
                            : touched
                                ? appTheme.highlight.withValues(alpha: 0.14)
                                : Colors.transparent,
                        border: Border.all(
                          color: on
                              ? appTheme.highlight
                              : touched
                                  ? appTheme.highlight.withValues(alpha: 0.55)
                                  : appTheme.line,
                          width: 0.9,
                        ),
                      ),
                      child: Icon(portraitItemIcon(p.key),
                          size: 17 * scale, color: iconFg),
                    ),
                    SizedBox(height: 4 * scale),
                    // 文字宽度跟着格宽走（旧版写死 52，格宽一变就被切）。
                    // 留 10 的内缩，项名最长五个字（「双眼皮贴」四个），
                    // 超出省略而不是折行——折行会把整行撑高、把滑杆挤出去。
                    SizedBox(
                      width: cell - 10 * scale,
                      child: Text(
                        p.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: textFg,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w400,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    });
  }

  /// 项行上方那行小字：说明选中项在做什么，或者为什么它是灰的。
  ///
  /// **定高**。这行夹在滑杆与项行之间，文案一换行（祛除瑕疵那句「已找到
  /// 216 处瑕疵 · 压淡褐色斑点与色素沉淀，保留皮肤颗粒」在 360dp 宽下是
  /// 两行）就把项行往下推，整个面板高度跟着跳——切项时肉眼可见地抖一下。
  /// 钉成两行高 + 省略号之后，切任何项面板都不动。
  Widget _portraitHintLine(String text) => SizedBox(
        height: MediaQuery.textScalerOf(context).scale(31),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 2),
          child: HintLine(
            icon: Icons.info_outline,
            text: text,
            maxLines: 2,
            color: appTheme.inkOn(_kPanel).faint,
          ),
        ),
      );

  /// 人像预设格里的说明。四档是「动作」不是「状态」，点完还能自己改，
  /// 所以这里不讲「当前是哪档」，只讲这四档分别改什么。
  ///
  /// **必须可滚**：360dp + 系统字号 1.35 倍时四颗胶囊会换成两行
  /// （AdaptiveChipRow 的兜底），四行说明就被挤出面板——真机上看到的
  /// 是最后一行「写真」被切成半截。固定高度 + 滚动比「把面板撑高」
  /// 稳：撑高只能救一个确定的字号。
  Widget _presetHint(PortraitGroup group) {
    final bg = _kPanel;
    final ink = appTheme.inkOn(bg);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final s in beautyStyles)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '${s.title} · ${s.tip}',
                style: TextStyle(fontSize: 11, color: ink.subtext, height: 1.35),
              ),
            ),
        ],
      ),
    );
  }

  /// 缺地标时，说**这一项**要的是哪种点。
  ///
  /// 按整页算不行：唇颊那页同时有口红（要唇点）与卧蚕（要眼点），整页判
  /// 出来是「眼睛」，于是用户拖腮红时读到的是「需要先识别人脸与眼睛地标」，
  /// 完全对不上手上这一根滑杆。
  String _landmarkReasonFor(String key) {
    if (key.startsWith('brow')) return '需要先识别人脸与眉毛地标';
    if (key.startsWith('eye') ||
        key.startsWith('lash') ||
        key.startsWith('contact') ||
        key == 'aegyoSal') {
      return '需要先识别人脸与眼睛地标';
    }
    if (key.startsWith('lip') || key == 'blush') {
      return '需要先识别人脸与嘴唇地标';
    }
    return '需要先识别人脸地标';
  }

  /// 置灰原因。三种依赖各有各的说法，混成一句「不可用」等于没说。
  String get _disabledReason {
    final group = portraitGroups[_portraitTab];
    if (group.usesBodyGroups) {
      return _effectiveBody == null || !_effectiveBody!.isValid
          ? '没找到人体轮廓：站在画面里、拍全身或半身（别只拍到腰）'
          : '这一项要拍到腿';
    }
    if (group.title == '背景环境') return '需要先完成语义分割（进编辑器时自动跑）';
    if (group.title == '美妆') return '需要先识别人脸地标';
    final ff = _effectiveFeatures;
    if (ff == null || !ff.isValid) return '需要 478 点地标：这一项走位移场，没有地标算不出来';
    return '这一项当前不可用';
  }

  /// 「身体塑形」在 [portraitGroups] 里的下标。
  ///
  /// 用 [portraitBodyTab]（按 `usesBodyGroups` 找），不再按标题找：
  /// 标题是文案，改文案不该悄悄改掉行为。
  int get _portraitBodyTab => portraitBodyTab;

  /// 当前分类里要置灰的参数。
  ///
  /// 三档失败，都置灰而**不是**「照算」——锚点错了还硬拉，出来的是
  /// 一张被拉歪的脸或一个被压扁的人：
  /// - 没有 478 点地标 → 位移场那十一项灰（瘦脸 / 大眼还有解析式降级，
  ///   仍可用）；眉妆四项也灰（色带是沿眉头 / 眉峰 / 眉尾画的）。
  /// - 没识别到人脸 → 整个五官类灰。
  /// - 没有人体锚点 → 身体塑形 16 项全灰；有锚点但没拍到腿 → 腿类灰。
  ///
  /// v1.3.24 之前这里按分类标题逐条 if（`== '皮肤'`、`== '妆容'`…），
  /// 分类一改名就整段失效、而且不报错。现在改成**按依赖算**：先取这一组
  /// 的全部键，再按「人脸」「地标」「掩码」「人体」四种依赖去筛。
  Set<String> get _portraitDisabledKeys {
    final group = portraitGroups[_portraitTab];
    // 身形：没有人体锚点全灰；有锚点但没拍到腿，腿类灰。
    if (group.usesBodyGroups) {
      final anchor = _effectiveBody;
      final hasAnchor = anchor != null && anchor.isValid;
      final hasLegs = anchor?.hasLegs ?? false;
      return {
        for (final g in bodyGroups)
          for (final k in g.keys)
            if (!bodyKeyEnabled(k, hasAnchor: hasAnchor, hasLegs: hasLegs)) k,
      };
    }
    final keys = group.isNested
        ? {for (final t in group.subTabs) ...t.keys}
        : group.keys.toSet();
    // 人像预设不列参数，没有可灰的东西。
    if (group.isPreset) return const <String>{};
    // 背景：三项全靠语义分割。没有掩码时它们不是「效果弱」而是
    // 「整幅画面被糊 / 被磨」——比不做更糟，所以直接置灰。
    if (group.title == '背景环境') {
      if (_segImage != null) return const <String>{};
      // 天空三项**不依赖人物掩码**：着色器里它们写在 `uSegOn` 分支之外，
      // 靠颜色（蓝 / 高亮低饱和）与高度自己找天，人物掩码只用来「别盖到
      // 人」。所以没有分割时它们照样能用——而一张没有人物的风景照正是
      // 换天空最常用的素材，把它一起置灰等于把这个功能锁掉了。
      //
      // 其余项（虚化 / 换背景 / 头发 / 衣物）确实整幅依赖掩码：没有掩码
      // 时不是「效果弱」而是「整幅被糊」，比不做更糟。
      return keys.difference(skyToneKeys);
    }
    // 皮肤美化：整片处理，没有锚点也能跑。
    if (group.title == '皮肤美化') return const <String>{};

    final hasFace = _effectiveFace?.isValid ?? false;
    final ff = _effectiveFeatures;
    final hasGeo = ff != null && ff.isValid;
    // 需要「地标」而不只是「人脸框」的键：位移场那十一项 + 眉妆四项。
    final needGeo = {...portraitFieldOnlyKeys, ...browShapeKeys};
    // 三项祛瑕没有检测结果时不是「效果弱」而是**什么都不发生**——
    // 一张干净的皮肤上本来就没有痘可祛。置灰并说明原因，比让用户拖了
    // 半天以为按钮坏了要好。
    final noSpots = _blemishSpots.isEmpty;
    // 线状两项还要再细一层：有痘但没找到血丝时，它们同样空转。
    final noVein = !_blemishSpots.any((s) => s.channel == _veinChannel);
    final noTape = !_blemishSpots.any((s) => s.channel == _tapeChannel);
    return {
      // 肤色是颜色处理，脸框都不需要。
      if (!hasFace) ...keys.difference(const {'skinWarm'}),
      if (!hasGeo) ...keys.intersection(needGeo),
      if (noSpots) ...keys.intersection(_blemishKeys),
      if (noVein) 'blemishVein',
      if (noTape) 'blemishTape',
    };
  }

  /// 皮肤层顶部的四档「一键风格」。
  ///
  /// 四颗胶囊是**动作**不是状态：点一次算一次，没有「当前选中哪档」。
  /// 不做态高亮是刻意的——用户点完「精致」再手动把磨皮往下推，那张脸就
  /// 不再是「精致」了，硬留一个高亮等于骗人。判断「现在是不是某一档」需要
  /// 逐键比对，还得管「别的档的键是否残留」，错一次就会显示成另一档。
  Widget _beautyStyleRow() => _presetRow(
        icon: Icons.auto_awesome,
        label: '风格',
        chips: [
          for (final s in beautyStyles)
            _presetChip(
              title: s.title,
              icon: s.icon,
              onTap: () => _applyBeautyStyle(s),
            ),
        ],
      );

  /// 两只眼的开度差：正 = 画面左侧那只更大。
  ///
  /// 开度 = 上下睑距离 ÷ 内外眼角距离。用**比值**而不是绝对像素：脸离
  /// 镜头远、脸偏一侧时两个量同时缩小，比值不变；只用高度的话，歪一点
  /// 头就会判出 20% 的假差异。
  ///
  /// 拿不到地标时返回 null（手点定位只有中心与眼距，量不出开合）。
  double? _eyeAsymmetry() {
    final f = _effectiveFeatures;
    if (f == null || !f.isValid) return null;
    final l = FaceWarpGeometry.eyeOpenness(
        f.lidTopLeft, f.lidBottomLeft, f.eyeInnerLeft, f.eyeOuterLeft);
    final r = FaceWarpGeometry.eyeOpenness(
        f.lidTopRight, f.lidBottomRight, f.eyeInnerRight, f.eyeOuterRight);
    // 已写入的「大眼」必须算进来：提示行说的是「现在看上去还差多少」。
    // 只按地标算的话，点完「一键拉平」数字一格不动——真机上右眼写入 50、
    // 顶部仍写着 21%，用户会以为没生效，再点一次又叠一遍。
    final eff = _panelAdjustments;
    return FaceWarpGeometry.openAsymmetry(
      l,
      r,
      FaceWarpGeometry.sideValueOf(eff.get, 'bigEyes', -1.0),
      FaceWarpGeometry.sideValueOf(eff.get, 'bigEyes', 1.0),
    );
  }

  /// 差异超过这个比例才提示。低于 6% 属于正常不对称——几乎没有人两只
  /// 眼的开度完全一样，一律提示会把真正的差异淹掉。
  static const double _eyeAsymmetryThreshold = 0.06;

  Widget _eyeAsymmetryRow() {
    final diff = _eyeAsymmetry();
    if (diff == null || diff.abs() < _eyeAsymmetryThreshold) {
      return const SizedBox.shrink();
    }
    // diff > 0 表示画面左侧那只开度更大，要放大的是**右侧**。
    final bigger = diff > 0 ? '左' : '右';
    final smaller = diff > 0 ? '右' : '左';
    final pct = (diff.abs() * 100).round();
    return _presetRow(
      icon: Icons.visibility_outlined,
      label: '$bigger眼比$smaller眼大 $pct%',
      chips: [
        _presetChip(
          title: '一键拉平',
          onTap: () => _evenEyes(diff),
        ),
      ],
    );
  }

  /// 把较小的那只眼放大到接近另一只。
  ///
  /// 换算：大眼是「采样朝瞳孔收」，值为 v 时内容放大 1/(1 - v/100×0.34)。
  /// 要放大成 1+d 倍，就需要 v = (d/(1+d)) / 0.34 × 100。
  /// 只写**较小那一侧**的单侧覆盖键，另一侧一格不动。
  void _evenEyes(double diff) {
    final amount = FaceWarpGeometry.evenEyesAmount(diff).roundToDouble();
    if (amount <= 0) return;
    // diff > 0 → 左侧更大 → 放大右侧。
    final key = diff > 0 ? 'bigEyes.R' : 'bigEyes.L';
    _setParam(key, amount);
    _onFeedback('${diff > 0 ? '右' : '左'}眼已放大 $amount · 另一只没动');
  }

  /// 眉妆页顶部的四种走向。
  ///
  /// 标签叫「妆感」不叫「眉形」：底栏已经有一格叫「眉形」，那里是五根
  /// **几何**滑杆（搬像素）；这四颗改的是眉影浓度、眉峰浓淡、线宽与冷暖，
  /// 是**妆面**。两个都叫「眉形」时，用户在眉妆页点了「挑眉」再进「眉形」
  /// 格，会以为刚才那次点击应该动那里的滑杆——它一个数都不会动。
  ///
  /// 四颗胶囊只在这一页出现（[showsBrowShapeRow]），所以不必再靠文案
  /// 解释「这两个眉形不是一回事」。
  ///
  /// 胶囊里不放图标：四个词本身已经够短，图标只会把它们挤到换行。
  ///
  /// 亮着的那一颗是「现在正好是这一档」——按值算，不记「上次点了谁」。
  /// 不亮也有明确含义：用户手动改过其中一根滑杆，或者刚复位。
  Widget _browShapeRow() {
    final eff = _panelAdjustments;
    return _presetRow(
      icon: Icons.horizontal_rule,
      label: '妆感',
      chips: [
        for (final s in browShapes)
          _presetChip(
            title: s.title,
            selected: browShapeMatches(s, eff.get),
            onTap: () => _applyBrowShape(s),
          ),
      ],
    );
  }

  /// 皮肤美化页顶部的四种肤色。
  ///
  /// 标签叫「肤色」而不是「色温」：底栏这一格里已经有一根「色温」滑杆，
  /// 而这四颗改的是**四个键**（美白 + 冷暖 + 平整 + 光泽），不是把那一根
  /// 推到别处。叫「色温」会让用户点完再去拉那根滑杆，发现它只动了三分之一。
  ///
  /// 四颗只在这一页出现（[showsSkinToneRow]），所以不必靠文案解释重叠。
  ///
  /// 亮着的那一颗是「现在正好是这一档」——按值算，不记「上次点了谁」。
  Widget _skinToneRow() {
    final eff = _panelAdjustments;
    return _presetRow(
      icon: Icons.face_retouching_natural,
      label: '肤色',
      chips: [
        for (final s in skinTones)
          _presetChip(
            title: s.title,
            selected: skinToneMatches(s, eff.get),
            onTap: () => _applySkinTone(s),
          ),
      ],
    );
  }

  /// 背景环境 · 天空页顶部的四种天色。
  ///
  /// 标签叫「天色」而不是「天空」：底栏这一页本身就叫天空，而这一行改的
  /// 是**三个键**（色调 + 强度 + 浓度），不是把「换天空」那根推到别处。
  ///
  /// 四颗只在这一页出现（[showsSkyToneRow]），所以不必靠文案解释重叠。
  Widget _skyToneRow() {
    final eff = _panelAdjustments;
    return _presetRow(
      icon: Icons.cloud_queue,
      label: '天色',
      chips: [
        for (final s in skyTones)
          _presetChip(
            title: s.title,
            selected: skyToneMatches(s, eff.get),
            onTap: () => _applySkyTone(s),
          ),
      ],
    );
  }

  /// 一行「预设胶囊」：左边一个图标 + 说明词，右边若干颗胶囊。
  ///
  /// 用 [AdaptiveChipRow]（Wrap 兜底）而不是 `spaceEvenly` 的 `Row`：
  /// 四颗两字胶囊 + 一个图标在 360dp 上就只剩几 dp 余量，系统字号调大一档
  /// 就会把最后一颗画出屏幕——那一档等于没有入口，而且不报任何错。
  Widget _presetRow({
    required IconData icon,
    required String label,
    required List<Widget> chips,
  }) {
    final bg = _kPanel;
    final ink = appTheme.inkOn(bg).subtext;
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Row(
        children: [
          Icon(icon, size: 12, color: ink),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 11, color: ink)),
          const SizedBox(width: 4),
          Expanded(
            child: AdaptiveChipRow(spacing: 5, runSpacing: 6, chips: chips),
          ),
        ],
      ),
    );
  }

  /// 一颗预设胶囊。[icon] 为 null 时不画图标（眉形那四颗）。
  ///
  /// [selected] 是「现在就是这一档」。它必须由**当前参数值**算出来，不能记
  /// 「上次点了谁」：用户推一根滑杆之后形状就不成立了，胶囊还亮着就是在
  /// 骗人。配色走 [AppTheme.selectedColors]——浅底主题铺实心高光、深底主题
  /// 用淡底高光色字，两种底上都读得清，不用在这里再判断一次明暗。
  Widget _presetChip({
    required String title,
    required VoidCallback onTap,
    IconData? icon,
    bool selected = false,
  }) {
    final sel = appTheme.selectedColors;
    final color =
        selected ? appTheme.selectedInk.text : appTheme.inkOn(_kPanel).subtext;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        // 横向内缩 7（原 9）：四颗三字胶囊在 360dp 上只差几个 dp 就换行，
        // 一换行整个预设格高出一行，四档说明的后两档就被裁掉。
        padding: const EdgeInsets.symmetric(horizontal: 7),
        constraints: const BoxConstraints(minHeight: 30),
        decoration: BoxDecoration(
          color: selected ? sel.fill : appTheme.highlight.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 15),
          border: Border.all(
              color: selected
                  ? sel.border
                  : appTheme.highlight.withValues(alpha: 0.50),
              width: selected ? 1.2 : 0.9),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 12, color: color),
                const SizedBox(width: 4),
              ],
              Text(title,
                  style: TextStyle(
                      fontSize: 11,
                      color: color,
                      fontWeight: selected ? FontWeight.w600 : null)),
            ],
          ),
        ),
      ),
    );
  }

  /// 当前一级分类的二级胶囊。
  ///
  /// 用 [AdaptiveChipRow] 而不是 `spaceEvenly` 的 `Row`：面部已经是六层
  /// （脸型 / 眼睛 / 眉毛 / 鼻子 / 嘴唇 / 气色），六颗胶囊在 411dp 上只剩
  /// 十几 dp 的余量，换成 360dp 的手机或者把系统字号调大一档就会把最后
  /// 一颗「气色」画出屏幕——那一整层滑杆等于没有入口。Wrap 兜住，
  /// 放不下就换行，永远不裁切。
  Widget _portraitSubTabs() {
    final tabs = portraitGroups[_portraitTab].subTabs;
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: AdaptiveChipRow(
        spacing: 5,
        runSpacing: 6,
        chips: [
          for (var i = 0; i < tabs.length; i++)
            _portraitSubChip(tabs[i], i, _kPanel),
        ],
      ),
    );
  }

  /// 二级分类的一颗胶囊。
  ///
  /// [bg] 是它**坐在什么底色上**，用来算对比度；面板里的二级胶囊和
  /// 底栏里的主胶囊共用这一份实现，视觉与可读性规则才不会各写一套。
  Widget _portraitSubChip(PortraitSub sub, int i, Color bg) {
    final selected = _portraitSub == i;
    final color = selected
        ? readableOn(appTheme.highlight, bg, min: 4.5)
        : appTheme.inkOn(bg).subtext;
    return GestureDetector(
      onTap: () {
        if (_portraitSub == i) return;
        // 选中项跟着归零：脸型的「瘦脸」和嘴唇的「瘦脸」不是同一个键，
        // 留着上一个会让滑杆停在一个不属于这一层的项上。
        setState(() {
          _portraitSub = i;
          _portraitItem = null;
          // 作用侧同样归零：上一层选了「左眼」，换一层不该继续停在单侧。
          _portraitSide = 0;
        });
        _onFeedback('${sub.title} · ${sub.keys.length} 项');
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9),
        constraints: const BoxConstraints(minHeight: 30),
        decoration: BoxDecoration(
          color: selected
              ? appTheme.highlight.withValues(alpha: 0.16)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 15),
          border: Border.all(
              color: selected ? appTheme.highlight : Colors.transparent,
              width: 0.9),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(sub.icon, size: 12, color: color),
              const SizedBox(width: 4),
              Text(
                sub.title,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// AI 人脸状态那一行。
  ///
  /// 这里只报告「AI 干得怎么样」，不再摆一个「自动」按钮让用户点——
  /// 打开照片就已经检测过一轮了。唯一的例外是检测失败时的「手动指定」：
  /// 侧脸、遮挡、太小的脸系统检测器确实认不出来，那时给一条小字出路，
  /// 总好过让五官十九项彻底变成死的。
  /// 环境分类的状态行：说清楚「分割图到底有没有拿到」。
  ///
  /// 和面部状态行不是一套话术：那边说的是「定位准不准」，这边说的是
  /// 「有没有按区域生效」。因为这三项拿不到掩码时不是「效果弱一点」，
  /// 而是「整幅画面被糊 / 被磨」——用户必须知道自己是哪一档。
  Widget _segStatusRow() {
    final ok = _segImage != null;
    // 「天空」这一页在没有人物分割时**不是全灰**：换天空靠颜色与高度自己
    // 找天，人物掩码只用来「别盖到人」（见 `_portraitDisabledKeys`）。所以
    // 这一行的说明要跟着变——否则用户读到「三项一起置灰」，而手指底下的
    // 滑杆明明是活的，只会以为界面坏了。
    final skyOnly = !ok &&
        showsSkyToneRow(
            portraitParams(_portraitTab, sub: _portraitSub).map((p) => p.key));
    final title = ok ? '已分出人物区域' : '没有人物分割';
    final sub = ok
        ? '磨皮只吃皮肤 · 背景虚化只吃背景 · 衣服平整只吃衣服'
        : skyOnly
            ? '换天空不依赖掩码：按颜色与高度整幅找天，其余项要一张有人的照片'
            : '需要一张有人的照片 · 三项一起置灰而不是糊整幅';
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          if (ok)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(Icons.check_circle,
                  size: 13, color: _kAccent.withValues(alpha: 0.9)),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ok ? _kText : _kAccent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _kSub, fontSize: 10),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (!ok) _faceButton('重新识别', () => _detectFace(force: true)),
        ],
      ),
    );
  }

  /// 人脸状态能不能收进面板头那颗小徽章。
  ///
  /// 条件是「识别成功 + 没在识别 + 没在手点」。三条之外必须铺开整行：
  /// 没识别到时要讲原因并给「重新识别 / 手动指定」，识别中要给进度，
  /// 手点时要给「点左眼 / 点右眼」和取消——压成徽章等于把唯一的出路藏了。
  bool get _faceBadgeable {
    if (_faceBusy || _facePickStage > 0) return false;
    final f = _effectiveFace;
    return f != null && f.isValid;
  }

  /// 这一格顶部要不要铺开整行状态。
  ///
  /// **面板高度与面板内容必须用同一个判据**。这里抽成一个 getter 而不是在
  /// 两处各写一遍条件：写两遍的下场是「高度按有状态行算、内容却没画」，
  /// 中间平白空出 56dp，或者反过来把项行挤出面板（release 静默裁字）。
  bool get _portraitStatusRowShown {
    if (_portraitTab == _portraitBodyTab) return true;
    if (portraitGroups[_portraitTab].title == '背景环境') return true;
    return !_faceBadgeable;
  }

  /// 面板头右侧那颗状态徽章：「✓ 已识别」。
  ///
  /// 点一下＝重新识别。把人脸状态从「每个分类头顶一整行」改成「一个常驻
  /// 小标记」，是这一轮排版调整里省空间最多的一刀：人像十二个分类，切一
  /// 遍就少重复十一次同一句话。信息没有丢——点开还是那只按钮。
  ///
  /// 只在 [_faceBadgeable] 成立时被调用，所以这里不必再判一次失败态。
  Widget _faceBadge() {
    final color = _kAccent;
    return Semantics(
      button: true,
      label: '已识别人脸，点按重新识别',
      child: Tooltip(
        message: '点按重新识别人脸',
        child: GestureDetector(
          onTap: () => _detectFace(force: true),
          behavior: HitTestBehavior.opaque,
          child: Container(
            height: 21,
            padding: const EdgeInsets.symmetric(horizontal: 7),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle, size: 11, color: color),
                const SizedBox(width: 3),
                Text(
                  '已识别',
                  style: TextStyle(
                      color: color, fontSize: 10, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _faceStatusRow() {
    final face = _effectiveFace;
    final ok = face != null && face.isValid;
    final picking = _facePickStage > 0;
    // 「怎么来的」看锚点自己的标记，不看它在不在文档里。
    //
    // 这里曾经写成 `_doc.face == null`（＝「用的是内存里那份」），于是每次
    // 点「重新识别」把结果写进文档之后，文案反而从「AI 已自动识别」跳成
    // 「手动定位」——检测明明成功了，用户会以为按钮没用。
    final auto = face != null && !face.manual;

    final String title;
    final String sub;
    if (picking) {
      title = _facePickStage == 1 ? '点一下左眼' : '再点一下右眼';
      sub = '点哪只都行，两点决定眼距与朝向';
    } else if (_faceBusy) {
      title = '正在识别人脸…';
      sub = '自动找画面里最大的一张正脸';
    } else if (ok) {
      title = auto ? 'AI 已自动识别人脸' : '人脸已手动定位';
      // 两种锚点要分开说：手点只给「中心 + 眼距」，重塑那十一项
      // 要 478 点算出来的地标才动得了。不说清楚的话，用户手点完发现
      // 「脸型一栏全是灰的」，只会认为功能坏了。
      final ff = _effectiveFeatures;
      final hasGeo = ff != null && ff.isValid;
      sub = hasGeo
          ? '眼距 ${(face.eye * 100).toStringAsFixed(1)}% 短边 · 脸型与五官全部可用'
          : '只认到眼睛位置 · 点「重新识别」解锁脸型与五官';
    } else {
      title = '没识别到正脸';
      sub = '皮肤项照常可用 · 侧脸或遮挡时换个角度';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          if (ok && !picking)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(Icons.check_circle,
                  size: 13, color: _kAccent.withValues(alpha: 0.9)),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ok || picking ? _kText : _kAccent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _kSub, fontSize: 10),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (_faceBusy)
            // 宽度对齐一颗按钮，转圈时状态行不左右跳。
            const SizedBox(
              width: 62,
              height: 26,
              child: Center(
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (picking)
            _faceButton('取消', _cancelPick, active: true)
          else ...[
            if (ok)
              _faceButton('重新识别', () => _detectFace(force: true))
            else ...[
              _faceButton('重新识别', () => _detectFace(force: true)),
              const SizedBox(width: 4),
              // 兜底入口：小字、无边框，检测失败时才有。不是主路径。
              GestureDetector(
                onTap: _startPick,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    '手动指定',
                    style: TextStyle(
                      color: _kSub.withValues(alpha: 0.9),
                      fontSize: 10,
                      decoration: TextDecoration.underline,
                      decorationColor: _kSub.withValues(alpha: 0.5),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  void _startPick() {
    setState(() {
      _facePickStage = 1;
      _facePickFirst = null;
      _portraitMode = true;
      _module = _Module.beauty;
    });
    _onFeedback('在照片上点一下左眼');
  }

  void _cancelPick() {
    setState(() {
      _facePickStage = 0;
      _facePickFirst = null;
    });
  }

  Widget _faceButton(String label, VoidCallback onTap, {bool active = false}) {
    final sel = appTheme.selectedColors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? sel.fill : Colors.transparent,
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 8),
          border: Border.all(
            color: active ? sel.border : _kSub.withValues(alpha: 0.45),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? sel.text : _kText,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  /// 光学面板：滑杆之外再给一个「按镜头估算」的入口。
  ///
  /// 镜头畸变这条滑杆的默认值是 0，用户不知道往哪边推、推多少；用 EXIF 的
  /// 焦距估个起点，对着画面里的直线微调两下就到位了。
  Widget _opticsBody() {
    final params = AdjustSchema.of(AdjustGroup.optics);
    return Column(
      children: [
        _lensSuggestRow(),
        Expanded(child: _sliderList(params)),
      ],
    );
  }

  /// 「按镜头估算畸变」一行：显示镜头名 + 等效焦距 + 建议值，右侧一键套用。
  Widget _lensSuggestRow() {
    final profile = LensProfile.suggest(
      focalMm: _exif.focalLength,
      focal35: _exif.focal35,
    );
    final lens = _exif.lens;
    final eq = _exif.focal35 ??
        (_exif.focalLength != null ? _exif.focalLength!.round() : null);

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  profile == null
                      ? '这张没有焦距信息，畸变只能手动调'
                      : '${lens == null || lens.isEmpty ? "未知镜头" : lens} · '
                          '等效 $eq mm',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _kText, fontSize: 11.5),
                ),
                const SizedBox(height: 2),
                Text(
                  profile == null
                      ? '负值拉直桶形（广角），正值拉直枕形（长焦）'
                      : '${profile.note} · 参考值 ${_signed(profile.distort, 0)}，可再微调',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _kSub, fontSize: 10),
                ),
              ],
            ),
          ),
          if (profile != null) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () {
                final v = profile.distort.clamp(-100.0, 100.0);
                _setParam('lensDistort', v.toDouble());
                _commitHistory('按镜头估算畸变 ${_signed(v, 0)}');
                _onFeedback('镜头畸变 ${_signed(v, 0)}');
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: appTheme.selectedColors.fill,
                  borderRadius:
                      BorderRadius.circular(appTheme.hardEdges ? 2 : 8),
                  border: Border.all(color: appTheme.selectedColors.border),
                ),
                child: Text('套用',
                    style: TextStyle(
                        color: appTheme.selectedColors.text,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _slider(AdjustParam p,
      {double? labelWidth,
      double labelFontSize = 11,
      double? valueWidth,
      bool enabled = true,
      String? bindKey,
      bool clearSides = false}) {
    final adj = _panelAdjustments;
    // [bindKey] 非空时读写的是另一个槽位（单侧覆盖 `<key>.L` / `.R`），
    // 但标签、范围、渐变、复位值全部沿用参数本身——分侧不是另一个参数，
    // 是同一个参数的另一半。
    final k = bindKey ?? p.key;
    return LrSlider(
      label: p.label,
      labelWidth: labelWidth,
      labelFontSize: labelFontSize,
      valueWidth: valueWidth,
      value: adj.get(k),
      min: p.min,
      max: p.max,
      decimals: p.decimals,
      center: p.def,
      resetValue: p.def,
      gradient: p.gradient,
      height: 36,
      enabled: enabled,
      onChanged: (v) => _setParam(k, v, clearSides: clearSides),
      onFeedback: _onFeedback,
      onChangedEnd: () =>
          _commitHistory('${p.label} ${_formatValue(p, _panelAdjustments.get(k))}'),
    );
  }

  String _formatValue(AdjustParam p, double v) {
    final s = v.toStringAsFixed(p.decimals);
    return (v > 0 && p.isBipolar) ? '+$s' : s;
  }

  List<Filter> _visibleFilters() {
    if (_filterGroup == '收藏') {
      if (_favorites.isEmpty) return const <Filter>[];
      return [...BuiltinFilters.all, ..._customFilters]
          .where((f) => _favorites.contains(f.id))
          .toList();
    }
    if (_filterGroup == '我的') return _customFilters;
    if (_filterGroup == '导入') {
      return _customFilters.where((f) => f.group == '导入').toList();
    }
    if (_filterGroup == '全部') {
      return [...BuiltinFilters.all, ..._customFilters];
    }
    return BuiltinFilters.all
        .where((f) => f.group == _filterGroup || f.id == 'none')
        .toList();
  }

  /// 分组栏：收藏 / 我的 / 导入 三个固定在最左侧，其余分组横向滚动。
  Widget _buildGroupBar() {
    return SizedBox(
      // 高度按字号放大：定死 28 时，系统字体放大一档胶囊里的字就被上下切。
      height: MediaQuery.textScalerOf(context).scale(28),
      child: Row(
        children: [
          for (final g in BuiltinFilters.pinnedGroups) ...[
            _groupChip(g, pinned: true),
            SizedBox(width: 5),
          ],
          Container(
            width: 1,
            height: 13,
            margin: const EdgeInsets.only(left: 1, right: 7),
            color: appTheme.line,
          ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              itemCount: BuiltinFilters.scrollGroups.length,
              separatorBuilder: (_, __) => const SizedBox(width: 5),
              itemBuilder: (context, i) =>
                  _groupChip(BuiltinFilters.scrollGroups[i]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _groupChip(String g, {bool pinned = false}) {
    final selected = g == _filterGroup;
    final isFav = g == '收藏';
    final count = isFav ? _favorites.length : 0;
    final sel = appTheme.selectedColors;
    return GestureDetector(
      onTap: () => setState(() => _filterGroup = g),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: pinned ? 8 : 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? sel.fill : appTheme.chip,
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 14),
          border: pinned && !selected
              ? Border.all(color: appTheme.line, width: 0.6)
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isFav) ...[
              Icon(
                count > 0 ? Icons.star : Icons.star_border,
                size: 10.5,
                color: selected
                    ? sel.text
                    : (count > 0 ? appTheme.star : appTheme.subtext),
              ),
              SizedBox(width: 3),
            ],
            Text(
              g,
              style: TextStyle(
                color: selected ? sel.text : appTheme.subtext,
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
            if (count > 0) ...[
              SizedBox(width: 3),
              Text(
                '$count',
                style: TextStyle(
                  color: selected ? sel.text : appTheme.subtext,
                  fontSize: 8.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPresetsBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildGroupBar(),
        const SizedBox(height: 8),
        // 预设列表吃掉中间所有剩余高度：以前只给 130 高、上下用 Spacer
        // 撑开，面板 6/10 屏高时中间会空出三分之二，看起来像没加载完。
        Expanded(child: _buildFilterStrip()),
        const SizedBox(height: 6),
        LrSlider(
          label: '强度',
          value: _doc.strength,
          min: 0,
          max: 100,
          center: 0,
          resetValue: 100,
          height: 38,
          onChanged: (v) => _apply(
              _doc.copyWith(strength: v, lutStrength: v)),
          onFeedback: _onFeedback,
          onChangedEnd: () => _commitHistory('预设强度 ${_doc.strength.round()}'),
        ),
        Text(
          '点选预设 · 点 ★ 收藏 · 长按更多操作 · 双击强度滑块回到 100%',
          style: TextStyle(color: appTheme.faint, fontSize: 9.5),
        ),
      ],
    );
  }

  Widget _buildFilterStrip() {
    final thumb = _thumbImage;
    final lut = _linearLut;
    if (thumb == null || lut == null || _thumbShader == null) {
      return const SizedBox();
    }
    final filters = _visibleFilters();
    if (filters.isEmpty) {
      final text = switch (_filterGroup) {
        '收藏' => '还没有收藏的预设 · 点缩略图右上角 ★ 收藏',
        '我的' => '还没有自建预设 · 点右上角「存为预设」创建',
        '导入' => '还没有导入的预设 · 点右上角文件夹进入「预设与 LUT」导入 .xmp / .cube',
        _ => '这个分组下还没有预设',
      };
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: _kSub, fontSize: 11),
          ),
        ),
      );
    }
    return GridView.builder(
      // 预设从「一条横向长条」改成网格：30 个风格横着一排只能看到 4 个，
      // 面板 6/10 屏高里下面空出三分之二。网格一屏能看到十几个，也把
      // 空掉的地方填上了。
      //
      // 左右 padding 必须是 0：外层面板内容已经统一给了 16（分组标签、
      // 强度滑杆、「点选预设…」说明文字都在那条 16 基准线上），网格再补
      // 12 会让缩略图比标签缩进 12，第一列和「收藏」错开一截。这里只留
      // 上下 2/6，让左右边缘严格落在 16 规范线上。
      padding: const EdgeInsets.fromLTRB(0, 2, 0, 6),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 108,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        // 格子高 = 宽 / 0.8，正方形的缩略图 + 一行名字刚好放得下。
        childAspectRatio: 0.8,
      ),
      itemCount: filters.length,
      itemBuilder: (context, i) {
        final f = filters[i];
        final selected = _doc.filterId == f.id;
        final fav = _favorites.contains(f.id);
        // XMP 预设自带的色调曲线：套用时整组覆盖。没带曲线的预设不动
        // 用户自己手调的曲线，点「原图」则明确清空。
        final nextCurves = f.id == 'none'
            ? CurveSet.linear
            : (f.curves.isDefault ? _doc.curves : f.curves);
        return GestureDetector(
          onTap: () => _apply(
            _doc.copyWith(
              filterId: f.id,
              lutId: f.lutId,
              clearLut: f.lutId == null,
              lutStrength: _doc.strength,
              // 带蒙版的预设（.xmp 导入的）把蒙版一起写进文档。
              // 预设没有蒙版时传 null，等于保持现有蒙版不动。
              masks: f.masks.isEmpty ? null : f.masks,
              curves: nextCurves,
            ),
            historyLabel: '预设：${f.name}',
            rebuildLut: nextCurves != _doc.curves,
          ),
          onLongPress: () => _showPresetMenu(f),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // 缩略图跟着格子宽度走（正方形），不再写死 84——网格列宽
              // 会随屏幕变化，写死就会在小屏上溢出、大屏上留白。
              AspectRatio(
                aspectRatio: 1,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 图片铺满整格。以前外面套 2dp 内边距 + 2dp 选中描边，
                    // 图片被挤进去 4dp：选中行有橙框撑着、外沿正好贴格子边，
                    // 未选中的行图片却内缩，同一列上下不齐，也比上方的分组
                    // 标签、「强度」文字缩进一截（用户拿红框量出来的错位）。
                    // 选中框改成叠在图片上的内描边，不再占用位置。
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                            appTheme.hardEdges ? 0 : 7),
                        child: SizedBox.expand(
                          child: FittedBox(
                            fit: BoxFit.cover,
                            clipBehavior: Clip.hardEdge,
                            child: SizedBox(
                              width: thumb.width.toDouble(),
                              height: thumb.height.toDouble(),
                              child: CustomPaint(
                                painter: AdjustPainter(
                                  image: thumb,
                                  curveLut: _filterCurveLuts[f.id] ?? lut,
                                  shader: _thumbShader!,
                                  adjustments: f.adjustments,
                                  cube: _filterLuts[f.id],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (selected)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(
                                  color: appTheme.selectedColors.border,
                                  width: 2),
                              borderRadius: BorderRadius.circular(
                                  appTheme.hardEdges ? 0 : 7),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _toggleFavorite(f),
                        // 命中区贴着星标本体（24×24），避免误触卡片右上角就收藏。
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: Align(
                            alignment: Alignment.topRight,
                            child: Container(
                              width: 16,
                              height: 16,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: fav
                                    ? const Color(0xFFFFC53D)
                                    : const Color(0x99000000),
                                border: Border.all(
                                  color: fav
                                      ? const Color(0xFFFFC53D)
                                      : const Color(0x88FFFFFF),
                                  width: 0.7,
                                ),
                              ),
                              child: Icon(
                                fav ? Icons.star : Icons.star_border,
                                size: 10.5,
                                color: fav
                                    ? const Color(0xFF141414)
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 3),
                Text(
                  f.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    color: selected
                        ? appTheme.selectedColors.text
                        : _kSub,
                    fontWeight:
                        selected ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ],
            ),
        );
      },
    );
  }

  Widget _buildColorBody() {
    // 白平衡这一屏只有 4 个滑杆，以前是贴着顶部一行一行密排，底下空一大
    // 片。改用和「光线 / 细节」同一套 [_sliderList]：间距摊开 + 垂直居中。
    final whiteBalance = AdjustSchema.of(AdjustGroup.color)
        .where((p) => !p.key.startsWith('grade'))
        .toList();
    return Column(
      children: [
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(32),
          child: Row(
            children: [
              _subTab('白平衡', 0),
              _subTab('混色', 1),
              _subTab('颜色分级', 2),
            ],
          ),
        ),
        Expanded(
          child: _colorTab == 0
              ? _sliderList(whiteBalance)
              : _colorTab == 1
                  ? HslPanel(
                      adjustments: _panelAdjustments,
                      onChanged: _applyEffective,
                      onFeedback: _onFeedback,
                      onCommit: () => _commitHistory('混色调整'),
                      onResetBand: (key) {
                        var eff = _panelAdjustments;
                        for (final suffix in ['H', 'S', 'L']) {
                          eff = eff.withValue('hsl$key$suffix', 0);
                        }
                        _applyEffective(eff, historyLabel: '重置该颜色');
                      },
                    )
                  : GradePanel(
                      adjustments: _panelAdjustments,
                      onChanged: _applyEffective,
                      onFeedback: _onFeedback,
                      onCommit: () => _commitHistory('颜色分级'),
                    ),
        ),
      ],
    );
  }

  Widget _subTab(String label, int index) {
    final selected = (_colorTab == index && _module == _Module.color) ||
        (_curveChannel == index && _module == _Module.curve);
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() {
          if (_module == _Module.color) {
            _colorTab = index;
          } else {
            _curveChannel = index;
          }
        }),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? appTheme.highlight : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(label,
              style: TextStyle(
                color: selected ? appTheme.selectedColors.text : _kSub,
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              )),
        ),
      ),
    );
  }

  Widget _buildCurveBody() {
    final curve = _doc.curves.channels[_curveChannel];
    final anyChannelEdited = !_doc.curves.isDefault;
    return Column(
      children: [
        // 两个重置都挪到面板上部：下面那行只留预设曲线形状，
        // 否则「重置此通道」会跟预设 chip 抢宽度，长文案还会被截。
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(30),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: List.generate(
                      4, (i) => _subTab(CurveSet.channelNames[i], i)),
                ),
              ),
              const SizedBox(width: 6),
              // 四条通道全清，和右边那个是两件事，文案必须能一眼分开。
              // 放在左边：它是「低频、影响大」的操作，不该占着手指最顺的
              // 右侧位置。
              ThemedOutlineButton(
                label: '全部重置',
                icon: Icons.restart_alt,
                dense: true,
                onTap: anyChannelEdited
                    ? () => _resetModule(_Module.curve)
                    : null,
              ),
              const SizedBox(width: 6),
              // 只清当前通道——高频操作，放在最右（拇指最容易够到）。
              ThemedOutlineButton(
                label: '重置此通道',
                icon: Icons.restart_alt,
                dense: true,
                onTap: curve.isLinear ? null : _resetCurveChannel,
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        // 曲线吃掉面板剩余的全部高度。面板现在是 6/10 屏高，
        // 图必须跟着长，不能再钉死 132 高——那正是「曲线面板太扁」的来源。
        Expanded(
          child: CurveEditor(
            curve: curve,
            // 合成通道原来用固定的近白色 0xFFF2F2F5：在白底主题上它得
            // 先被压暗才看得见，压完是一坨灰蓝，既不像曲线也丢了主题性格。
            // 改用主题的「书写色」——浅色主题是墨色、暗色主题是暖光色，
            // 与背景天然有对比。红 / 绿 / 蓝三条单通道保留各自色相，
            // 由 CurveEditor 内部做对比度校正。
            color: _curveChannel == 0
                ? appTheme.accent
                : CurveSet.channelColors[_curveChannel],
            histogram: _stats.red.isEmpty ? null : _stats.red,
            onChanged: (c) => _apply(
              _doc.copyWith(curves: _doc.curves.withChannel(_curveChannel, c)),
              rebuildLut: true,
            ),
            onCommit: () => _commitHistory(
                '${CurveSet.channelNames[_curveChannel]}曲线'),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          // 曲线预设横向能滚，高度得跟字号走，否则大字体下标签被切。
          height: MediaQuery.textScalerOf(context).scale(28),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: CurvePresets.all.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, i) {
              final (id, label) = CurvePresets.all[i];
              return GestureDetector(
                onTap: () => _apply(
                  _doc.copyWith(
                    curves:
                        _doc.curves.withChannel(_curveChannel, CurvePresets.of(id)),
                  ),
                  historyLabel: '曲线形状：$label',
                  rebuildLut: true,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: appTheme.chip,
                    borderRadius: BorderRadius.circular(
                        appTheme.hardEdges ? 2 : 14),
                  ),
                  child: Text(label,
                      style: TextStyle(color: _kSub, fontSize: 10.5)),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // ————————————————————————— 局部调整蒙版 —————————————————————————

  /// 当前选中蒙版的下标，永远落在有效范围内
  /// （历史回退 / 粘贴设置都可能让列表变短，这里兜住）。
  int get _activeIndex =>
      _doc.masks.isEmpty ? 0 : _activeMask.clamp(0, _doc.masks.length - 1);

  Mask? get _currentMask =>
      _doc.masks.isEmpty ? null : _doc.masks[_activeIndex];

  void _addMask(MaskType type) {
    // 画笔蒙版独占一张权重纹理（sampler 只留了一个槽），所以全局最多一个；
    // 已经有的时候直接切过去，比报错更符合直觉。
    if (type == MaskType.brush) {
      final existing = _doc.masks.indexWhere((m) => m.isBrush);
      if (existing >= 0) {
        setState(() => _activeMask = existing);
        _onFeedback('画笔蒙版只能有一个，已切到它');
        return;
      }
    }
    if (_doc.masks.length >= kMaxMasks) {
      _onFeedback('最多叠 $kMaxMasks 个蒙版，先移除一个再添加');
      return;
    }
    final m = switch (type) {
      MaskType.radial => Mask.radial(),
      MaskType.brush => Mask.brush(),
      MaskType.luminance => Mask.luminance(),
      MaskType.color => Mask.color(),
      MaskType.linear => Mask.linear(),
    };
    final next = [..._doc.masks, m];
    setState(() {
      _activeMask = next.length - 1;
      // 新加的蒙版直接把覆盖范围亮出来。亮度范围 / 颜色范围尤其需要——
      // 只给几个滑块的话，根本看不出它到底选中了画面哪一块。画笔例外：
      // 还没涂，覆盖范围是空的，亮出来只会让人以为加错了。
      _maskPeek = type == MaskType.brush ? null : next.length - 1;
      if (type == MaskType.brush) _brushErase = false;
    });
    _apply(_doc.copyWith(masks: next), historyLabel: switch (type) {
      MaskType.radial => '添加径向蒙版',
      MaskType.brush => '添加画笔蒙版',
      MaskType.luminance => '添加亮度范围蒙版',
      MaskType.color => '添加颜色范围蒙版',
      MaskType.linear => '添加线性蒙版',
    });
  }

  /// 本机 AI 蒙版：subject / sky / people 三个入口共用一条落盘链路。
  ///
  /// 只给桌面入口用——手机端没有 Core ML 通道。结果落成普通画笔蒙版，
  /// 所以撤销、叠加预览、sidecar 落盘和导出全走已有链路，不必动着色器。
  Future<void> _addAiMask(String kind) async {
    if (_aiMaskBusy) return;
    if (_sourceBytes == null) {
      _toast('画面还没准备好');
      return;
    }
    final existing = _doc.masks.indexWhere((m) => m.isBrush);
    if (existing < 0 && _doc.masks.length >= kMaxMasks) {
      _onFeedback('最多叠 $kMaxMasks 个蒙版，先移除一个再添加');
      return;
    }
    setState(() {
      _aiMaskBusy = true;
      _aiBusyLabel = kind;
    });
    try {
      final svc = AiMaskService();
      final AiMaskResult result = switch (kind) {
        '天空' => await svc.skyStrokes(_sourceBytes!),
        '人物' => await svc.peopleStrokes(_sourceBytes!),
        _ => await svc.subjectStrokes(_sourceBytes!),
      };
      if (!mounted) return;
      if (!result.ok) {
        _toast(result.error ?? 'AI 蒙版失败');
        return;
      }
      final next = [..._doc.masks];
      final aiMask = Mask(type: MaskType.brush, strokes: result.strokes);
      if (existing >= 0) {
        next[existing] = aiMask;
      } else {
        next.add(aiMask);
      }
      final active = existing >= 0 ? existing : next.length - 1;
      setState(() {
        _activeMask = active;
        _maskPeek = active;
        _brushErase = false;
      });
      _apply(_doc.copyWith(masks: next),
          historyLabel: existing >= 0 ? 'AI 重做$kind蒙版' : 'AI $kind蒙版');
      _onFeedback('已选中$kind，可继续用画笔修边');
    } finally {
      if (mounted) setState(() {
        _aiMaskBusy = false;
        _aiBusyLabel = '';
      });
    }
  }

  /// 改某个蒙版。拖动与滑块都走这里，[index] 用 [_activeIndex]。
  void _updateMaskAt(int index, Mask m) {
    if (index < 0 || index >= _doc.masks.length) return;
    final next = [..._doc.masks];
    next[index] = m;
    _apply(_doc.copyWith(masks: next));
  }

  void _updateMask(Mask m) => _updateMaskAt(_activeIndex, m);

  /// 改亮度范围。上下限互相夹住，保证区间至少 1% 宽——
  /// 上下限重合时着色器里的 smoothstep 会退化，画面会闪。
  void _setLum(Mask mask, {double? min, double? max, double? feather}) {
    var lo = (min ?? mask.lumMin).clamp(0.0, 0.99);
    var hi = (max ?? mask.lumMax).clamp(0.01, 1.0);
    if (hi - lo < 0.01) {
      if (min != null) {
        lo = (hi - 0.01).clamp(0.0, 0.99);
      } else {
        hi = (lo + 0.01).clamp(0.01, 1.0);
      }
    }
    _updateMask(mask.copyWith(
      lumMin: lo,
      lumMax: hi,
      lumFeather: (feather ?? mask.lumFeather).clamp(0.0, 0.5),
    ));
  }

  /// 改颜色范围的色相区间。色相是环形的，允许 hi < lo（跨过红色），
  /// 但两者不能重合 —— 重合时 hueWindow 会被当成「全色相」。
  void _setHue(Mask mask,
      {double? lo, double? hi, double? feather, double? satMin}) {
    final nextLo = (lo ?? mask.hueLo).clamp(0.0, 1.0);
    final nextHi = (hi ?? mask.hueHi).clamp(0.0, 1.0);
    _updateMask(mask.copyWith(
      hueLo: nextLo,
      hueHi: nextHi,
      hueFeather: (feather ?? mask.hueFeather).clamp(0.001, 0.25),
      satMin: (satMin ?? mask.satMin).clamp(0.0, 0.9),
    ));
  }

  void _removeMaskAt(int index) {
    if (index < 0 || index >= _doc.masks.length) return;
    final next = [..._doc.masks]..removeAt(index);
    setState(() {
      _activeMask = next.isEmpty ? 0 : index.clamp(0, next.length - 1);
    });
    _apply(_doc.copyWith(masks: next), historyLabel: '移除蒙版');
  }

  /// 点蒙版卡片：选中它，同时把它的覆盖范围在画面上染色显示；再点一次关掉。
  ///
  /// 「选中」和「看范围」合成一个动作是有意的：用户点卡片十有八九就是想
  /// 确认这个蒙版到底盖住了哪里，尤其亮度 / 颜色范围蒙版——光看滑块数值
  /// 根本判断不出选区落在画面哪一块。
  void _tapMaskChip(int index) {
    setState(() {
      _activeMask = index;
      _maskPeek = _maskPeek == index ? null : index;
    });
  }

  /// 蒙版在界面上的代表色：卡片圆点、卡片边框、画面叠加染色共用同一份，
  /// 三处颜色对得上，用户才能把「屏幕上这层橙色」和「第三个蒙版」联系起来。
  Color _maskColorOf(int index) {
    final m = _doc.masks[index];
    if (!m.enabled) return appTheme.faint;
    return switch (m.combine) {
      MaskCombine.subtract => kMaskSubtractColor,
      MaskCombine.intersect => kMaskIntersectColor,
      MaskCombine.add || MaskCombine.union =>
        kMaskColors[index % kMaskColors.length],
    };
  }

  void _switchMaskType(MaskType type) {
    final cur = _currentMask;
    if (cur == null || cur.type == type) return;
    // 画笔不能由几何蒙版「转换」而来：它要占一张权重纹理，
    // 而且转换会把已画的笔触丢掉，所以只允许通过 _addMask 新建。
    if (type == MaskType.brush) return;
    final fresh = switch (type) {
      MaskType.radial => Mask.radial(),
      MaskType.luminance => Mask.luminance(),
      MaskType.color => Mask.color(),
      _ => Mask.linear(),
    };
    _updateMask(fresh.copyWith(
      cx: cur.cx,
      cy: cur.cy,
      strength: cur.strength,
      inverted: cur.inverted,
      adjust: cur.adjust,
      combine: cur.combine,
      enabled: cur.enabled,
    ));
    _commitHistory(switch (type) {
      MaskType.radial => '改为径向蒙版',
      MaskType.luminance => '改为亮度范围蒙版',
      MaskType.color => '改为颜色范围蒙版',
      _ => '改为线性蒙版',
    });
  }

  // —— 画笔蒙版 ——

  /// 当前文档里的画笔蒙版（每张照片最多一个，见 [kMaxBrushMasks]）。
  Mask? get _brushMask {
    for (final m in _doc.masks) {
      if (m.isBrush) return m;
    }
    return null;
  }

  List<BrushStroke> _brushStrokes() => _brushMask?.strokes ?? const [];

  /// 权重纹理指纹：笔触内容 + 画面尺寸都要计入。
  ///
  /// 尺寸也要算——裁剪/换比例后同一份笔触要按新比例重画，
  /// 否则笔触会被拉伸。
  String _computeBrushSig() {
    final mask = _brushMask;
    if (mask == null || mask.strokes.isEmpty) return '';
    final img = _workImage ?? _previewImage;
    final b = StringBuffer(img == null ? 'x|' : '${img.width}x${img.height}|');
    for (final s in mask.strokes) {
      b.write('${s.radius.toStringAsFixed(4)},${s.flow.toStringAsFixed(3)},'
          '${s.hardness.toStringAsFixed(3)},${s.erase ? 1 : 0}:');
      for (final p in s.points) {
        b.write('${p.x.toStringAsFixed(4)},${p.y.toStringAsFixed(4)};');
      }
      b.write('|');
    }
    return b.toString();
  }

  /// 笔触变了就重栅格化。
  ///
  /// 同一时刻只跑一次，期间来的请求合并成一次重跑——涂抹时每帧都会触发，
  /// 不合并的话 toImage 会排队堆积，手感反而变粘。
  void _scheduleBrush() {
    if (!mounted) return;
    // 修复画笔 / 液化的偏移场跟着文档一起变，顺手在这里一起调度：
    // 所有会改文档的地方都已经调了 _scheduleBrush，不用再撒一遍调用点。
    _scheduleFields();
    final sig = _computeBrushSig();
    if (sig == _brushSig) return;
    if (_brushBusy) {
      _brushPending = true;
      return;
    }
    _brushBusy = true;
    _buildBrushTexture(sig, _brushStrokes(), _workImage ?? _previewImage);
  }

  Future<void> _buildBrushTexture(
    String sig,
    List<BrushStroke> strokes,
    ui.Image? base,
  ) async {
    ui.Image? tex;
    if (base != null && strokes.isNotEmpty) {
      tex = await BrushRaster.build(
        strokes,
        aspect: base.width / base.height,
        maxDim: 1024,
      );
    }
    if (!mounted) {
      tex?.dispose();
      _brushBusy = false;
      return;
    }
    final old = _brushTexture;
    setState(() {
      _brushTexture = tex;
      _brushSig = sig;
      _brushBusy = false;
    });
    // 上一帧的绘制指令可能还引用着旧纹理，等这一帧走完再释放。
    if (old != null && old != tex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    if (_brushPending) {
      _brushPending = false;
      _scheduleBrush();
    }
  }

  // ——————————————————————— 修复画笔 / 液化 ———————————————————————

  /// 偏移场的签名：只有点涂 / 推挤列表或工作图尺寸变时才需要重烘。
  String _computeFieldSig() {
    final img = _workImage ?? _previewImage;
    final b = StringBuffer(img == null ? 'x|' : '${img.width}x${img.height}|');
    for (final d in _doc.dabs) {
      b.write('${d.x.toStringAsFixed(4)},${d.y.toStringAsFixed(4)},'
          '${d.radius.toStringAsFixed(4)},${d.dx.toStringAsFixed(4)},'
          '${d.dy.toStringAsFixed(4)},${d.strength.toStringAsFixed(3)}|');
    }
    b.write('#');
    for (final w in _doc.warps) {
      b.write('${w.x.toStringAsFixed(4)},${w.y.toStringAsFixed(4)},'
          '${w.radius.toStringAsFixed(4)},${w.dx.toStringAsFixed(4)},'
          '${w.dy.toStringAsFixed(4)},${w.pinch.toStringAsFixed(4)}|');
    }
    // 面部位移场也归这里调度：地标 + 13 个几何参数。
    //
    // 不放在 _scheduleBrush 里也不单独开一条路径，是因为它和修复 / 液化
    // 一样是「文档变了才重烘」的产物。但必须进签名——只改 dabs 的签名
    // 会让拖瘦脸滑杆时画面完全不动，而且看不出是哪一层的问题。
    final ff = _effectiveFeatures;
    b.write('#ff=');
    b.write(ff == null ? '-' : ff.signature());
    final adj = _effective;
    for (final k in FaceWarpGeometry.keys) {
      b.write(',${adj.get(k).toStringAsFixed(1)}');
      // 分侧覆盖要一起进签名。漏了就是「切到左/右拖滑杆，签名不变 →
      // 不重烘 → 画面一动不动」，而滑杆数值照样在变。
      if (FaceWarpGeometry.sidedKeys.contains(k)) {
        b.write('/${adj.get('$k.L').toStringAsFixed(1)}');
        b.write('/${adj.get('$k.R').toStringAsFixed(1)}');
      }
    }
    return b.toString();
  }

  void _scheduleFields() {
    if (!mounted) return;
    final sig = _computeFieldSig();
    if (sig == _fieldSig) return;
    if (_fieldBusy) {
      // 拖动一次会连落十几个章，正在烘的时候只记一个「还有人等着」，
      // 烘完再补跑一次——否则最后一个章永远进不了纹理，手指停下画面
      // 就停在倒数第二个位置。
      _fieldPending = true;
      return;
    }
    _fieldBusy = true;
    _buildFieldTextures(sig);
  }

  Future<void> _buildFieldTextures(String sig) async {
    final base = _workImage ?? _previewImage;
    ui.Image? heal;
    ui.Image? warp;
    if (base != null) {
      final aspect = base.width / base.height;
      heal = await EditRenderer.healTextureFor(_doc.dabs, aspect: aspect);
      warp = await EditRenderer.warpTextureFor(_doc.warps, aspect: aspect);
      // 位移场自带缓存：签名变了才真重烘，没几何参数时它会自己清空。
      await _faceWarp.resolve(
        features: _effectiveFeatures,
        aspect: aspect,
        read: _effective.get,
      );
    }
    if (!mounted) {
      heal?.dispose();
      warp?.dispose();
      _fieldBusy = false;
      return;
    }
    final oldHeal = _healTexture;
    final oldWarp = _warpTexture;
    setState(() {
      _healTexture = heal;
      _warpTexture = warp;
      _fieldSig = sig;
      _fieldBusy = false;
    });
    // 上一帧的绘制指令可能还引用着旧纹理，等这一帧走完再释放。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (oldHeal != null && oldHeal != heal) oldHeal.dispose();
      if (oldWarp != null && oldWarp != warp) oldWarp.dispose();
    });
    if (_fieldPending) {
      _fieldPending = false;
      _scheduleFields();
    }
  }

  /// 取样方向的单位向量（显示坐标，右上为正）。
  Offset get _dabDir {
    switch (_dabDirection) {
      case 1:
        return const Offset(1, 0);
      case 2:
        return const Offset(0, 1);
      case 3:
        return const Offset(-1, 0);
      default:
        return const Offset(0, -1);
    }
  }

  /// 落一个修复章。[p] 与半径都是归一化 / 相对短边，
  /// 取样偏移要按宽高比分别换算——短边 1 个单位在 x、y 上的像素数不同，
  /// 直接用同一个数会得到「斜着跑偏」的取样点。
  void _stampHeal(StrokePoint p, Offset delta, double scale) {
    final base = _workImage ?? _previewImage;
    if (base == null) return;
    final w = base.width.toDouble();
    final h = base.height.toDouble();
    final short = math.min(w, h);
    final dir = _dabDir;
    // 取样点离点涂中心 1.6 个半径：太近会把自己也平均进去（没效果），
    // 太远就跨到别的材质上（搬来一块不一样的颜色）。
    final ox = dir.dx * _dabRadius * 1.6 * (short / w);
    final oy = dir.dy * _dabRadius * 1.6 * (short / h);
    final dab = HealDab(
      x: p.x,
      y: p.y,
      radius: _dabRadius,
      dx: ox,
      dy: oy,
      strength: _dabStrength * scale,
    );
    if (!dab.sourceInside) return;
    // 拖动过程中一次手势会落十几个章，这里**不记历史**：历史由手势结束时
    // 的 onCommit 记一条，撤销一次就回到动手之前。否则撤销要点二十下。
    _apply(_doc.copyWith(dabs: [..._doc.dabs, dab]));
  }

  /// 液化的推 / 收 / 放。
  void _stampWarp(StrokePoint p, Offset delta, double scale) {
    final base = _workImage ?? _previewImage;
    if (base == null) return;

    double dx = 0;
    double dy = 0;
    var pinch = 0.0;
    if (_warpMode == 0) {
      // 推：位移就是手指的移动量，方向朝哪就推哪。
      if (delta == Offset.zero) return;
      dx = delta.dx;
      dy = delta.dy;
    } else {
      // 收 / 放：每一章给一个固定的径向位移，连续涂就累积。
      // 0.012 是「一下能看到，二十下才过头」的量级。
      pinch = (_warpMode == 1 ? 1 : -1) * 0.012 * scale;
    }
    final stamp = WarpStamp(
      x: p.x,
      y: p.y,
      radius: _warpRadius,
      dx: dx,
      dy: dy,
      pinch: pinch,
    );
    _apply(_doc.copyWith(warps: [..._doc.warps, stamp]));
  }

  void _undoLastDab() {
    if (_doc.dabs.isEmpty) return;
    _apply(_doc.copyWith(dabs: _doc.dabs.sublist(0, _doc.dabs.length - 1)),
        historyLabel: '撤销上一点');
  }

  void _undoLastWarp() {
    if (_doc.warps.isEmpty) return;
    _apply(_doc.copyWith(warps: _doc.warps.sublist(0, _doc.warps.length - 1)),
        historyLabel: '撤销上一推');
  }

  void _brushStart(StrokePoint p) {
    final mask = _currentMask;
    if (mask == null || !mask.isBrush) return;
    final stroke = BrushStroke(
      points: [p],
      radius: _brushRadius,
      flow: _brushFlow,
      hardness: _brushHardness,
      erase: _brushErase,
    );
    _liveStroke = stroke;
    _updateMaskAt(
        _activeIndex, mask.copyWith(strokes: [...mask.strokes, stroke]));
  }

  void _brushUpdate(StrokePoint p) {
    final mask = _currentMask;
    final live = _liveStroke;
    if (mask == null || live == null || !mask.isBrush) return;
    if (live.points.isEmpty) return;
    if (!shouldAppendPoint(live.points.last, p, kBrushMinPointStep)) return;
    final next = live.copyWith(points: [...live.points, p]);
    _liveStroke = next;
    final strokes = [...mask.strokes];
    if (strokes.isEmpty) {
      strokes.add(next);
    } else {
      strokes[strokes.length - 1] = next;
    }
    _updateMaskAt(_activeIndex, mask.copyWith(strokes: strokes));
  }

  void _brushEnd() {
    if (_liveStroke == null) return;
    _liveStroke = null;
    // 一笔一条历史，拖动过程不记——否则撤销一次只退一个采样点。
    _commitHistory(_brushErase ? '擦除蒙版' : '画笔涂抹');
  }

  // ——————————————————————— 修复画笔 / 液化面板 ———————————————————————

  /// 修复画笔：点画面上的瑕疵，自动从上方搬一块皮肤过来盖住。
  Widget _buildHealBody() {
    const dirs = ['上', '右', '下', '左'];
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (_doc.dabs.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '在画面上点一下要修掉的痘印 / 杂点。取样点默认从上方 1.6 个'
              '半径处搬过来，方向不对就换一个。',
              style: TextStyle(color: _kSub, fontSize: 10.5, height: 1.5),
            ),
          ),
        _maskSectionTitle('取样方向'),
        AdaptiveChipRow(
          chips: [
            for (var i = 0; i < dirs.length; i++)
              _maskChip(dirs[i], _dabDirection == i, () {
                setState(() => _dabDirection = i);
                _onFeedback('取样方向：${dirs[i]}');
              }),
          ],
        ),
        const SizedBox(height: 2),
        _maskSlider(
          '大小',
          _dabRadius * 100,
          1,
          12,
          3.5,
          1,
          (v) => setState(() => _dabRadius = v / 100),
          '修复笔刷大小',
        ),
        _maskSlider(
          '强度',
          _dabStrength * 100,
          30,
          100,
          92,
          0,
          (v) => setState(() => _dabStrength = v / 100),
          '修复强度',
        ),
        const SizedBox(height: 6),
        AdaptiveChipRow(
          chips: [
            _maskChip('撤销一点', false,
                _doc.dabs.isEmpty ? () {} : _undoLastDab),
          ],
          actions: [
            _maskChip('清除全部', false, _doc.dabs.isEmpty ? () {} : () {
              _apply(_doc.copyWith(dabs: const []),
                  historyLabel: '清除修复点');
            }, danger: _doc.dabs.isNotEmpty),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '已点 ${_doc.dabs.length} 处 · 一次拖动算一次操作，撤销一次全退',
          style: TextStyle(color: _kSub, fontSize: 10),
        ),
      ],
    );
  }

  /// 液化：推 / 收 / 放三种手法共用一套位移场。
  Widget _buildLiquifyBody() {
    const modes = ['推', '收', '放'];
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (_doc.warps.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '「推」按手指方向搬动像素，「收」向中心挤（瘦脸、收下巴），'
              '「放」向外扩（放大眼睛）。在画面上按住拖动即可。',
              style: TextStyle(color: _kSub, fontSize: 10.5, height: 1.5),
            ),
          ),
        _maskSectionTitle('手法'),
        AdaptiveChipRow(
          chips: [
            for (var i = 0; i < modes.length; i++)
              _maskChip(modes[i], _warpMode == i, () {
                setState(() => _warpMode = i);
                _onFeedback('液化：${modes[i]}');
              }),
          ],
        ),
        const SizedBox(height: 2),
        _maskSlider(
          '大小',
          _warpRadius * 100,
          3,
          30,
          10,
          0,
          (v) => setState(() => _warpRadius = v / 100),
          '液化笔刷大小',
        ),
        const SizedBox(height: 6),
        AdaptiveChipRow(
          chips: [
            _maskChip('撤销一推', false,
                _doc.warps.isEmpty ? () {} : _undoLastWarp),
          ],
          actions: [
            _maskChip('清除全部', false, _doc.warps.isEmpty ? () {} : () {
              _apply(_doc.copyWith(warps: const []), historyLabel: '清除液化');
            }, danger: _doc.warps.isNotEmpty),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '已推 ${_doc.warps.length} 次 · 液化只改几何，不动像素与文件信息',
          style: TextStyle(color: _kSub, fontSize: 10),
        ),
      ],
    );
  }

  Widget _buildMaskBody() {
    if (_doc.masks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                _maskAddButton('线性', Icons.gradient, MaskType.linear),
                _maskAddButton('径向', Icons.blur_circular, MaskType.radial),
                _maskAddButton('画笔', Icons.brush, MaskType.brush),
                _maskAddButton(
                    '亮度', Icons.brightness_6_outlined, MaskType.luminance),
                if (widget.lightroom) _aiMaskButtons(),
              ],
            ),
            SizedBox(height: 10),
            Text(
              '线性压暗天空 / 提亮前景，径向突出主体，画笔涂抹任意区域，\n'
              '亮度范围按画面明暗取一块；多个蒙版可相加、相减或取交集',
              textAlign: TextAlign.center,
              style: TextStyle(color: _kSub, fontSize: 10.5, height: 1.5),
            ),
          ],
        ),
      );
    }

    final mask = _currentMask!;
    final adj = mask.adjust;
    final index = _activeIndex;
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        _maskPickerRow(),
        if (widget.lightroom)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _aiMaskButtons(),
          ),
        _maskPeekHint(),
        const SizedBox(height: 4),
        // 「重置 / 移除」放在组合行右侧：那一行本来右边就空一大片，
        // 单独占一行既浪费高度又显得松散。
        _maskCombineRow(mask, index,
            actions: mask.isBrush ? const [] : _maskActions(mask)),
        const SizedBox(height: 2),
        _maskToolRow(mask),
        _maskSectionTitle('蒙版形状'),
        _maskSlider(
          '强度',
          mask.strength,
          0,
          100,
          100,
          0,
          (v) => _updateMask(mask.copyWith(strength: v)),
          '蒙版强度 ${mask.strength.round()}',
        ),
        if (mask.isBrush) ...[
          if (!mask.hasInk)
            Padding(
              padding: EdgeInsets.only(top: 2, bottom: 4),
              child: Text(
                '在画面上涂抹建立蒙版；涂多了切「橡皮」擦掉',
                style: TextStyle(color: _kSub, fontSize: 10.5),
              ),
            ),
          // 下面三个是笔刷工具参数，只影响新笔触，不进历史也不进 sidecar。
          _brushSlider('大小', _brushRadius * 100, 1, 25, 6,
              (v) => setState(() => _brushRadius = v / 100)),
          _brushSlider('硬度', _brushHardness * 100, 0, 100, 50,
              (v) => setState(() => _brushHardness = v / 100)),
          _brushSlider('流量', _brushFlow * 100, 5, 100, 80,
              (v) => setState(() => _brushFlow = v / 100)),
        ] else if (mask.isRadial) ...[
          _maskSlider('半径', mask.size * 100, 2, 150, 30, 0,
              (v) => _updateMask(mask.copyWith(size: v / 100)), '蒙版半径'),
          _maskSlider('羽化', mask.feather, 0, 100, 55, 0,
              (v) => _updateMask(mask.copyWith(feather: v)), '蒙版羽化'),
          _maskSlider('椭圆比例', mask.aspect * 100, 20, 100, 100, 0,
              (v) => _updateMask(mask.copyWith(aspect: v / 100)), '椭圆比例'),
          _maskSlider('旋转', mask.angle, -180, 180, 0, 0,
              (v) => _updateMask(mask.copyWith(angle: v)), '蒙版旋转'),
        ] else if (mask.isLuminance) ...[
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 3),
            child: Text(
              '按画面亮度取范围，与位置无关；${mask.lumLabel}',
              style: TextStyle(color: _kSub, fontSize: 10.5),
            ),
          ),
          _maskSlider('亮度下限', mask.lumMin * 100, 0, 99, 25, 0,
              (v) => _setLum(mask, min: v / 100), '亮度范围下限'),
          _maskSlider('亮度上限', mask.lumMax * 100, 1, 100, 75, 0,
              (v) => _setLum(mask, max: v / 100), '亮度范围上限'),
          _maskSlider('过渡', mask.lumFeather * 100, 0, 50, 15, 0,
              (v) => _setLum(mask, feather: v / 100), '亮度范围过渡'),
        ] else if (mask.isColor) ...[
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 3),
            child: Text(
              '按原图像素色相取范围，与位置无关；${mask.hueLabel}\n'
              '要同时圈第二段颜色：再加一个「颜色范围」蒙版，组合方式选「并集」',
              style: TextStyle(color: _kSub, fontSize: 10.5),
            ),
          ),
          _maskSlider('色相起', mask.hueLo * 100, 0, 100, 2, 0,
              (v) => _setHue(mask, lo: v / 100), '色相区间起点'),
          _maskSlider('色相止', mask.hueHi * 100, 0, 100, 12, 0,
              (v) => _setHue(mask, hi: v / 100), '色相区间终点'),
          _maskSlider('过渡', mask.hueFeather * 100, 0, 25, 4, 0,
              (v) => _setHue(mask, feather: v / 100), '色相过渡带'),
          _maskSlider('饱和门', mask.satMin * 100, 0, 90, 15, 0,
              (v) => _setHue(mask, satMin: v / 100), '最低饱和度'),
        ] else ...[
          _maskSlider('过渡宽度', mask.size * 100, 1, 100, 22, 0,
              (v) => _updateMask(mask.copyWith(size: v / 100)), '过渡宽度'),
          _maskSlider('角度', mask.angle, -180, 180, 90, 0,
              (v) => _updateMask(mask.copyWith(angle: v)), '渐变角度'),
        ],
        // 相减 / 相交只修正前一组的权重，自己不调色；把局部参数滑块藏起来，
        // 免得用户推了半天发现「完全没反应」。
        if (index > 0 && mask.isModifier)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              _combineHint(index),
              style: TextStyle(color: _kSub, fontSize: 10.5, height: 1.6),
            ),
          )
        else ...[
          _maskSectionTitle('局部调整'),
          for (final key in MaskAdjust.keys)
            _maskSlider(
              MaskAdjust.labels[key]!,
              adj.get(key),
              key == 'exposure' ? -5 : -100,
              key == 'exposure' ? 5 : 100,
              0,
              key == 'exposure' ? 2 : 0,
              (v) => _updateMaskAt(
                  index, mask.copyWith(adjust: adj.withValue(key, v))),
              '${MaskAdjust.labels[key]} '
              '${_signed(adj.get(key), key == 'exposure' ? 2 : 0)}',
            ),
        ],
        const SizedBox(height: 8),
      ],
    );
  }

  // —— 蒙版组合方式 ——

  /// 相加 / 相减 / 相交。第 0 个蒙版恒为基准组，只能相加。
  Widget _maskCombineRow(Mask mask, int index,
      {List<Widget> actions = const []}) {
    final isFirst = index == 0;
    final current = isFirst ? MaskCombine.add : mask.combine;
    // 「组合」这个词和四个胶囊放同一条 Wrap 里，靠最小高度对齐，
    // 不再用定高 Row —— 窄屏 / 大字号时同样会换行而不是被裁。
    final label = Container(
      constraints: const BoxConstraints(minHeight: 30),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text('组合', style: TextStyle(color: _kSub, fontSize: 10.5)),
      ),
    );
    return AdaptiveChipRow(
      chips: [
        label,
        for (final c in MaskCombine.values)
          _combineChip(c, current, isFirst, () => _setCombine(c, index)),
        // 「减 / 交 / 并」这个结果标记紧跟着组合胶囊读最顺；
        // 放到最右侧动作组里会隔着半个屏幕，反而看不懂它在说什么。
        if (!isFirst && mask.isModifier)
          Container(
            constraints: const BoxConstraints(minHeight: 30),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                switch (mask.combine) {
                  MaskCombine.subtract => '减',
                  MaskCombine.intersect => '交',
                  MaskCombine.union => '并',
                  MaskCombine.add => '',
                },
                style: TextStyle(
                  color: switch (mask.combine) {
                    MaskCombine.subtract => kMaskSubtractColor,
                    MaskCombine.intersect => kMaskIntersectColor,
                    _ => appTheme.highlight,
                  },
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
      actions: actions,
      // 这一行只有「组合 + 四个胶囊 + 两个动作」，比工具行少两个胶囊，
      // 默认阈值 380 会让它在 411dp 上也白白折成两行。按自己的内容给 300。
      //
      // 字号只放大文字，不改胶囊内边距与间距，所以阈值不能整体乘字号：
      // 1.15 倍时乘出来是 345，超过 360dp 屏的可用宽 328，明明放得下
      // （实际约 290）却被判成两行。小倍率仍按 300 算，1.4 倍以上才乘——
      // 那时确实放不下，让动作组整行下移，顺序才不会错乱。
      twoRowWidth: 300 *
          (MediaQuery.textScalerOf(context).scale(1.0) >= 1.4
              ? MediaQuery.textScalerOf(context).scale(1.0)
              : 1.0),
    );
  }

  Widget _combineChip(
    MaskCombine value,
    MaskCombine current,
    bool isFirst,
    VoidCallback onTap,
  ) {
    final locked = isFirst && value != MaskCombine.add;
    final selected = value == current;
    final tone = switch (value) {
      MaskCombine.subtract => kMaskSubtractColor,
      MaskCombine.intersect => kMaskIntersectColor,
      MaskCombine.add => appTheme.highlight,
      MaskCombine.union => appTheme.highlight,
    };
    return GestureDetector(
      onTap: locked
          ? () => _onFeedback('第一个蒙版是基准组，再添加一个才能做组合运算')
          : onTap,
      child: Opacity(
        opacity: locked ? 0.38 : 1,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          constraints: const BoxConstraints(minHeight: 30),
          decoration: BoxDecoration(
            color: selected ? tone.withValues(alpha: 0.18) : _kPanel,
            borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 13),
            border: Border.all(
              color: selected ? tone.withValues(alpha: 0.85) : _kLine,
              width: selected ? 1.1 : 0.6,
            ),
          ),
          // 同 _maskChip：Wrap 里用 widthFactor 贴合文字，不能用 alignment。
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              _combineName(value),
              style: TextStyle(
                color: selected ? tone : _kSub,
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _combineName(MaskCombine c) => switch (c) {
        MaskCombine.add => '相加',
        MaskCombine.subtract => '相减',
        MaskCombine.intersect => '相交',
        MaskCombine.union => '并集',
      };

  void _setCombine(MaskCombine c, int index) {
    if (index == 0 && c != MaskCombine.add) {
      _onFeedback('第一个蒙版是基准组，再添加一个才能相减 / 相交');
      return;
    }
    final cur = _doc.masks[index];
    if (cur.combine == c) return;
    _updateMaskAt(index, cur.copyWith(combine: c));
    _commitHistory('蒙版改为${_combineName(c)}');
  }

  /// 与着色器的紧凑有效序列对齐：跳过停用 / 没涂过的画笔，
  /// 找最近的一个「开组」蒙版（有效序列第 0 个恒开组）。
  int? _combineTarget(int index) {
    var effCount = 0;
    int? groupIndex;
    for (var i = 0; i < index; i++) {
      final m = _doc.masks[i];
      if (!m.enabled) continue;
      if (m.isBrush && !m.hasInk) continue;
      if (effCount == 0 || m.combine == MaskCombine.add) groupIndex = i;
      effCount++;
    }
    return groupIndex;
  }

  String _combineHint(int index) {
    if (index == 0) return '第一个蒙版是基准组，恒按「相加」独立生效。';
    final target = _combineTarget(index);
    if (target == null) {
      return '前面没有生效的蒙版，此蒙版已按「相加」独立生效。';
    }
    final mask = _doc.masks[index];
    final op = mask.combine == MaskCombine.subtract
        ? '挖掉此蒙版覆盖的区域'
        : '只保留两者的重叠区域';
    return '从「${_doc.masks[target].labelAt(target)}」中$op；\n'
        '此蒙版不单独调色，形状与「强度」决定修正多少。';
  }

  /// 蒙版芯片行：一个点一种颜色，点击切换当前编辑对象。
  ///
  /// 颜色与画面上的可视化层一致（`kMaskColors`），所以不用读文字也知道
  /// 屏幕里那圈橙色虚线是第几个蒙版。
  Widget _maskPickerRow() {
    final canAdd = _doc.masks.length < kMaxMasks;
    return SizedBox(
      // 34 而不是 30：芯片本身 30 高，再留给阴影/边框一点余量，
      // 滚动时不会只剩两条弧边露在外面。按字号放大，否则大字体下芯片被切。
      height: MediaQuery.textScalerOf(context).scale(34),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(vertical: 2),
        itemCount: _doc.masks.length + (canAdd ? 1 : 0),
        separatorBuilder: (context, i) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          if (i >= _doc.masks.length) return _maskAddChip();
          final m = _doc.masks[i];
          return _maskSelectChip(i, m, i == _activeIndex);
        },
      ),
    );
  }

  /// 卡片下面一行提示：告诉用户卡片能点出「覆盖范围」，并说明当前状态。
  ///
  /// 这个能力不做任何可见控件的话，几乎没人会发现；做成开关按钮又太占地方，
  /// 所以折成一行随状态变化的文字。
  Widget _maskPeekHint() {
    final on = _peekMaskOrNull != null;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      // 图标与文字的中线对齐交给 [HintLine]：以前直接 Row + start 对齐，
      // 文字带 1.35 行高会整体下坠，图标看着比文字高一截。
      child: HintLine(
        icon: on ? Icons.visibility : Icons.visibility_outlined,
        text: on
            ? '画面上的这一层颜色就是这个蒙版实际作用的区域，再点一次卡片收起'
            : '点蒙版卡片，可在画面上看清它的覆盖范围',
        color: on ? appTheme.accent : _kSub,
      ),
    );
  }

  Widget _maskSelectChip(int index, Mask m, bool selected) {
    final dim = !m.enabled;
    final color = _maskColorOf(index);
    final peeking = _maskPeek == index;
    final suffix = switch (m.combine) {
      MaskCombine.subtract => ' −',
      MaskCombine.intersect => ' ∩',
      MaskCombine.union => ' ∪',
      MaskCombine.add => '',
    };
    return GestureDetector(
      onTap: () => _tapMaskChip(index),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: peeking
              ? color.withValues(alpha: 0.28)
              : (selected ? color.withValues(alpha: 0.18) : _kPanel),
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 8),
          border: Border.all(
            color: peeking
                ? color
                : (selected ? color.withValues(alpha: 0.8) : _kLine),
            width: peeking ? 1.6 : (selected ? 1.2 : 0.8),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: color.withValues(alpha: selected ? 1 : 0.55),
                shape: BoxShape.circle,
              ),
            ),
            SizedBox(width: 5),
            Text(
              '${m.labelAt(index)}$suffix',
              style: TextStyle(
                color: dim ? appTheme.faint : (selected ? _kText : _kSub),
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                decoration: dim ? TextDecoration.lineThrough : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _maskAddChip() {
    return PopupMenuButton<MaskType>(
      tooltip: '添加蒙版',
      color: _kPanel,
      onSelected: _addMask,
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: MaskType.linear,
          height: 44,
          child: Text('线性渐变', style: TextStyle(fontSize: 13)),
        ),
        PopupMenuItem(
          value: MaskType.radial,
          height: 44,
          child: Text('径向', style: TextStyle(fontSize: 13)),
        ),
        PopupMenuItem(
          value: MaskType.brush,
          height: 44,
          child: Text('画笔', style: TextStyle(fontSize: 13)),
        ),
        PopupMenuItem(
          value: MaskType.luminance,
          height: 44,
          child: Text('亮度范围', style: TextStyle(fontSize: 13)),
        ),
        PopupMenuItem(
          value: MaskType.color,
          height: 44,
          child: Text('颜色范围', style: TextStyle(fontSize: 13)),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _kPanel,
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 8),
          border: Border.all(color: _kLine, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add, size: 13, color: _kSub),
            SizedBox(width: 3),
            Text('添加', style: TextStyle(color: _kSub, fontSize: 11.5)),
          ],
        ),
      ),
    );
  }

  String _signed(double v, int decimals) {
    final s = v.toStringAsFixed(decimals);
    return v > 0 ? '+$s' : s;
  }

  Widget _maskAddButton(String label, IconData icon, MaskType type) {
    return GestureDetector(
      onTap: () => _addMask(type),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: appTheme.highlightSoft,
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 9),
          border:
              Border.all(color: appTheme.highlight.withValues(alpha: 0.55)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: appTheme.accent),
            SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    color: appTheme.accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  /// 桌面端专属：本机 Core ML 选区。手机端没有这个通道，不显示。
  Widget _aiMaskButtons() {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        _aiMaskChip('主体', Icons.auto_awesome),
        _aiMaskChip('天空', Icons.cloud_outlined),
        _aiMaskChip('人物', Icons.person_outline),
      ],
    );
  }

  Widget _aiMaskChip(String label, IconData icon) {
    final busyHere = _aiMaskBusy && _aiBusyLabel == label;
    return GestureDetector(
      onTap: _aiMaskBusy ? null : () => _addAiMask(label),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: appTheme.accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 9),
          border: Border.all(color: appTheme.accent.withValues(alpha: 0.7)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busyHere)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: appTheme.accent,
                ),
              )
            else
              Icon(icon, size: 15, color: appTheme.accent),
            const SizedBox(width: 6),
            Text(
              busyHere ? '识别中' : 'AI $label',
              style: TextStyle(color: appTheme.accent, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  /// 「重置 / 移除」两个动作胶囊。
  ///
  /// 非画笔蒙版挂在「组合」行右侧（那一行右边本来就空着一大片）；
  /// 画笔蒙版没有组合行，就留在工具行右侧。位置不同，胶囊本身一样。
  List<Widget> _maskActions(Mask mask) {
    if (mask.isBrush) {
      return [
        _maskChip('移除', false, () => _removeMaskAt(_activeIndex),
            danger: true),
      ];
    }
    return [
      _maskChip('重置', false, () {
        final fresh = switch (mask.type) {
          MaskType.radial => Mask.radial(),
          MaskType.luminance => Mask.luminance(),
          _ => Mask.linear(),
        };
        _updateMask(fresh.copyWith(
          cx: mask.cx,
          cy: mask.cy,
          inverted: mask.inverted,
          combine: mask.combine,
          enabled: mask.enabled,
        ));
        _commitHistory('重置蒙版参数');
      }),
      _maskChip('移除', false, () => _removeMaskAt(_activeIndex),
          danger: true),
    ];
  }

  Widget _maskToolRow(Mask mask) {
    if (mask.isBrush) return _brushToolRow(mask);
    // 一行放不下时自动换行（以前是定高 Row + Spacer，360dp 的手机上
    // 「移除」会被画到屏幕外，直接看不见）。
    return AdaptiveChipRow(
      chips: [
        _maskChip('线性', mask.type == MaskType.linear,
            () => _switchMaskType(MaskType.linear)),
        _maskChip('径向', mask.isRadial, () => _switchMaskType(MaskType.radial)),
        _maskChip('亮度', mask.isLuminance,
            () => _switchMaskType(MaskType.luminance)),
        _maskChip('颜色', mask.isColor, () => _switchMaskType(MaskType.color)),
        _maskChip(mask.inverted ? '已反转' : '反转', mask.inverted, () {
          _updateMaskAt(
              _activeIndex, mask.copyWith(inverted: !mask.inverted));
          _commitHistory(mask.inverted ? '取消反转蒙版' : '反转蒙版');
        }),
        _maskChip(mask.enabled ? '停用' : '已停用', !mask.enabled, () {
          _updateMaskAt(_activeIndex, mask.copyWith(enabled: !mask.enabled));
          _commitHistory(mask.enabled ? '停用蒙版' : '启用蒙版');
        }),
      ],
    );
  }

  /// 画笔的工具行：落笔 / 橡皮二选一，右边是清除、反转、移除。
  Widget _brushToolRow(Mask mask) {
    return AdaptiveChipRow(
      chips: [
        _maskChip('画笔', !_brushErase, () => setState(() => _brushErase = false)),
        _maskChip('橡皮', _brushErase, () => setState(() => _brushErase = true)),
        _maskChip('清除', false, () {
          if (mask.strokes.isEmpty) return;
          _updateMask(mask.copyWith(strokes: const []));
          _commitHistory('清除画笔笔触');
        }),
        _maskChip(mask.inverted ? '已反转' : '反转', mask.inverted, () {
          _updateMask(mask.copyWith(inverted: !mask.inverted));
          _commitHistory(mask.inverted ? '取消反转蒙版' : '反转蒙版');
        }),
        _maskChip(mask.enabled ? '停用' : '已停用', !mask.enabled, () {
          _updateMask(mask.copyWith(enabled: !mask.enabled));
          _commitHistory(mask.enabled ? '停用蒙版' : '启用蒙版');
        }),
      ],
      // 画笔没有组合行，移除只能留在工具行右侧。
      actions: _maskActions(mask),
    );
  }

  Widget _maskChip(String label, bool selected, VoidCallback onTap,
      {bool danger = false}) {
    final sel = appTheme.selectedColors;
    final color = danger
        ? appTheme.danger
        : (selected ? sel.text : _kSub);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9),
        // 最小高度而不是父级定高：字号放大后整行要跟着长高，否则文字被切。
        constraints: const BoxConstraints(minHeight: 30),
        decoration: BoxDecoration(
          color: selected ? sel.fill : appTheme.chip,
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 13),
          border: Border.all(
              color: selected ? sel.border : appTheme.line,
              width: selected ? 1 : 0.6),
        ),
        // 不能直接写 alignment: Alignment.center——那会让 Container 在
        // Wrap 里撑满整行宽度（Wrap 给的是有界约束），一颗胶囊占一行。
        // widthFactor/heightFactor = 1 才是「宽度贴合文字、高度吃满 30」。
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(label,
              style: TextStyle(
                  color: color,
                  fontSize: 10.5,
                  fontWeight:
                      selected ? FontWeight.w600 : FontWeight.normal)),
        ),
      ),
    );
  }

  /// 蒙版面板的滑杆：整个面板共用 50 的标签列宽。
  ///
  /// 形状参数（强度 / 过渡宽度 / 角度 / 椭圆比例…）和局部调整（曝光 / 清晰度…）
  /// 标签长度不一，逐行自适应会让每行轨道起点不同、看着很乱。
  Widget _maskSlider(
    String label,
    double value,
    double min,
    double max,
    double def,
    int decimals,
    void Function(double) onChanged,
    String historyLabel,
  ) {
    return Padding(
      // 行间留 2px：蒙版面板有十几条滑杆，挤在一起像一张表格。
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: LrSlider(
        label: label,
        labelWidth: _maskLabelWidth,
        valueWidth: _maskValueWidth,
        value: value,
        min: min,
        max: max,
        decimals: decimals,
        center: def,
        resetValue: def,
        height: 34,
        onChanged: onChanged,
        onFeedback: _onFeedback,
        onChangedEnd: () => _commitHistory(historyLabel),
      ),
    );
  }

  /// 蒙版面板所有行统一的标签列宽：本面板最长标签 4 个字。
  static const double _maskLabelWidth = 50;

  /// 蒙版面板所有行统一的数值列宽：按最长数字串实测。
  ///
  /// 决定宽度的是「局部调整」的曝光——±5 保留两位小数，最长「+5.00」五位；
  /// 旋转 / 角度是「-180」四位。以前写死 30，曝光那行直接折成两行。
  static final double _maskValueWidth = sliderValueWidth(const [
    (min: -5.0, max: 5.0, decimals: 2),
    (min: -180.0, max: 180.0, decimals: 0),
    (min: -100.0, max: 100.0, decimals: 0),
  ]);

  /// 分区标题：给「蒙版形状 / 局部调整」两块内容一个明确的起点。
  /// 之前十几条滑杆从上到下串成一列，分不清哪些是遮罩自己的、
  /// 哪些是这一块蒙版内部的调色。
  Widget _maskSectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Row(
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
              color: _kSub,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Container(height: 0.6, color: _kLine)),
        ],
      ),
    );
  }

  /// 笔刷工具滑块：只改本页状态，不动文档，所以没有历史提交。
  Widget _brushSlider(
    String label,
    double value,
    double min,
    double max,
    double def,
    void Function(double) onChanged,
  ) {
    return LrSlider(
      label: label,
      value: value,
      min: min,
      max: max,
      decimals: 0,
      center: def,
      resetValue: def,
      height: 34,
      onChanged: onChanged,
      onFeedback: _onFeedback,
    );
  }

  /// 跑一次人像感知，拿回 478 点 + 33 点 + 分割。
  ///
  /// **人脸与身形共用这一次推理**。以前是两个独立通道（`detectFace` 走
  /// 系统 `FaceDetector`、`detectBody` 走手写泛洪），用户在人像和身形
  /// 两个面板之间切一次就要等两遍，而且两边算出来的下巴位置还对不上。
  ///
  /// 只负责取数，不碰文档、不弹提示——怎么写进状态由调用方决定。
  Future<PortraitAnchor?> _runPerception({double longSide = 640}) async {
    ui.Image? work;
    try {
      // 与预览同一套几何：锚点是相对「用户看到的画面」算的。
      work = await _prepareWork();
      final w = work.width;
      final h = work.height;
      final long = w > h ? w : h;
      final scale = long > longSide ? longSide / long : 1.0;
      final sw = (w * scale).round();
      final sh = (h * scale).round();
      final small = scale >= 1.0 ? work : await _resizeForDetect(work, sw, sh);
      final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (small != work) small.dispose();
      if (data == null) return null;
      final rgba =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);

      // 分割走单独一路高分辨率图：模型输出固定 256，640→256 时细边界
      // 已经被压掉一截；1280 只在分割这一步多花一次缩放，不拖慢人脸点。
      // 图本身不超过 1280 时直接复用 rgba，不再复制一份。
      ui.Image? segWork;
      Uint8List? segRgba;
      var segW = sw;
      var segH = sh;
      try {
        const segLong = 1280.0;
        if (long > segLong) {
          final ss = segLong / long;
          segW = (w * ss).round();
          segH = (h * ss).round();
          segWork = await _resizeForDetect(work, segW, segH);
          final sd = await segWork.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (sd != null) {
            segRgba = sd.buffer.asUint8List(sd.offsetInBytes, sd.lengthInBytes);
          }
        } else {
          segRgba = rgba;
        }
      } finally {
        segWork?.dispose();
      }

      final p = await MediaBridge.detectPortrait(
        rgba,
        sw,
        sh,
        segRgba: segRgba,
        segW: segW,
        segH: segH,
      );
      if (p != null) {
        _portrait = p;
        _portraitAspect = sw / sh;
        _portraitDoc = _doc;
      }
      debugPrint('[perc] face=${p?.facePoints.length ?? 0} '
          'pose=${p?.pose.length ?? 0} seg=${p?.seg?.length ?? 0} '
          'blend=${p?.blendshapes.length ?? 0}');
      return p;
    } catch (e) {
      debugPrint('[perc] failed: $e');
      return null;
    } finally {
      final img = work;
      if (img != null && img != _previewImage) img.dispose();
    }
  }

  /// 有缓存就用缓存，否则真跑一次。
  ///
  /// 缓存键就是文档本身：裁剪、旋转、镜头校正任何一项变了，画面坐标系
  /// 就变了，必须重算。文档没变还去重跑，用户会看到「点重新识别，转两秒
  /// 圈，结果一模一样」。
  Future<PortraitAnchor?> _cachedOrRunPerception({bool force = false}) async {
    if (!force) {
      final cached = _portrait;
      if (cached != null && identical(_portraitDoc, _doc)) return cached;
    }
    return _runPerception();
  }


  /// 人脸检测：全自动，用户不必点任何按钮。
  ///
  /// 结果写进内存里的 [_autoFace]，**不写文档也不记历史**——「这张照片
  /// 有人脸」不是一次编辑。着色器通过 [_renderDoc] 拿到它，导出同理；
  /// 只有用户真的推了五官滑杆，锚点才会跟着参数一起落进文档。
  ///
  /// 顺手把身形锚点也填上：同一次推理已经给出了 33 个身体点，不写等于
  /// 白扔——用户随后切到身形面板就不用再等一遍转圈。
  ///
  /// [silent] 用于打开照片时的那一轮：那时用户还在看画面，不该弹提示。
  Future<void> _detectFace({bool silent = false, bool force = false}) async {
    if (_faceBusy) return;
    debugPrint('[face] detect start silent=$silent force=$force');
    setState(() => _faceBusy = true);
    try {
      final p = await _cachedOrRunPerception(force: force);
      if (!mounted) return;
      _faceTried = true;
      final anchor = p?.asFace(aspect: _portraitAspect);
      // 位移场要的 24 个地标：从同一份 478 点里压出来，不额外跑推理。
      final features = p == null ? null : FaceFeatures.from(p);
      if (features != null && features.isValid) {
        setState(() => _autoFeatures = features);
      }
      // 身体的线一起收下。注意这里**不写文档**：身形锚点只在用户进身形
      // 面板或推身形滑杆时才需要落盘，提前写会平白多一条历史。
      final body = p?.asBody();
      if (body != null) {
        _bodyTried = true;
        setState(() => _autoBody = body);
      }
      // 分割掩码：磨皮/匀肤/美白/肤色冷暖 + 背景虚化/头发柔顺/衣服平整
      // 全都吃这一张。重新识别时一并重建，避免掩码与当前照片错位。
      //
      // 只降采样一次，得到类别图；纹理由它生成。这样「落盘的那份」和
      // 「渲染的那份」永远同源——分别算两遍迟早会出现「看起来一样、
      // 导出却差一档」。
      final grid = p?.segReduced();
      final seg = await SegMask.toImage(grid);
      if (!mounted) return;
      final oldSeg = _segImage;
      setState(() {
        _autoSegGrid = grid;
        _segImage = seg;
      });
      // 上一帧的绘制指令可能还引用着旧纹理，等这一帧走完再放。
      if (oldSeg != null && oldSeg != seg) {
        WidgetsBinding.instance.addPostFrameCallback((_) => oldSeg.dispose());
      }

      // 瑕疵检测：R 痘 / G 斑 / B 亮斑。
      //
      // 用**工作图**而不是渲染结果：检测必须跟调整无关，否则「美白拉满」
      // 之后痘变淡，再点一次「重新识别」就什么都找不到了。特征不可信
      // （没正脸）时不跑——全图检测会把背景纹理当痘。
      final work = _workImage;
      if (work != null && features != null && features.isValid) {
        // 语义掩码只在「工作图与原图几何一致」时才能喂给检测：类别图是
        // 按原图存的，一旦裁过 / 转过 / 拉过透视，格子就对不上了，
        // 错位的掩码会把整块头发当成皮肤。宁可退回「只用颜色判据」，
        // 也不要用一张错位的图——那种错是按区域整片错的，最难看出原因。
        final segForLines =
            _doc.crop.isIdentity ? (_doc.segGrid ?? _autoSegGrid) : null;
        final field = await BlemishField.detect(
            image: work, face: features, segGrid: segForLines);
        if (!mounted) return;
        final oldBlemish = _blemishImage;
        setState(() {
          _blemishImage = field?.texture;
          _blemishSpots = field?.spots ?? const [];
        });
        if (oldBlemish != null && oldBlemish != _blemishImage) {
          WidgetsBinding.instance
              .addPostFrameCallback((_) => oldBlemish.dispose());
        }
        // 分类计数一起打：真机上「祛斑零效果」就是靠「216 处全在 R」
        // 这一行认出来的——只看总数看不出通道空了。
        debugPrint('[face] blemish spots=${_blemishSpots.length} '
            'R=${_blemishSpots.where((s) => s.channel == 0).length} '
            'G=${_blemishSpots.where((s) => s.channel == 1).length} '
            'B=${_blemishSpots.where((s) => s.channel == 2).length} '
            'L=${_blemishSpots.where((s) => s.isLine).length}');

        // 牙齿掩码：同一份工作图、同一份内唇四点。闭嘴、侧脸、嘴被挡住
        // 都会返回 null，那时「牙齿」自己退回椭圆判据——比画错地方好。
        final tooth = await ToothField.detect(image: work, face: features);
        if (!mounted) return;
        final oldTooth = _toothImage;
        setState(() => _toothImage = tooth?.texture);
        if (oldTooth != null && oldTooth != _toothImage) {
          WidgetsBinding.instance
              .addPostFrameCallback((_) => oldTooth.dispose());
        }
        debugPrint('[face] tooth coverage=${tooth?.coverage}');

        // 妆区图：纯几何，每次识别都重算（几毫秒）。它跟着特征走，
        // 不做「用到才算」——口红、腮红、眼影、祛妆、唇纹五处都要它。
        final makeup = await MakeupField.build(face: features);
        if (!mounted) return;
        final oldMakeup = _makeupImage;
        setState(() => _makeupImage = makeup?.texture);
        if (oldMakeup != null && oldMakeup != _makeupImage) {
          WidgetsBinding.instance
              .addPostFrameCallback((_) => oldMakeup.dispose());
        }
        debugPrint('[face] makeup coverage=${makeup?.coverage}');

        // 纹路图：跑一次 DoG，比较贵，所以只在九项祛纹里有一根非零时
        // 才算。原来是「打开就检测」，实测一张 4000px 的图要多等 300ms，
        // 而九成照片根本不用祛纹。
        final wantWrinkle = AdjustSchema.params
            .where((p) => _isWrinkleKey(p.key))
            .any((p) => _doc.adjustments.get(p.key).abs() > 0.5);
        final wrinkle = wantWrinkle
            ? await WrinkleField.detect(image: work, face: features)
            : null;
        if (!mounted) return;
        final oldWrinkle = _wrinkleImage;
        setState(() => _wrinkleImage = wrinkle?.texture);
        if (oldWrinkle != null && oldWrinkle != _wrinkleImage) {
          WidgetsBinding.instance
              .addPostFrameCallback((_) => oldWrinkle.dispose());
        }
        debugPrint('[face] wrinkle coverage=${wrinkle?.coverage}');
      }
      debugPrint('[face] anchor=$anchor body=${body?.coverage}');
      if (anchor == null) {
        if (!silent) _onFeedback('没识别到正脸，可点「手动指定」自己点两只眼睛');
        return;
      }
      // 手动定位过的锚点是用户亲手摆的：后台那一轮（silent）不该动它。
      final existing = _doc.face;
      setState(() => _autoFace = anchor);
      // 地标变了，面部位移场必须重烘——这条路径不经过 _apply，不显式
      // 调一次的话「点重新识别」之后脸还是按上一张的位置在变形。
      _scheduleBrush();
      if (existing != null && silent) {
        // 打开照片这一轮只更新内存缓存。文档里已经有定位（手点过，或上次
        // 推五官时写过），后台任务悄悄改掉会让用户以为「照片自己跑了」。
        return;
      }
      if (existing != null) {
        // 用户主动点了「重新识别」：换掉文档里那份，记一条历史。
        _apply(_doc.copyWith(face: anchor), historyLabel: 'AI 重新识别人脸');
      } else {
        // 预览与直方图都要按新锚点重画。
        _scheduleStats();
      }
      if (!silent) _onFeedback('AI 已识别人脸');
    } catch (e) {
      debugPrint('[face] detect failed: $e');
      if (mounted && !silent) _onFeedback('人脸识别失败：$e');
    } finally {
      if (mounted) setState(() => _faceBusy = false);
    }
  }

  /// 把图缩到指定尺寸，给 [FaceDetector] 用。
  Future<ui.Image> _resizeForDetect(ui.Image src, int w, int h) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      src,
      Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final pic = recorder.endRecording();
    final img = await pic.toImage(w, h);
    pic.dispose();
    return img;
  }

  /// 手点定位：第一次点记左眼，第二次点算右眼并落锚点。
  ///
  /// 两点水平摆着最理想，但允许歪——眼距按实际两点距离算，五官按
  /// 「连线的中点 + 水平基准」外推，稍微歪头也能用。
  void _pickFacePoint(StrokePoint p) {
    if (_facePickStage <= 0) return;
    final first = _facePickFirst;
    if (first == null) {
      setState(() {
        _facePickFirst = Offset(p.x, p.y);
        _facePickStage = 2;
      });
      _onFeedback('再点一下另一只眼睛');
      return;
    }
    // 眼距要按**短边**归一化，得知道当前画面的宽高比。
    final ref = _workImage ?? _previewImage;
    final aspect = ref == null || ref.height == 0
        ? 1.0
        : ref.width / ref.height;
    final a = FaceAnchor.fromEyes(first, Offset(p.x, p.y), aspect: aspect);
    setState(() {
      _facePickStage = 0;
      _facePickFirst = null;
    });
    if (!a.isValid) {
      _onFeedback('两点离得太近，请重试');
      return;
    }
    _apply(_doc.copyWith(face: a), historyLabel: '手点定位人脸');
    // 手点之后以文档里的为准，内存里那份自动结果就不必留着了——
    // 两份同时在场，下次「重新识别」容易把用户手摆的位置覆盖掉。
    setState(() {
      _autoFace = null;
      _faceTried = true;
    });
    _onFeedback('已定位人脸');
  }

  /// 自动吸附四角：找画面里的四条边求交点，填进四点透视并进入调整态。
  ///
  /// 吸附失败**不改动任何东西**：宁可不做，也不要给一个歪四边形——
  /// 那会把画面拉成看不出原样的梯形，用户还得自己找回来。
  Future<void> _autoSnapQuad() async {
    ui.Image? work;
    try {
      // 用与预览完全同一套 spec 渲染一张（可能带旋转 / 角度），
      // 否则角点坐标会和用户看到的画面差一次旋转。
      work = await _prepareWork();
      final data = await work.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) {
        _onFeedback('读取画面失败');
        return;
      }
      final rgba =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final res = LineDetector.detectQuad(
        rgba: rgba,
        width: work.width,
        height: work.height,
      );
      if (!res.ok) {
        _onFeedback(res.failure ?? '没找到可用的边框');
        return;
      }
      setState(() => _quadAdjusting = true);
      _apply(
        _doc.copyWith(
          crop: _doc.crop.copyWith(
            corners: res.corners,
            perspectiveV: 0,
            perspectiveH: 0,
          ),
        ),
        historyLabel: '自动吸附四角',
      );
      _scheduleWork();
      _onFeedback('已吸附四条边，可拖动四角微调后点「完成调整」');
    } catch (e) {
      _onFeedback('吸附失败：$e');
    } finally {
      final img = work;
      // 只有不是预览原图的那一份才需要释放（_prepareWork 可能直接返回它）。
      if (img != null && img != _previewImage) img.dispose();
    }
  }

  /// 进入四点调整态：预览退回未变形的画面，露出可拖的四角。
  void _startQuadEditing() {
    setState(() => _quadAdjusting = true);
    _scheduleWork();
    _onFeedback('拖动画面四角框住要拉正的区域，松手即生效');
  }

  /// 松手提交草稿：写进编辑文档，但**保持调整态**。
  ///
  /// 校一栋建筑往往要连续拖两个甚至四个角，若每松手一次就退出，用户得
  /// 反复点「调整四角」。调整期间预览一直是未变形的画面，点「完成」才
  /// 切成拉正结果，并只记一条历史（而不是每个角一条）。
  void _commitQuad(List<ui.Offset> pts) {
    if (!CropSpec.isValidQuad(pts)) return;
    _apply(_doc.copyWith(
      crop: _doc.crop.copyWith(
        corners: pts,
        perspectiveV: 0,
        perspectiveH: 0,
      ),
    ));
  }

  /// 结束调整：显示拉正后的画面，并把整轮调整记成一条历史。
  void _finishQuadEditing() {
    if (!_quadAdjusting) return;
    setState(() => _quadAdjusting = false);
    _scheduleWork();
    _commitHistory('四点透视校正');
  }

  Widget _buildCropBody() {
    final preview = _previewImage;
    if (preview == null) return const SizedBox();
    // 旋转次数要原样传给面板：按比例算裁剪框和渲染用的是同一套
    // rotW / rotH（见 CropRatios.viewAspectOf），少传一次就会错位。
    final turns = _doc.crop.quarterTurns % 4;
    return SingleChildScrollView(
      child: CropControls(
        crop: _doc.crop,
        srcSize: Size(preview.width.toDouble(), preview.height.toDouble()),
        quarterTurns: turns,
        onChanged: (c) {
          // 切回滑块校正 / 复位 / 关闭四点都会清掉 corners，
          // 这时不能继续停在「显示未变形画面」的调整态。
          if (_quadAdjusting && !c.hasQuad) _quadAdjusting = false;
          _apply(_doc.copyWith(crop: c));
          _scheduleWork();
        },
        onFeedback: _onFeedback,
        onCommit: () => _commitHistory('裁剪 / 旋转'),
        onAutoLevel: () => _autoStraighten(vertical: false),
        onAutoVertical: () => _autoStraighten(vertical: true),
        onQuadEditing: _startQuadEditing,
        onAutoQuad: _autoSnapQuad,
        onFinishQuad: _finishQuadEditing,
        quadAdjusting: _quadAdjusting,
      ),
    );
  }

  Widget _buildHistoryBody() {
    final history = _record.history;
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            itemCount: history.length,
            itemBuilder: (context, i) {
              final entry = history[i];
              final current = i == _record.historyIndex;
              final future = _record.historyIndex >= 0 &&
                  i > _record.historyIndex;
              final ink = appTheme.selectedInk;
              return GestureDetector(
                onTap: () => _jumpTo(i),
                child: Container(
                  // 最小高度：大字体时这一行要能自己长高。
                  constraints: const BoxConstraints(minHeight: 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color:
                        current ? appTheme.selectedFill : Colors.transparent,
                    borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 6),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        current ? Icons.radio_button_checked : Icons.circle,
                        size: current ? 12 : 7,
                        color: current ? ink.text : appTheme.faint,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          entry.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: future
                                ? appTheme.faint
                                : current
                                    ? ink.text
                                    : _kText,
                            fontSize: 11.5,
                            fontWeight: current
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                      Text(
                        '${entry.time.hour.toString().padLeft(2, '0')}:'
                        '${entry.time.minute.toString().padLeft(2, '0')}',
                        style: TextStyle(
                            color: current ? ink.faint : _kSub, fontSize: 10),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (_record.versions.isNotEmpty)
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(34),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _record.versions.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final v = _record.versions[i];
                return GestureDetector(
                  onTap: () => _applyVersion(v),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: appTheme.chip,
                      borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 14),
                      border: Border.all(
                          color: appTheme.border, width: 0.8),
                    ),
                    child: Text(v.name,
                        style: TextStyle(
                            color: _kSub, fontSize: 10.5)),
                  ),
                );
              },
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _restoreOriginal,
            icon: const Icon(Icons.restore_page, size: 15),
            label: const Text('一键还原为原图',
                style: TextStyle(fontSize: 11)),
            style: _smallButtonStyle(),
          ),
        ),
      ],
    );
  }

  /// 底部模块栏（预设 / 光线 / … / 历史记录）。
  ///
  /// 具体排布和「滚动位置不许丢」都在 [ModuleBar] 里，这里只负责把页面
  /// 状态（当前模块、有没有改过、点哪个）接上去。
  ///
  /// 外面这层 `KeyedSubtree` 不是多余的：面板收起时 Column 的 children
  /// 少一个，而面板和这条栏都是 `Container`，不带 key 就会**按下标互相
  /// 顶替**——栏里的横向列表被重建，滚动位置归零（滑到「蒙版」点一下，
  /// 整条栏退回最左边）。和 [_buildPanel] 上那一个 key 配对使用。
  Widget _buildToolBar() {
    if (_portraitMode) return _buildPortraitBar();
    return KeyedSubtree(
      key: const ValueKey('camimg.moduleBar.slot'),
      child: ModuleBar(
        items: moduleBarItems,
        height: _toolBarH,
        selected: _module,
        expanded: _panelExpanded,
        titleOf: _moduleTitle,
        iconOf: _moduleIcon,
        editedOf: _hasEdits,
        onTap: _selectModule,
      ),
    );
  }

  /// 身形工作区的面板：一行检测状态 + 当前分类的滑杆。
  ///
  /// 「拉不动」和「没这个功能」在用户眼里是一回事，所以拿不到锚点或者
  /// 拿不到裆线时，滑杆**置灰**并在状态行写清原因，而不是让它空转。
  /// 身形检测状态：一行说明 + 右侧「重新识别」。
  Widget _bodyStatusRow() {
    final anchor = _effectiveBody;
    final ok = anchor != null && anchor.isValid;

    final String title;
    final String sub;
    if (_bodyBusy) {
      title = '正在分析身形…';
      sub = '找肩线、腰线与裆线';
    } else if (ok) {
      // 报「线落在画面第几成」而不是「宽多少」：手臂垂在身体两侧，
      // 腰那一行的总宽比肩线还宽（实测 34% vs 24%），写宽会让人以为
      // 算反了。落点百分比同时是这几根线的调试尺子。
      final sh = (anchor.shoulderY * 100).round();
      final wa = (anchor.waistY * 100).round();
      title = '✓ 已定位身形 · ${anchor.coverage == 'full' ? '全身' : '半身'}';
      sub = anchor.coverage == 'full'
          ? '肩线 $sh% · 腰线 $wa% · 裆线 ${(anchor.crotchY * 100).round()}% 处'
          : '肩线 $sh% · 腰线 $wa% · 没拍到脚，腿类不可用';
    } else {
      title = '没识别到人体轮廓';
      sub = '背景越干净越准；换张半身或全身照再试';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ok ? _kText : _kAccent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _kSub, fontSize: 10),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (_bodyBusy)
            const SizedBox(
              width: 62,
              height: 26,
              child: Center(
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            _faceButton('重新识别', () => _detectBody(force: true)),
        ],
      ),
    );
  }

  /// 画面右下角的人像入口。
  ///
  /// 底色固定半透明黑：它浮在**照片**上，不跟主题走——任何主题下照片的
  /// 明暗都不确定，只有黑白叠色能保证 4.5:1。
  Widget _portraitEntry() {
    final face = _effectiveFace;
    final hasFace = face != null && face.isValid;
    final edited = _groupChanged(AdjustGroup.beauty);
    return GestureDetector(
      onTap: _enterPortrait,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.58),
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.face_retouching_natural,
                size: 15, color: Colors.white),
            const SizedBox(width: 5),
            const Text('人像',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
            if (edited) ...[
              const SizedBox(width: 4),
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: appTheme.highlight,
                  shape: BoxShape.circle,
                ),
              ),
            ],
            // 已识别人脸的小绿点：不进人像也知道「这台设备认得这张脸」。
            if (hasFace && !edited) ...[
              const SizedBox(width: 5),
              Container(
                width: 5,
                height: 5,
                decoration: const BoxDecoration(
                  color: Color(0xFF57C98A),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 人像工作区的底部栏：左边退出，右边三个分类。
  ///
  /// 这条栏和调整模块栏**占同样的高度**，进出人像时预览区不跳。
  /// 分类用大胶囊而不是一排图标：人像下每类只有三到六个滑杆，用户在这里
  /// 来回切的次数比在模块栏里多，手指要够得着。
  Widget _buildPortraitBar() {
    final t = appTheme;
    final bg = t.glass ? t.surface.withValues(alpha: 0.78) : t.bar;
    final ink = t.inkOn(bg);

    return Container(
      height: _toolBarH,
      decoration: BoxDecoration(
        color: bg,
        border: t.hardEdges
            ? Border.all(color: t.border, width: 0.8)
            : Border(top: BorderSide(color: t.line, width: 0.6)),
        borderRadius: t.radius > 8
            ? BorderRadius.vertical(top: Radius.circular(t.radius))
            : null,
        boxShadow: t.layout == AppLayout.soft
            ? [BoxShadow(color: t.text.withValues(alpha: 0.08), blurRadius: 14)]
            : null,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          // 退出只留图标：分类从三个变成五个之后，「调整」两个字占的那
          // 二十多 dp 正好是最后一个分类被挤出屏幕的分界线。
          GestureDetector(
            onTap: _exitPortrait,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 8),
                border: Border.all(color: t.line, width: 0.8),
              ),
              child:
                  Icon(Icons.arrow_back_ios_new, size: 12, color: ink.subtext),
            ),
          ),
          const SizedBox(width: 6),
          // 十三个分类**横滑**，不再均分剩余宽度。
          //
          // 均分只在「五个分类」时成立：分类一多，每一格被压到二三十 dp，
          // 四个字的「面部重塑」会被折成两行再被栏高裁掉。像素蛋糕那条
          // 横条也是滑的，不是挤的——用户滑动找分类比逐个读小字便宜。
          Expanded(
            child: SingleChildScrollView(
              // 进出人像时整条底栏换类型（模块栏 ↔ 人像分类栏），元素必然
              // 重建；把滑到哪记在存储桶里，回来时还停在原处，不会「唰」
              // 地退回最左边。
              key: const PageStorageKey<String>('camimg.portraitBar'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Row(
                children: [
                  for (var i = 0; i < portraitGroups.length; i++)
                    Center(child: _portraitTabChip(i, bg)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _portraitTabChip(int i, Color bg) {
    final selected = _portraitTab == i;
    // 与模块栏同一条规则：选中态不能用 selectedColors，那是给浅底配的，
    // 压到深色工具栏上整块会消失。
    final color = selected
        ? readableOn(appTheme.highlight, bg, min: 4.5)
        : appTheme.inkOn(bg).subtext;
    final g = portraitGroups[i];
    return GestureDetector(
      onTap: () {
        if (_portraitTab == i) return;
        // 换一级分类时二级下标归零：脸型的「第 2 层」和身形的「第 2 层」
        // 完全不是一回事，记住上一个只会让人一进来看到莫名其妙的滑杆。
        // 选中项同样归零，否则会从上一个分类的某一项上继续——[_portraitSelected]
        // 会回退到这一组的第一项，但那是兜底，不该当正常路径。
        setState(() {
          _portraitTab = i;
          _portraitSub = 0;
          _portraitItem = null;
          _portraitSide = 0;
        });
        if (g.isPreset) {
          _onFeedback('人像预设 · ${beautyStyles.length} 档');
          return;
        }
        if (g.isNested) {
          // 二级分类要说到当前那一段，不能算成「0 项」。
          _onFeedback('${g.title} · ${g.subTabs.first.title}');
          // 人脸那一轮已经顺带填过身体锚点；只有它没填上（照片里没正脸、
          // 或上一次检测失败）时这里才补一次，避免每次点都重跑推理。
          if (i == _portraitBodyTab && !_bodyTried && !_bodyBusy) {
            _detectBody(silent: true);
          }
        } else {
          _onFeedback('${g.title} · ${g.keys.length} 项');
        }
      },
      behavior: HitTestBehavior.opaque,
      // 圆形图标 + 下方两到四个字，与项行同一种形状。
      //
      // 之前是「图标 + 文字」横排的胶囊：五个分类时成立，十三个分类就
      // 只能靠缩小字号，而「面部重塑」四个字缩到 10 号也还是比别的宽。
      // 竖排之后每一格宽度固定，滑动时不会一段宽一段窄。
      child: Container(
        width: 62,
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected
                    ? appTheme.highlight.withValues(alpha: 0.18)
                    : Colors.transparent,
                border: Border.all(
                    color: selected ? appTheme.highlight : Colors.transparent,
                    width: 0.9),
              ),
              child: Icon(g.icon, size: 15, color: color),
            ),
            const SizedBox(height: 2),
            Text(
              g.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _moduleIcon(_Module m) => switch (m) {
        _Module.presets => Icons.auto_awesome_outlined,
        _Module.light => Icons.brightness_6_outlined,
        _Module.color => Icons.palette_outlined,
        _Module.effects => Icons.tune,
        _Module.detail => Icons.zoom_in,
        _Module.beauty => Icons.face_retouching_natural,
        _Module.heal => Icons.healing,
        _Module.liquify => Icons.waves,
        // show_chart 自带一个右上角圆点，和「已改动」标记点完全重叠，
        // 换一条没圆点的折线，标记点才有地方站。
        _Module.curve => Icons.ssid_chart,
        _Module.crop => Icons.crop,
        _Module.mask => Icons.blur_on,
        _Module.optics => Icons.camera_alt,
        _Module.calibration => Icons.colorize_outlined,
        _Module.history => Icons.history,
      };
}

class _MenuItem extends StatelessWidget {
  const _MenuItem(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(color: _kText, fontSize: 12.5));
}

class _OriginalBadge extends StatelessWidget {
  const _OriginalBadge();
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Text('原图',
          style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600)),
    );
  }
}
