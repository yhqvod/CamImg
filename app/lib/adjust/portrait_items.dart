import 'package:flutter/material.dart' show IconData, Icons;

/// 人像参数在「项行」里的图标。
///
/// **为什么要单开一张表。** 像素蛋糕那一类 App 的人像面板不是「一屏滑杆」，
/// 而是一行**圆形图标 + 两个字的项名**：用户先认出「祛黑眼圈」这四个字，
/// 再点它出滑杆。图标不是装饰，它是这一行能被一眼扫过的原因——纯文字排
/// 十几个，视线要一行行读完。
///
/// 图标**放在数据层**，不放在页面里按下标配：按下标配图标的写法只要有人
/// 调换一次顺序，整行图标就错位，而且不报错（这个坑项目里已经踩过两次：
/// 分类图标整体错位、面部子类标题串味）。
///
/// [portraitItemIcon] 对未知键回退到 [Icons.tune] 而不是抛异常：以后加参数
/// 忘了配图标，界面上会出现一个通用旋钮，但不该整页崩。
const Map<String, IconData> portraitItemIcons = {
  // ——— 皮肤美化：一项一种「手法」，不是一项一种「部位」———
  'beautyAuto': Icons.auto_awesome,
  'skinSmooth': Icons.blur_on,
  // 磨皮的两档用「纹理 / 色阶」而不是再放两个模糊图标：它们改的是
  // 磨完之后的样子，不是「磨得更狠」。
  'skinDetail': Icons.texture,
  'skinLevel': Icons.blur_linear,
  'skinEven': Icons.gradient,
  'skinWhiten': Icons.light_mode_outlined,
  'skinWarm': Icons.thermostat,

  // ——— 祛除瑕疵、祛纹：都是「抹掉一块不该在的东西」———
  'blemish': Icons.healing,
  'blemishSpot': Icons.blur_on,
  'blemishShine': Icons.remove_circle_outline,
  // 线状的两项用「波形 / 粘合」而不是「圆点」：图标本身要说出
  // 「这不是一颗痘，是一条」。按下标兜底会把这三个塞进相邻项的图标上，
  // 所以这张表必须齐。
  'blemishVein': Icons.show_chart,
  'blemishTape': Icons.linear_scale,
  'redEye': Icons.visibility_outlined,
  // 眼镜反光用「挡光的镜片」而不是再一个眼睛图标：同组里已经有两个眼睛了。
  'glassGlare': Icons.remove_red_eye_outlined,
  'darkCircle': Icons.nightlight_outlined,
  'nasolabial': Icons.leak_remove,
  'eyeSocket': Icons.brightness_2_outlined,
  'faceFlat': Icons.layers_outlined,

  // ——— 丰盈提拉：把阴影提起来，不动轮廓 ———
  'sculpt': Icons.contrast,
  'cheekbone': Icons.brightness_1_outlined,
  'foreheadFull': Icons.crop_portrait,
  'cheekFull': Icons.face_retouching_natural,
  'chinFull': Icons.change_history,

  // ——— 牙齿 / 表情 ———
  'teethWhite': Icons.sentiment_satisfied,
  'smile': Icons.emoji_emotions_outlined,

  // ——— 面部重塑 · 脸型 ———
  'slimFace': Icons.face,
  'faceWidth': Icons.swap_horiz,
  'faceLength': Icons.swap_vert,
  'jawSlim': Icons.architecture,
  'vFace': Icons.filter_center_focus,
  'chinLength': Icons.vertical_align_bottom,
  'chinPoint': Icons.details,
  'temples': Icons.crop_free,
  'midFace': Icons.center_focus_weak,
  'foreheadWidth': Icons.crop_16_9,
  'foreheadHeight': Icons.height,

  // ——— 眼部美化 ———
  'bigEyes': Icons.visibility,
  'eyeHeight': Icons.unfold_more,
  'eyeWidth': Icons.unfold_less,
  'eyeTilt': Icons.trending_up,
  'eyeUnderLid': Icons.remove,
  'pupilSize': Icons.brightness_1,
  'eyeDistance': Icons.horizontal_distribute,
  'eyeInnerCorner': Icons.first_page,
  'eyeOuterCorner': Icons.last_page,
  'eyePosition': Icons.vertical_align_center,
  'brightEyes': Icons.flare,

  // ——— 鼻子 ———
  'noseSlim': Icons.air,
  'noseBridge': Icons.straighten,
  'noseLength': Icons.south,
  'noseTipSize': Icons.adjust,
  'noseTipHeight': Icons.north,
  'noseBase': Icons.arrow_upward,

  // ——— 嘴唇 ———
  'lipThick': Icons.favorite_border,
  'lipUpper': Icons.keyboard_arrow_up,
  'lipLower': Icons.keyboard_arrow_down,
  'lipPeak': Icons.line_weight,
  'lipWidth': Icons.width_normal,
  'mouthPosition': Icons.drag_handle,
  'philtrum': Icons.more_vert,

  // ——— 眉眼 ———
  'browThick': Icons.horizontal_rule,
  'browDistance': Icons.space_bar,
  'browTilt': Icons.show_chart,
  'browHeight': Icons.vertical_align_top,
  'browLength': Icons.timeline,

  // ——— 美妆 ———
  'browTint': Icons.brush,
  'browArch': Icons.gesture,
  'browWeight': Icons.strikethrough_s,
  'browTone': Icons.palette_outlined,
  'blush': Icons.bubble_chart,
  'lipTint': Icons.colorize,
  'lipHue': Icons.color_lens_outlined,

  // ——— 身体塑形 ———
  'bodyAuto': Icons.accessibility_new,
  'waistLength': Icons.vertical_split,
  'slimNeck': Icons.vertical_align_center,
  'neckLength': Icons.height,
  'swanNeck': Icons.spa,
  'rightShoulder': Icons.horizontal_rule,
  'shoulderWidth': Icons.open_in_full,
  'smallHead': Icons.face_outlined,
  'slimWaist': Icons.compress,
  'slimArm': Icons.back_hand,
  'slimThigh': Icons.directions_walk,
  'slimShank': Icons.airline_seat_legroom_normal,
  'lengthenLeg': Icons.open_in_full,
  'legThigh': Icons.straighten,
  'legShank': Icons.linear_scale,
  'heighten': Icons.expand,

  // ——— 背景环境 ———
  'bgBlur': Icons.blur_circular,
  'bgFocus': Icons.center_focus_strong,
  'hairSmooth': Icons.waves,
  'clothSmooth': Icons.checkroom,

  // ——— 祛纹九项：按「纹在哪儿」配图标，不按「祛纹」重复九次 ———
  'foreheadLine': Icons.horizontal_rule,
  'glabellaLine': Icons.vertical_align_center,
  'crowFeet': Icons.unfold_more,
  'noseLine': Icons.remove,
  'cheekLine': Icons.expand_less,
  'perioralLine': Icons.blur_circular,
  'marionetteLine': Icons.south_east,
  'neckLine': Icons.repeat,
  'lipLine': Icons.density_medium,

  // ——— 换背景 ———
  'bgSwap': Icons.wallpaper,
  'bgHue': Icons.palette_outlined,
  'bgBright': Icons.brightness_6,
  'bgShadow': Icons.brightness_3,
  'bgEdge': Icons.crop_free,

  // ——— 妆容 ———
  'eyeShadow': Icons.gradient,
  'eyeShadowHue': Icons.color_lens_outlined,
  'eyeLiner': Icons.border_color,
  'lashLine': Icons.auto_fix_normal,
  'contactLens': Icons.circle_outlined,
  'contactHue': Icons.donut_large,
  'aegyoSal': Icons.wb_sunny_outlined,
  'contour': Icons.filter_drama,
  'freckleArt': Icons.grain,
  'lipGloss': Icons.water_drop,

  // ——— 眼睛增强 ———
  'eyeWhite': Icons.circle,
  'irisFix': Icons.radio_button_checked,
  'doubleLid': Icons.architecture,
  'catchLight': Icons.star_border,
  'catchAngle': Icons.threesixty,

  // ——— 牙齿 ———
  'teethAlign': Icons.format_align_justify,
  'teethEdge': Icons.border_outer,
  'teethSpot': Icons.healing_outlined,

  // ——— 头发 ———
  'hairPart': Icons.dehaze,
  'hairGloss': Icons.light_mode_outlined,
  'hairGray': Icons.auto_delete_outlined,
  'hairTone': Icons.format_paint,

  // ——— 衣物 ———
  'clothCrease': Icons.waves,
  'clothFine': Icons.texture,
  'clothSweat': Icons.water,
  'clothEdge': Icons.line_style,

  // ——— 祛妆 ———
  'removeMakeup': Icons.format_color_reset,
  'removeLip': Icons.brush,
  'removeEye': Icons.visibility_off_outlined,
  'removeBlush': Icons.looks_outlined,
  'removeBrow': Icons.short_text,

  // ——— v1.3.34 补缺口五项 ———
  // 光泽度用「镜头光晕」而不是又一个水滴：水滴在磨皮那里已经占着，
  // 同一行里出现两个水滴，用户分不出哪个是「更滑」哪个是「更亮」。
  'skinGloss': Icons.lens_outlined,
  // 眼袋用「月亮脸」的形态图标：它和黑眼圈（nightlight）是一对，但一个是
  // 细月牙（一片青影）、一个是圆月（一块鼓包）。
  'eyeBag': Icons.brightness_low_outlined,
  // 下颌线是「一条边」，双下巴是「一块往下掉的肉」——用两个完全不同的
  // 形状，不靠文字也能区分。
  'jawLine': Icons.linear_scale,
  'doubleChin': Icons.south_east,
  // 发量：三层横线是「厚度」最直观的抽象（发丝一层层叠起来）。
  'hairFull': Icons.density_large,

  // ——— v1.3.35 换天空三项 ———
  // 「换天空」用云朵（不是 landscape：那个已经是整个「背景环境」的组图标，
  // 同一行里出现两个风景，用户分不出是「换整块背景」还是「只换天」）。
  'skyAmt': Icons.cloud_outlined,
  // 色调用调色盘：这一项改的就是「天的颜色」。浓度用不透明度图标，与
  // 「浓/淡」的语义对得上。
  'skyTone': Icons.palette_outlined,
  'skyDepth': Icons.opacity,

  // ——— 身体 ———
  'chestUp': Icons.arrow_upward,
  'chestFull': Icons.unfold_more_double,
  'hipUp': Icons.arrow_circle_up,
  'slimBody': Icons.compress,
};

/// 取一项的图标。未知键回退成通用旋钮。
IconData portraitItemIcon(String key) => portraitItemIcons[key] ?? Icons.tune;

/// 这一项「有没有被改过」——项行里用来把图标染色。
///
/// 判断依据是**值偏离默认值**，不是「用户点过没有」：撤销之后图标就该
/// 自己退回去。用 1e-6 而不是整数量化比较，因为滑杆是整数档、但一键档
/// 写进去的是手写浮点（例如磨皮 32.0 之于 32 是相等的，而 46.5 不是）。
bool portraitItemTouched(String key, double value, double def) =>
    (value - def).abs() > 1e-6;
