#include <flutter/runtime_effect.glsl>

// ============================================================
// CamImg 调整管线
// uniform float 顺序必须与 lib/adjust/adjust_schema.dart 的 params 严格一致：
// 槽位 0..1 = uSize，槽位 2..52 = 前 51 个调整参数；后来新增的参数统一
// 挂在末尾 142..158（见 AdjustSchema.tailBase），不插中间。
// ============================================================

uniform vec2 uSize;                   // 0,1

// —— 光线 ——
uniform float uExposure;              // 2
uniform float uContrast;              // 3
uniform float uHighlights;            // 4
uniform float uShadows;               // 5
uniform float uWhites;                // 6
uniform float uBlacks;                // 7

// —— 颜色 ——
uniform float uTemperature;           // 8
uniform float uTint;                  // 9
uniform float uVibrance;              // 10
uniform float uSaturation;            // 11
uniform float uGradeHueH;             // 12
uniform float uGradeSatH;             // 13
uniform float uGradeHueS;             // 14
uniform float uGradeSatS;             // 15
uniform float uGradeBalance;          // 16

// —— 混色：8 色 × 色相 / 饱和度 / 明亮度 ——
uniform float uHslRedH;               // 17
uniform float uHslOrangeH;            // 18
uniform float uHslYellowH;            // 19
uniform float uHslGreenH;             // 20
uniform float uHslAquaH;              // 21
uniform float uHslBlueH;              // 22
uniform float uHslPurpleH;            // 23
uniform float uHslMagentaH;           // 24
uniform float uHslRedS;               // 25
uniform float uHslOrangeS;            // 26
uniform float uHslYellowS;            // 27
uniform float uHslGreenS;             // 28
uniform float uHslAquaS;              // 29
uniform float uHslBlueS;              // 30
uniform float uHslPurpleS;            // 31
uniform float uHslMagentaS;           // 32
uniform float uHslRedL;               // 33
uniform float uHslOrangeL;            // 34
uniform float uHslYellowL;            // 35
uniform float uHslGreenL;             // 36
uniform float uHslAquaL;              // 37
uniform float uHslBlueL;              // 38
uniform float uHslPurpleL;            // 39
uniform float uHslMagentaL;           // 40

// —— 效果 ——
uniform float uTextureAmt;            // 41
uniform float uClarity;               // 42
uniform float uDehaze;                // 43
uniform float uVignette;              // 44
uniform float uVignetteFeather;       // 45
uniform float uGrain;                 // 46
uniform float uGrainSize;             // 47

// —— 细节 ——
uniform float uSharpen;               // 48
uniform float uNoiseReduction;        // 49
uniform float uColorNoise;            // 50

// —— 光学 ——
uniform float uChromatic;             // 51
uniform float uLensVignette;          // 52

// —— 3D LUT（.cube）附加 uniform，索引在 51 个调整参数之后 ——
uniform float uLutSize;               // 53：LUT 边长（未套用时为 0）
uniform float uLutStrength;           // 54：0–100
uniform float uLutEnabled;            // 55：是否套用

// —— 局部蒙版 0（沿用最早的槽位，保证索引不变）——
uniform float uMask0Mode;             // 56：0=关，1=线性，2=径向
uniform float uMask0Invert;           // 57：0/1
uniform float uMask0Strength;         // 58：0–100
uniform vec2 uMask0Center;            // 59,60
uniform float uMask0Angle;            // 61：角度（度）
uniform float uMask0Size;             // 62：线性=半宽，径向=半径（相对短边）
uniform float uMask0Feather;          // 63：径向羽化 0–100
uniform float uMask0Aspect;           // 64：径向长短轴比 0.2–1
uniform float uMask0Exposure;         // 65
uniform float uMask0Contrast;         // 66
uniform float uMask0Highlights;       // 67
uniform float uMask0Shadows;          // 68
uniform float uMask0Saturation;       // 69
uniform float uMask0Temperature;      // 70
uniform float uMask0Tint;             // 71

// —— 采样朝向 ——
// 72：0 = 输入是解码出来的图；1 = 输入是离屏渲染（toImage）产物，
// 纹理行序相反，采样时把 y 翻回来。只影响取色，不影响暗角/蒙版几何。
uniform float uFlipY;                 // 72

// —— 局部蒙版 1..3 ——
// 追加在 uFlipY 之后，各自 16 个槽位，字段含义与蒙版 0 完全一致。
// 之所以不用 uniform 数组，是因为运行效果编译器对数组的下标寻址支持
// 在不同后端上不一致，宁可多写几十行声明换一份「哪都能编译」的着色器。
uniform float uMask1Mode;             // 73
uniform float uMask1Invert;           // 74
uniform float uMask1Strength;         // 75
uniform vec2 uMask1Center;            // 76,77
uniform float uMask1Angle;            // 78
uniform float uMask1Size;             // 79
uniform float uMask1Feather;          // 80
uniform float uMask1Aspect;           // 81
uniform float uMask1Exposure;         // 82
uniform float uMask1Contrast;         // 83
uniform float uMask1Highlights;       // 84
uniform float uMask1Shadows;          // 85
uniform float uMask1Saturation;       // 86
uniform float uMask1Temperature;      // 87
uniform float uMask1Tint;             // 88

uniform float uMask2Mode;             // 89
uniform float uMask2Invert;           // 90
uniform float uMask2Strength;         // 91
uniform vec2 uMask2Center;            // 92,93
uniform float uMask2Angle;            // 94
uniform float uMask2Size;             // 95
uniform float uMask2Feather;          // 96
uniform float uMask2Aspect;           // 97
uniform float uMask2Exposure;         // 98
uniform float uMask2Contrast;         // 99
uniform float uMask2Highlights;       // 100
uniform float uMask2Shadows;          // 101
uniform float uMask2Saturation;       // 102
uniform float uMask2Temperature;      // 103
uniform float uMask2Tint;             // 104

uniform float uMask3Mode;             // 105
uniform float uMask3Invert;           // 106
uniform float uMask3Strength;         // 107
uniform vec2 uMask3Center;            // 108,109
uniform float uMask3Angle;            // 110
uniform float uMask3Size;             // 111
uniform float uMask3Feather;          // 112
uniform float uMask3Aspect;           // 113
uniform float uMask3Exposure;         // 114
uniform float uMask3Contrast;         // 115
uniform float uMask3Highlights;       // 116
uniform float uMask3Shadows;          // 117
uniform float uMask3Saturation;       // 118
uniform float uMask3Temperature;      // 119
uniform float uMask3Tint;             // 120

// 画笔权重纹理朝向：笔触是纯 CPU 栅格化 + decodeImageFromPixels 的解码图，
// 行序正常（恒 0）。单独留一个 uniform 是为了换渲染后端时只改 Dart 侧一个常量。
uniform float uBrushFlipY;            // 121

// —— 蒙版组合方式：0 = 相加（另起一组），1 = 相减，2 = 相交 ——
// 第 0 个恒按相加处理，这里仍然留着槽位，让四组声明保持对称、索引好数。
uniform float uMask0Combine;          // 122
uniform float uMask1Combine;          // 123
uniform float uMask2Combine;          // 124
uniform float uMask3Combine;          // 125

// —— 亮度范围蒙版：区间 [min, max] + 两侧过渡带宽度（都在 0–1 亮度尺度上）——
// 不启用时写 0 / 1 / 0，公式自然恒等于 1，其它形状的蒙版不受影响。
uniform float uMask0LumMin;           // 126
uniform float uMask0LumMax;           // 127
uniform float uMask0LumFeather;       // 128
uniform float uMask1LumMin;           // 129
uniform float uMask1LumMax;           // 130
uniform float uMask1LumFeather;       // 131
uniform float uMask2LumMin;           // 132
uniform float uMask2LumMax;           // 133
uniform float uMask2LumFeather;       // 134
uniform float uMask3LumMin;           // 135
uniform float uMask3LumMax;           // 136
uniform float uMask3LumFeather;       // 137

// —— 局部清晰度：复用第 1 步从原图算出的远邻细节（detailFar）——
uniform float uMask0Clarity;          // 138
uniform float uMask1Clarity;          // 139
uniform float uMask2Clarity;          // 140
uniform float uMask3Clarity;          // 141

// —— 尾段：后来补的 Lightroom 面板参数 ——
// 全部挂在 142 起的新槽位，前面 53..141 的 LUT / 蒙版槽位保持不动。
// 默认值必须让下面的公式退化成恒等变换，老照片才不会变样。
uniform float uGradeHueM;             // 142：颜色分级 · 中间调色相
uniform float uGradeSatM;             // 143：颜色分级 · 中间调浓度
uniform float uGradeLumH;             // 144：颜色分级 · 高光亮度
uniform float uGradeLumS;             // 145：颜色分级 · 阴影亮度
uniform float uGrainFrequency;        // 146：颗粒频率（50 = 原有颗粒密度）
uniform float uSharpenRadius;         // 147：锐化半径（1 = 原有 1 像素邻域）
uniform float uSharpenDetail;         // 148：锐化细节
uniform float uSharpenMasking;        // 149：锐化蒙版（只锐化边缘）
uniform float uColorNoiseDetail;      // 150：彩色降噪细节保留
uniform float uColorNoiseSmooth;      // 151：彩色降噪平滑度
uniform float uCalRedHue;             // 152：校准 · 红原色色相
uniform float uCalRedSat;             // 153：校准 · 红原色饱和度
uniform float uCalGreenHue;           // 154：校准 · 绿原色色相
uniform float uCalGreenSat;           // 155：校准 · 绿原色饱和度
uniform float uCalBlueHue;            // 156：校准 · 蓝原色色相
uniform float uCalBlueSat;            // 157：校准 · 蓝原色饱和度
uniform float uCalShadowTint;         // 158：校准 · 阴影色调

// —— 颜色范围蒙版：每个蒙版 4 个槽位，159 起 ——
// 只追加在尾段之后。默认值 lo=0 / hi=1 / feather=0 / satMin=0 等价于
// 「全色相通过」，且 mode != 5 时下面根本不读，老照片行为不变。
uniform float uMask0HueLo;            // 159：色相区间起
uniform float uMask0HueHi;            // 160：色相区间止
uniform float uMask0HueFeather;       // 161：色相过渡带
uniform float uMask0SatMin;           // 162：最低饱和度
uniform float uMask1HueLo;            // 163
uniform float uMask1HueHi;            // 164
uniform float uMask1HueFeather;       // 165
uniform float uMask1SatMin;           // 166
uniform float uMask2HueLo;            // 167
uniform float uMask2HueHi;            // 168
uniform float uMask2HueFeather;       // 169
uniform float uMask2SatMin;           // 170
uniform float uMask3HueLo;            // 171
uniform float uMask3HueHi;            // 172
uniform float uMask3HueFeather;       // 173
uniform float uMask3SatMin;           // 174

// —— 蒙版叠加预览：175 起 ——
// 选中蒙版时把它的覆盖范围染成一层半透明色，和 Lightroom 的蒙版覆盖显示
// 同一个思路。之所以放进着色器而不是用 Dart 画一层，是因为亮度范围 /
// 颜色范围蒙版的选区由像素本身决定，几何层根本画不出来；这里直接复用
// 上面算好的权重，屏幕上看到的染色范围就是实际生效范围，一分不差。
uniform float uMaskPeek;              // 175：0 = 关闭，1..4 = 显示第 n 个
// 染色分量拆成 3 个 float，不用 vec3：vec3 在 uniform 布局里通常按 vec4
// 对齐（占 4 个槽位），紧跟其后的 uniform 就有被顶偏一位的风险，而且这种
// 错位不报错、只表现为「滑杆在动、画面不变」。拆开后 175/176/177/178/179
// 全是紧挨的 float，与 Dart 侧的连续 setFloat 一一对应，不用去猜各家
// 驱动的对齐规则。
uniform float uMaskPeekR;             // 176
uniform float uMaskPeekG;             // 177
uniform float uMaskPeekB;             // 178

// 179：镜头畸变。负 = 拉直桶形（广角端向外鼓的直线），正 = 拉直枕形。
// 这是「按半径的径向缩放」，不是厂家标定的多项式模型：没有镜头库和标定
// 参数，做不出逐镜头精确校正，只能给一个能用手微调到满意的旋钮。
uniform float uLensDistort;           // 179

// —— 第三批（180 起）：人像美颜 ——
// 四项都只作用于肤色区域，权重由 skinWeight() 现算（R>G>B + 饱和度 +
// 亮度三重门限），所以拉满也不会把背景一起磨平。
// 默认 0 = 恒等变换，没开美颜的照片与旧版逐像素一致。
uniform float uBeautyAuto;            // 180：一键美颜（同时给磨皮/匀肤/美白）
uniform float uSkinSmooth;            // 181：磨皮（保边平滑）
uniform float uSkinEven;              // 182：匀肤（只压色度差）
uniform float uSkinWhiten;            // 183：美白

// —— 第四批（184 起）：五官与气色 ——
// 全部以人脸锚点为圆心定位。uFaceOn = 0 时整组关闭（没检测到脸），
// 于是「美颜面板拉满但没有脸」不会在风景照上乱涂。
uniform float uSlimFace;              // 184：瘦脸（几何）
uniform float uBigEyes;               // 185：大眼（几何）
uniform float uBrightEyes;            // 186：亮眼（眼白提亮 + 压血丝）
uniform float uDarkCircle;            // 187：黑眼圈（眼下阴影提亮）
uniform float uTeethWhite;            // 188：牙齿（嘴部去黄提亮）
uniform float uBlush;                 // 189：红润（两颊加血色）
uniform float uSculpt;                // 190：立体（T 区提亮 / 两侧压暗）
uniform float uSkinWarm;              // 191：肤色冷暖（-100..100）

// —— 第五批（192 起）：唇色 ——
// 口红只有「强度 + 色号」两个量：色号是连续滑杆而不是一堆色卡，
// 免得为了五个颜色写五套 uniform（也免得色卡选完不能微调）。
uniform float uLipTint;               // 192：口红强度（0..100）
uniform float uLipHue;                // 193：色号（-100 莓紫 .. 0 正红 .. +100 橘红）

// 人脸锚点（uFaceX / uFaceY / uFaceEye / uFaceOn）声明在第六批之后，
// 见下面「人脸锚点」那一段——槽位号就是声明顺序，不能提前。

// —— 第六批（194 起）：身体美型 ——
// 全部按「身形锚点」算（`AdjustSchema.bodyBase`）。锚点由原生侧从轮廓
// 剖面读出：背景色 → 前景掩码 → 逐行左右边界 → 肩（骤宽）/ 腰（最窄）/
// 臀（次宽），中轴出现缺口的那行就是裆线。uBodyCov = 0 时整段关闭：
// 没检测到轮廓就什么都不做，别在风景照上乱拉。
uniform float uBodyAuto;              // 194：塑形（-100 丰满 .. +100 纤细）
uniform float uWaistLength;           // 195：腰部长度（-100..100）
uniform float uSlimNeck;              // 196：瘦脖子
uniform float uNeckLength;            // 197：脖子长度（-100..100）
uniform float uSwanNeck;              // 198：天鹅颈（斜方肌下压）
uniform float uRightShoulder;         // 199：直角肩（肩头上提）
uniform float uShoulderWidth;         // 200：肩宽（-100 收窄 .. +100 拓宽）
uniform float uSmallHead;             // 201：小头
uniform float uSlimWaist;             // 202：瘦腰
uniform float uSlimArm;               // 203：瘦手臂
uniform float uSlimThigh;             // 204：瘦大腿
uniform float uSlimShank;             // 205：瘦小腿
uniform float uLengthenLeg;           // 206：长腿（最多 1.25 倍）
uniform float uLegThigh;              // 207：长腿里大腿的占比
uniform float uLegShank;              // 208：长腿里小腿的占比
uniform float uHeighten;              // 209：增高

// —— 第七批（210..220）：面部重塑 ——
//
// 这十一个 uniform **在着色器里只被「有没有改过」用到**：真正的几何
// 由 `face_warp.dart` 在 CPU 上算成一张位移场纹理（sampler 6）。
//
// 那为什么还留着声明？因为 uniform 的槽位就是**声明顺序**，删掉一个
// 声明，它后面的所有 uniform 会整体前移一位，Dart 侧按索引写值就全部
// 错位——而且不报错。留着它们，同时留一条降级路径：位移场拿不到
// （没有 478 点、或纹理还没烘好）时，瘦脸与大眼退回解析式实现。
uniform float uFaceWidth;             // 210：脸宽
uniform float uJawSlim;               // 211：下颌线
uniform float uChinLength;            // 212：下巴
uniform float uForeheadHeight;        // 213：额头
uniform float uCheekbone;             // 214：苹果肌
uniform float uEyeDistance;           // 215：眼距
uniform float uNoseSlim;              // 216：瘦鼻
uniform float uNoseLength;            // 217：鼻长
uniform float uLipThick;              // 218：唇厚
uniform float uLipWidth;              // 219：唇宽
uniform float uSmile;                 // 220：微笑

// —— 第八批（221..223）：按分割掩码生效的区域效果 ——
//
// 这三项**不需要几何**：语义分割（sampler 7）已经知道每个像素属于
// 皮肤 / 头发 / 衣服 / 背景，剩下的只是「在指定通道里做低频处理」。
// 拉满也不会溢到相邻区域，因为权重来自掩码而不是空间形状。
uniform float uBgBlur;                // 221：背景虚化
uniform float uHairSmooth;            // 222：头发柔顺
uniform float uClothSmooth;           // 223：衣服平整

// —— 第九批（224..236）：眼睛形态八项 + 眉毛五项 ——
//
// 这十三项在这里**只占槽位、不参与运算**：它们的几何全部在 Dart 里由
// FaceWarpGeometry 烘成位移场（sampler 6）。之所以还要声明，是因为
// 「参数表顺序 = 声明顺序 = 槽位」这条契约——少声明一个，后面的人也脸
// 锚点就整体前移一格，表现是「拖眼睛高度，人脸锚点跟着漂」。
uniform float uEyeHeight;             // 224
uniform float uEyeWidth;              // 225
uniform float uEyeTilt;               // 226
uniform float uEyeInnerCorner;        // 227
uniform float uEyeOuterCorner;        // 228
uniform float uEyeUnderLid;           // 229
uniform float uPupilSize;             // 230
uniform float uEyePosition;           // 231
uniform float uBrowThick;             // 232
uniform float uBrowDistance;          // 233
uniform float uBrowTilt;              // 234
uniform float uBrowHeight;            // 235
uniform float uBrowLength;            // 236

// —— 第十批（237..251）：鼻唇与脸型补充十五项 ——
//
// 同第九批：**只占槽位、不参与运算**。几何在 FaceWarpGeometry 的
// `_displaceFace` 里，由 sampler 6 的位移场带进来。声明不能少——
// 少一个，下面的人脸锚点就整体前移一格，表现是「拖鼻梁宽，人脸
// 锚点跟着漂」，而 analyze 与测试都不会红。
uniform float uNoseBridge;            // 237
uniform float uNoseTipSize;           // 238
uniform float uNoseTipHeight;         // 239
uniform float uNoseBase;              // 240
uniform float uLipUpper;              // 241
uniform float uLipLower;              // 242
uniform float uLipPeak;               // 243
uniform float uMouthPosition;         // 244
uniform float uPhiltrum;              // 245
uniform float uFaceLength;            // 246
uniform float uVFace;                 // 247
uniform float uChinPoint;             // 248
uniform float uTemples;               // 249
uniform float uMidFace;               // 250
uniform float uForeheadWidth;         // 251

// —— 第十一批（252..257）：面部丰盈六项 ——
//
// 这一批和第九、十批相反：它们**真的在着色器里算**，走的是「面部椭圆
// 定位 + 只提亮暗部」这条老路（黑眼圈 / 牙齿 / 腮红同款）。所以不需要
// 478 点，没有地标也能用。
//
// 为什么不做成位移场：丰盈是光影问题不是几何问题。把一块区域往外推只会
// 让脸变大，只有把阴影压平才有「填起来了」的错觉——这也是像素蛋糕用
// 重打光而不是液化的原因。我们做不到 3D 法线，退一步做减阴影。
uniform float uForeheadFull;          // 252：额头丰盈
uniform float uEyeSocket;             // 253：眼窝丰盈
uniform float uCheekFull;             // 254：苹果肌
uniform float uNasolabial;            // 255：法令纹
uniform float uChinFull;              // 256：下巴丰盈
uniform float uFaceFlat;              // 257：全脸平整

// —— 第十二批（258..261）：眉妆四项 ——
//
// 前七项「眉毛」全是几何，改的是真实眉毛往哪儿挪；这四项是**颜料**，
// 沿眉头 / 眉峰 / 眉尾三点连成的曲线揉一条色带。两者正交，可以叠用。
//
// 只有 `browTint` 是「开关 + 浓度」合一，另外三项在浓度为 0 时读到的
// 是默认值，不改变任何东西——所以整段只需要一个 `> 0.5` 的门。
uniform float uBrowTint;              // 258：眉影浓度
uniform float uBrowArch;              // 259：眉峰（负平正挑）
uniform float uBrowWeight;            // 260：眉粗细（负细正宽）
uniform float uBrowTone;              // 261：眉色（负冷灰正暖棕）

// —— 第十三批：瑕疵清除 ——
//
// 三项共用一张瑕疵图（sampler 8）：R = 痘 / 红点，G = 斑，B = 汗珠 / 油光。
// 检测在 Dart 侧完成（DoG 找局部极值 + 连通域过滤，见 lib/adjust/blemish.dart），
// 着色器只做「在这些位置上把极端值换掉」——所以皮肤纹理一点都不糊。
//
// 和磨皮的分工：磨皮压的是整片高频，痘淡了但毛孔也没了；这三项只动被
// 标记出来的那一小块。`uBlemishOn = 0` 时整段跳过，老照片行为不变。
uniform float uBlemish;               // 262：祛痘（红点 / 炎症块）
uniform float uBlemishSpot;           // 263：祛斑（褐色色素沉淀）
uniform float uBlemishShine;          // 264：祛油光 / 汗珠（亮点）
// 线状瑕疵（写在同一张图的 A 通道）与「祛红眼」。红眼不需要瑕疵图——
// 巩膜是一块固定几何里的弥漫色调，按位置 + 颜色直接算比按点检测准。
uniform float uBlemishVein;           // 265：祛红血丝（网状的红色细纹）
uniform float uBlemishTape;           // 266：祛双眼皮贴（上眼皮的亮条）
uniform float uRedEye;                // 267：祛红眼（眼白泛红）

// —— 第十四批（268..270）：磨皮的两档与景深焦点 ——
//
// `uSkinDetail` / `uSkinLevel` 不改变「磨多少」，只改变「怎么磨」：
// 前者调磨完之后回加多少高频（毛孔与细纹的可见度），后者把亮度往一个
// 大半径的均值压（脸颊、额头的明暗起伏）。两者都只在 `amtSmooth > 0`
// 时进入的那一段里读，单独拖不会凭空磨皮。
//
// `uBgFocus` 是景深的焦平面位置：单张照片没有深度图，「纵深」只能用
// 画面位置代理——焦平面取人脸中心，它上下移动，离它越远糊得越狠。
uniform float uSkinDetail;            // 268：皮肤质感（负细腻 / 正真实）
uniform float uSkinLevel;             // 269：明暗平整
uniform float uBgFocus;               // 270：虚化焦点（焦平面上下移动）

// ———————————————— 第十六..二十四批：271..319 ————————————————
//
// 这 49 项是「补全功能地图」那一批。它们分四类手段：
//   1. 纹路图驱动（9 项）：sampler 11 给「这条像素有多像一条纹」，
//      每根滑杆只决定本区域提多少；
//   2. 妆区图驱动（10 + 5 项）：sampler 10 给「这条像素在不在眼睑/唇/颊
//      的妆区里」，颜色由滑杆现算；
//   3. 语义分割驱动（换背景 5 + 头发 4 + 衣物 4 + 牙齿 3）：都是掩码内
//      的低频或颜色处理；
//   4. 锚点驱动的位移（身体 4 项）：以肩/腰/臀线为中心做径向推拉。
//
// 全部**追加在末尾**：槽位号 = 声明顺序，插在中间会把后面所有锚点顶偏。
uniform float uForeheadLine;          // 271：抬头纹
uniform float uGlabellaLine;          // 272：川字纹
uniform float uCrowFeet;              // 273：眼周纹
uniform float uNoseLine;              // 274：鼻背纹
uniform float uCheekLine;             // 275：脸颊纹
uniform float uPerioralLine;          // 276：嘴周纹
uniform float uMarionetteLine;        // 277：木偶纹
uniform float uNeckLine;              // 278：颈纹
uniform float uLipLine;               // 279：唇纹

uniform float uBgSwap;                // 280：换背景强度
uniform float uBgHue;                 // 281：背景色相
uniform float uBgBright;              // 282：背景明度
uniform float uBgShadow;              // 283：保留阴影
uniform float uBgEdge;                // 284：边缘收边

uniform float uEyeShadow;             // 285：眼影
uniform float uEyeShadowHue;          // 286：眼影色
uniform float uEyeLiner;              // 287：眼线
uniform float uLashLine;              // 288：睫毛
uniform float uContactLens;           // 289：美瞳
uniform float uContactHue;            // 290：瞳色
uniform float uAegyoSal;              // 291：卧蚕
uniform float uContour;               // 292：修容
uniform float uFreckleArt;            // 293：雀斑妆
uniform float uLipGloss;              // 294：唇釉

uniform float uEyeWhite;              // 295：眼白净化
uniform float uIrisFix;               // 296：虹膜矫正
uniform float uDoubleLid;             // 297：双眼皮
uniform float uCatchLight;            // 298：眼神光
uniform float uCatchAngle;            // 299：眼神光位置

uniform float uTeethAlign;            // 300：牙齿排齐
uniform float uTeethEdge;             // 301：边缘补齐
uniform float uTeethSpot;             // 302：牙齿祛瑕

uniform float uHairPart;              // 303：发缝填充
uniform float uHairGloss;             // 304：头发光泽
uniform float uHairGray;              // 305：祛白发
uniform float uHairTone;             // 306：发色
uniform float uClothCrease;           // 307：粗褶皱
uniform float uClothFine;             // 308：细褶皱
uniform float uClothSweat;            // 309：祛汗渍
uniform float uClothEdge;             // 310：边缘平整

uniform float uRemoveMakeup;          // 311：全脸祛妆
uniform float uRemoveLip;             // 312：唇色减淡
uniform float uRemoveEye;             // 313：眼妆减淡
uniform float uRemoveBlush;           // 314：腮红减淡
uniform float uRemoveBrow;            // 315：眉色减淡

uniform float uChestUp;               // 316：提胸
uniform float uChestFull;             // 317：丰胸
uniform float uHipUp;                 // 318：美臀
uniform float uSlimBody;              // 319：瘦身

// —— 第二十五批（320..324）：补缺口五项 ——
//
// 与上一批同一原则：**只追加**。这五行一旦插到 319 之前，后面的人脸锚点
// 会整体后移 5 格；Dart 侧写的是「参数表推导出来的槽位」，于是锚点读到
// 瘦身的数值——整张脸的效果一起错位，而且两边都不报错。
uniform float uSkinGloss;             // 320：光泽度（受光面提亮 + 局部对比）
uniform float uEyeBag;                // 321：祛眼袋
uniform float uJawLine;               // 322：下颌线
uniform float uDoubleChin;            // 323：双下巴（走位移场，这里只占槽位）
uniform float uHairFull;              // 324：发量（分股的暗沟填浅）

// ———————————————— 第二十六批（换天空 3 项）————————————————
// 同一条原则：只追加。天由着色器程序化生成（渐变 + 值噪声），不占纹理槽位。
uniform float uSkyAmt;                // 325：换天空强度
uniform float uSkyTone;               // 326：天空色调档（0 / 33.3 / 66.7 / 100）
uniform float uSkyDepth;              // 327：天空浓度（饱和与云量）

// —— 第二十七批（眼镜反光）——
//
// 这一项不占纹理槽位、也不依赖瑕疵图：两枚镜片椭圆 + 「很亮且几乎无彩」
// 的判据全在着色器里算。加在 327 之后，后面的人脸锚点（329..）整体后移
// 一格——Dart 侧按 `params.length` 推导，两边同时动，不会错位。
uniform float uGlassGlare;            // 328：眼镜反光（削掉镜片上打爆的白）

// 人脸锚点：位置是画面归一化，眼睛间距按**短边**归一化。
// 用短边是因为五官圆区必须是圆的：直接按 uv 比例算，横构图下的
// 眼睛会被拉成一条横椭圆。
//
// 这四个槽位由「参数表长度」推导（AdjustSchema.faceBase），所以每加一个
// 美颜参数它们就整体后移一格——注释里的数字必须跟着改，否则测试会红。
uniform float uFaceX;                 // 329
uniform float uFaceY;                 // 330
uniform float uFaceEye;               // 331
uniform float uFaceOn;                // 332

// 身形锚点：全部画面归一化。coverage 1 = 全身、0.5 = 半身、0 = 没检测到。
// 半身照的 crotch / knee 是 -1，腿类效果直接不执行（不是「算个假的」）。
uniform float uBodyCx;                // 333
uniform float uBodyTop;               // 334
uniform float uBodyChin;              // 335
uniform float uBodyShoulder;          // 336
uniform float uBodyWaist;             // 337
uniform float uBodyHip;               // 338
uniform float uBodyCrotch;            // 339
uniform float uBodyKnee;              // 340
uniform float uBodyBottom;            // 341
uniform float uBodyHeadH;             // 342
uniform float uBodyShHalf;            // 343
uniform float uBodyWaHalf;            // 344
uniform float uBodyHipHalf;           // 345
uniform float uBodyCov;               // 346

// 面部位移场的映射（AdjustSchema.faceWarpBase，332..336）。
// on = 0 时整段跳过；矩形是画面 uv，纹理坐标 = (uv - 左上) / 宽高。
uniform float uFaceWarpOn;            // 347
uniform float uFaceWarpL;             // 348
uniform float uFaceWarpT;             // 349
uniform float uFaceWarpR;             // 350
uniform float uFaceWarpB;             // 351

// 分割掩码开关（AdjustSchema.segFloat）。
uniform float uSegOn;                 // 352

// 眉妆几何（AdjustSchema.browBase，341..353）：两条眉毛各三点 + 一个开关。
//
// 点是**画面归一化 uv**，进着色器后先过 faceSpace() 换成短边归一化的
// 面部坐标，再和像素比较——不然横构图下色带会被拉成一条片。
uniform float uBrowOn;                // 353：1 = 三点可信
uniform float uBrowLHx;               // 354：左眉眉头 x
uniform float uBrowLHy;               // 355：左眉眉头 y
uniform float uBrowLAx;               // 356：左眉眉峰 x
uniform float uBrowLAy;               // 357：左眉眉峰 y
uniform float uBrowLTx;               // 358：左眉眉尾 x
uniform float uBrowLTy;               // 359：左眉眉尾 y
uniform float uBrowRHx;               // 360：右眉眉头 x
uniform float uBrowRHy;               // 361：右眉眉头 y
uniform float uBrowRAx;               // 362：右眉眉峰 x
uniform float uBrowRAy;               // 363：右眉眉峰 y
uniform float uBrowRTx;               // 364：右眉眉尾 x
uniform float uBrowRTy;               // 365：右眉眉尾 y

// 瑕疵图开关（AdjustSchema.blemishFloat）：0 = 没有检测结果，整段跳过。
// 图走 sampler 8，uv 与画面一一对应（和分割掩码同一套约定）。
uniform float uBlemishOn;             // 366：1 = 有瑕疵图

// 牙齿掩码开关（AdjustSchema.toothFloat）：0 = 没检测到牙齿，退回椭圆判据。
//
// 掩码走 sampler 9，R 通道 = 「这个像素是牙」的权重。它比椭圆强在两处：
// 边界贴着牙列本身（笑开的臼齿也在里面），而且唇红上的高光不可能被选中
// ——那是一块多边形之外的颜色。闭嘴时没有牙可见，掩码全 0，这一项就该
// 什么都不做。
uniform float uToothOn;               // 367：1 = 有牙齿掩码

// 妆区图开关（sampler 10）：0 = 拿不到人脸，妆容与祛妆整段跳过。
uniform float uMakeupOn;              // 368：1 = 有妆区图

// 纹路图开关（sampler 11）：0 = 没检测到纹（或没跑检测），九项祛纹跳过。
uniform float uWrinkleOn;             // 369：1 = 有纹路图

// 眼部几何（AdjustSchema.eyeGeomFloat）：两只眼的中心与半宽半高，
// 全部画面归一化。眼白 / 虹膜 / 双眼皮 / 眼神光四项要靠它定位——
// 妆区图里没有虹膜，用几何画一个圆比再烘一张图便宜得多。
uniform float uEyeGeomOn;             // 370：1 = 有眼部几何
uniform float uEyeLCx;                // 371：左眼中心 x
uniform float uEyeLCy;                // 372：左眼中心 y
uniform float uEyeLHw;                // 373：左眼半宽
uniform float uEyeLHh;                // 374：左眼半高
uniform float uEyeRCx;                // 375：右眼中心 x
uniform float uEyeRCy;                // 376：右眼中心 y
uniform float uEyeRHw;                // 377：右眼半宽
uniform float uEyeRHh;                // 378：右眼半高

// —— 肩颈左右独立（v1.3.48，379..382）——
//
// 这四项的左侧值仍写回原来的槽位（uSlimNeck / uNeckLength / uSwanNeck /
// uRightShoulder），这里只多存右侧值。没有单侧覆盖时两侧写同一个数，
// 老预设、老 XMP 的观感不变；只调一侧时另一个槽位保持基础值。
// 放在最后一段：前面 379 个槽位一格都不动。
uniform float uSlimNeckR;             // 379：瘦脖子（右侧）
uniform float uNeckLengthR;           // 380：脖子长度（右侧）
uniform float uSwanNeckR;             // 381：天鹅颈（右侧）
uniform float uRightShoulderR;        // 382：直角肩（右侧）

uniform sampler2D uImage;             // sampler 0
uniform sampler2D uCurveLut;          // sampler 1：256×4 曲线查找表
uniform sampler2D uCubeLut;           // sampler 2：size*size × size 的拼接 LUT
uniform sampler2D uBrush;             // sampler 3：画笔权重（R 通道 0–1）
// sampler 4 / 5 / 6 都是「偏移场」纹理，格式统一为 RG = 编码后的偏移、A = 权重：
//   uHeal = 修复画笔（从哪儿取像素）
//   uWarp = 液化（把像素推到哪儿）
//   uFaceWarp = 面部整形（478 点算出的位移场）
// 合成一张不行：三者的取样点与生命周期都不同（一个改内容来源、一个改
// 几何、一个跟人脸走），分开能各自省一次采样，也能各自关闭。
uniform sampler2D uHeal;              // sampler 4
uniform sampler2D uWarp;              // sampler 5
uniform sampler2D uFaceWarp;          // sampler 6

// sampler 7：语义分割掩码。RGBA 分别是皮肤 / 头发 / 衣服 / 背景的
// 0–1 权重，与画面 uv 一一对应（不是包围盒映射，不需要矩形换算）。
// 没有掩码时绑 1×1 全 0 图并置 uSegOn = 0，整组按掩码生效的效果关闭。
uniform sampler2D uSegMask;           // sampler 7

// sampler 8：瑕疵分布图（BlemishField 烘出来的 256×256）。
// RGBA = 痘 / 斑 / 亮斑 / 未用，与画面 uv 一一对应。没有检测结果时绑
// 1×1 全 0 图并置 uBlemishOn = 0，整段跳过。
uniform sampler2D uBlemishMap;        // sampler 8

// sampler 9：牙齿掩码（ToothField 烘出来的 256×256，R = 是牙的权重）。
// uv 与画面一一对应。没有检测结果时绑 1×1 全 0 图并置 uToothOn = 0，
// 「牙齿」退回按嘴部椭圆 + 颜色判据。
uniform sampler2D uToothMap;          // sampler 9

// sampler 10：妆区图（MakeupField 光栅化出来的 256×256）。
// R = 上眼皮眼影带、G = 睫毛线（眼线/睫毛）、B = 外唇形、A = 面颊。
// 它是**纯几何**，不依赖像素内容，所以换一张脸立刻重算也不会闪。
uniform sampler2D uMakeupMap;         // sampler 10

// sampler 11：纹路图（WrinkleField 烘出来的 256×256）。
// R = 额（抬头/川字）、G = 眼周、B = 中脸（鼻背/脸颊）、
// A = 下脸与颈（嘴周/木偶/唇/颈）。每个像素的强度是「相对周围皮肤
// 有多像一条凹陷的暗线」，不是绝对暗度——绝对暗度会把眉毛和鼻影一起选中。
uniform sampler2D uWrinkleMap;        // sampler 11

out vec4 fragColor;

const vec3 LUMA = vec3(0.299, 0.587, 0.114);

// 偏移场的编码范围：纹理里 0..1 映射到 ±k*MaxOffset（画幅比例）。
// 8 位量化步长 = 2*Max/255，heal 0.0014、warp 0.00094 画幅——
// 3000px 的成品上是 4px / 3px，肉眼看不出来，再大就会出现「修复
// 位置差一格」的观感。
const float kHealMaxOffset = 0.18;
const float kWarpMaxOffset = 0.12;

// 面部整形位移场的编码范围，必须与 `FaceWarpRaster.maxOffset` 一致。
// 0.06 = 满强度瘦脸时最多搬动画面短边的 6%。
const float kFaceWarpMax = 0.08;

float lumaOf(vec3 c) { return dot(c, LUMA); }

/// 肤色权重 0..1。三个门限都是软过渡，避免脸上出现硬边的「磨皮块」。
///
/// 判据刻意不用 HSL 色相：红黄之间跨过 0°，色相在 0 附近会回绕，
/// 阈值两侧一跳就是一道断口。改用「通道顺序 + 饱和度 + 亮度」——
/// 这三条对深肤色、强侧光、白平衡偏移都稳定。
float skinWeight(vec3 col) {
    float mx = max(col.r, max(col.g, col.b));
    float mn = min(col.r, min(col.g, col.b));
    float chroma = mx - mn;
    float lum = lumaOf(col);
    float order = smoothstep(-0.015, 0.045, col.r - col.g)
                * smoothstep(-0.060, 0.010, col.g - col.b);
    // 饱和度太低是灰/白（墙、衣服），太高是正红（口红、红衣服），都不该磨。
    float sat = smoothstep(0.015, 0.075, chroma)
              * (1.0 - smoothstep(0.40, 0.58, chroma));
    // 亮度太低是头发/阴影，太高是高光与白墙。
    float lit = smoothstep(0.10, 0.24, lum)
              * (1.0 - smoothstep(0.86, 0.99, lum));
    return order * sat * lit;
}

/// 分割掩码：RGBA = 皮肤 / 头发 / 衣服 / 背景，与画面 uv 一一对应。
/// 没有掩码（`uSegOn = 0`）时恒返回 0，等于整组「按掩码生效」的效果关闭。
vec4 segAt(vec2 uv) {
    if (uSegOn < 0.5) return vec4(0.0);
    return texture(uSegMask, clamp(uv, 0.0, 1.0));
}

/// 背景通道的**软化**取值。
///
/// 掩码存储是 192 格，但贴图已经在 CPU 侧双三次插到 512（见
/// `SegMask.packTexture`）——192 格直接采样时，一格 5 像素、0.5 等值线是
/// 一串直角折线，换背景/背景明度一拉，剪影上就是一圈锯齿台阶。插值之后
/// 等值线成了曲线，这里只需要再补一点小半径平均（约 1.6 纹素）压掉插值
/// 带来的细微棱角。
///
/// 注意别把半径放大：再大就成了「贴上去的剪纸边」，人像头发丝会糊成一片。
///
/// **`512.0` 必须跟着 `SegMask.texSize` 走。** v1.3.40 把 texSize 从 384
/// 提到 512 时这里忘了改，软化半径从 1.6 个纹素缩到 1.2 个——按屏幕像素
/// 算只差零点几，但边缘本来就只剩两三像素在过渡，那一档就够看出来。
/// `seg_soft_radius_test` 盯着这个数。
float segSoftBg(vec2 uv) {
    if (uSegOn < 0.5) return 0.0;
    vec2 d = vec2(1.0 / 512.0) * 1.6;
    float s = segAt(uv).a * 2.0;
    s += segAt(uv + vec2(d.x, 0.0)).a;
    s += segAt(uv + vec2(-d.x, 0.0)).a;
    s += segAt(uv + vec2(0.0, d.y)).a;
    s += segAt(uv + vec2(0.0, -d.y)).a;
    return s / 6.0;
}

/// 把「图像纹理坐标」换回「画面 uv」。
///
/// 掩码是按**检测时那张图**生成的，行序是常规的上到下；而 `tuv` 在
/// `uFlipY = 1`（离屏渲染产物）时已经翻过 y。不换回来的话，从裁剪/旋转
/// 出来的工作图上采样掩码会上下颠倒——磨皮磨到背景、背景虚化糊住脸，
/// 而且只在某些照片上出现，极难定位。
vec2 segUv(vec2 tuv) {
    return uFlipY > 0.5 ? vec2(tuv.x, 1.0 - tuv.y) : tuv;
}

/// 皮肤权重：有掩码时以掩码为准，颜色判据只降级成「削边」。
///
/// 两者的分工是**语义 vs 颜色**：掩码回答「这块像素属于皮肤吗」，
/// 颜色判据回答「这块皮肤的像素值像不像该磨的东西」。以前只有后者，
/// 于是一面米色墙、一张木桌都能通过判据被磨掉；现在掩码先把它们排除了。
///
/// 乘 `mix(0.30, 1.0, skinWeight)` 而不是直接相乘：掩码边缘是半透明的
/// 过渡带（发际线、下巴轮廓），直接乘会让磨皮在边缘只做三成强度，
/// 留下一圈「磨过与没磨过」的分界。给颜色判据留 0.3 的底，是为了在
/// 嘴唇、眉毛、睫毛这些**落在皮肤掩码里但明显不是皮肤**的像素上收手。
float skinAt(vec3 col, vec2 uv) {
    if (uSegOn < 0.5) return skinWeight(col);
    return segAt(uv).r * mix(0.30, 1.0, skinWeight(col));
}

/// 双边采样：亮度差越大权重越低，于是平滑只发生在「同一块皮肤内部」，
/// 五官轮廓、发丝、痘印的边界都留着。
vec4 beautyTap(vec2 tuv, vec2 off, float l0, float k) {
    vec2 su = clamp(tuv + off, 0.0, 1.0);
    vec3 s = texture(uImage, su).rgb;
    float dl = abs(lumaOf(s) - l0);
    float w = exp(-dl * k);
    // 结构边界单独挡掉：头发、衣服、脸的外轮廓，亮度差远大于雀斑与毛孔。
    // 不挡的话，磨皮会把这些边界一起平均，脸缘出现一圈明显的拖影——
    // 这是磨皮最容易被一眼看穿的破绽。门限 0.20 起：雀斑与周边的差
    // 通常在 0.08–0.15，仍能正常参与平均。
    w *= 1.0 - smoothstep(0.20, 0.40, dl);
    // 邻域像素自己也必须是皮肤才参与平均（挡掉同亮度的冷色背景）。
    // 这里用邻域自己的 uv 取掩码：脸缘外的背景像素即使亮度接近，
    // 掩码也是 0，权重直接归零。
    w *= mix(0.10, 1.0, skinAt(s, segUv(su)));
    return vec4(s * w, w);
}

/// 掩码内的「压高频」：8 点均匀核，按 keep 回加细节。
///
/// 与 [beautyTap] 的区别是**没有亮度门控**：头发和衣服不需要「保住边界」，
/// 需要的是整片变柔和。传进 `c` 是为了省掉一次对中心像素的采样。
vec3 softenIn(vec2 tuv, vec2 dt, vec3 c, float keep) {
    vec3 avg = c;
    for (int i = 0; i < 8; i++) {
        float ang = float(i) * 0.7853982;   // 45° 步长，八方向均匀
        vec2 t2 = clamp(tuv + vec2(cos(ang), sin(ang)) * dt, 0.0, 1.0);
        avg += texture(uImage, t2).rgb;
    }
    avg /= 9.0;
    return avg + (c - avg) * keep;
}

// ——————————————— 人脸局部坐标 ———————————————
//
// 一切五官区域都在「短边归一化」的面部坐标里算：原点在人脸中心，
// 长度单位是画面短边。这样同一组半径在横构图与竖构图上都是圆的，
// 不会跟着画幅被拉扁；换分辨率（预览 1024 / 导出 6000）也完全一致。

float faceAspect() {
    return max(uSize.x, 1.0) / max(uSize.y, 1.0);
}

/// 画面 uv → 面部坐标。
// 一条「y 带」的权重：带内 1、带外按 soft 平滑到 0。
float bodyBand(float y, float a, float b, float soft) {
    float s = max(soft, 1e-4);
    return smoothstep(a - s, a + s, y) * (1.0 - smoothstep(b - s, b + s, y));
}

// 纵向拉伸：[a,b] 这一段的内容变长 s 倍（s>0 拉长、s<0 压缩），整幅等比
// 归一化，所以「腿拉长」之后眼睛不会跑到画面外。
//
// 这是「按累计高度反查」的解析解：期望总高 R = 1 + s*(b-a)，
// y_src = (y + s*(clamp(y,a,b) - a)) / R。y=0→0、y=1→1 恒成立，
// 所以画面不会露黑边（代价是其余部分被同比例压一点，这正是
// 「拉长腿等于放大后裁切」的观感）。
float bodyStretch(float y, float a, float b, float s) {
    float l = max(b - a, 1e-4);
    float r = max(1.0 + s * l, 0.25);
    return (y + s * (clamp(y, a, b) - a)) / r;
}

// 双腿纵向拉伸：大腿段按 f1、小腿段按 f2 各自拉长，多出来的长度全部由
// **躯干**（下巴到裆线）等比压缩吸收。于是下巴以上一动不动、膝盖和脚底
// 在屏幕上原地不动，腿变长、上身变短——这正是「长腿」该有的观感，也不
// 会把鞋挤出画面。
//
// 两个坑：
// 1. 不能像增高那样整体归一化（整幅按 1/(1+s) 缩一下再拉）：头会跟着变小变扁。
// 2. 不能一段一段调用同一个函数：第二段会把刚拉长的大腿又压回去。
float bodyStretchLegs(float y, float chin, float cr, float knee, float bot,
                      float f1, float f2) {
    float l1 = max(knee - cr, 1e-4);
    float l2 = max(bot - knee, 1e-4);
    float extra = l1 * f1 + l2 * f2;
    float torso = max(cr - chin, 0.05);
    float k = clamp(1.0 - extra / torso, 0.55, 1.0);
    float t1 = chin + torso * k;
    float k1 = t1 + l1 * (1.0 + f1);
    float b1 = k1 + l2 * (1.0 + f2);
    if (y <= chin) return y;
    if (y <= t1) return chin + (y - chin) / k;
    if (y <= k1) return cr + (y - t1) / (1.0 + f1);
    if (y <= b1) return knee + (y - k1) / (1.0 + f2);
    return y;
}

// 这一行的「人体半宽参考」：在肩 / 腰 / 臀三根线之间线性插值，
// 头颈段按肩半宽、腿段按臀半宽。
//
// 全局收窄（塑形）如果只按中轴距离给等量位移，背景会跟着一起被拉：
// 有纹理的墙会出现一条随滑杆移动的糊带。按这条参考线做衰减，
// 位移在轮廓外一个半宽内降到 0，背景基本不动。
float bodyHalfAt(float y, float sh, float wa, float hip, float shH, float waH, float hipH) {
    if (y <= sh) return shH;
    if (y <= wa) return mix(shH, waH, (y - sh) / max(wa - sh, 1e-4));
    if (y <= hip) return mix(waH, hipH, (y - wa) / max(hip - wa, 1e-4));
    return hipH;
}

vec2 faceSpace(vec2 uv) {
    float asp = faceAspect();
    vec2 c = uv - vec2(uFaceX, uFaceY);
    return asp >= 1.0 ? vec2(c.x * asp, c.y) : vec2(c.x, c.y / asp);
}

/// 面部坐标里的位移 → 画面 uv 里的位移（faceSpace 的逆）。
vec2 faceToUv(vec2 d) {
    float asp = faceAspect();
    return asp >= 1.0 ? d / vec2(asp, 1.0) : d * vec2(1.0, asp);
}

/// 硬一点的椭圆权重：0.55 以内是 1，到 1.0 衰减到 0。
/// 边界不能太软，否则「黑眼圈」会糊到脸颊上；也不能太硬，否则看得见圈。
float faceEllipse(vec2 q, vec2 c, vec2 r) {
    vec2 d = (q - c) / max(r, vec2(0.0001));
    return 1.0 - smoothstep(0.55, 1.0, length(d));
}

/// 镜片窗口：**平台**到 0.90、收边到 1.15。
///
/// 不能直接借 [faceEllipse]：它从 0.55 就开始衰减，镜片边缘那一圈反光
/// 只拿到一半权重，压完会在镜片外沿留一道**亮环**——看着像一枚蛋壳，
/// 比反光本身还显眼（v1.3.36 第一版模拟器上就是这样）。镜片窗口要的
/// 是「整块都是 1」，边界落在反光外面。
float lensWin(vec2 q, vec2 c, vec2 r) {
    vec2 d = (q - c) / max(r, vec2(0.0001));
    return 1.0 - smoothstep(0.90, 1.15, length(d));
}

/// 面部坐标 → 画面 uv（faceSpace 的逆，再加回人脸中心）。
vec2 faceUv(vec2 q) {
    return vec2(uFaceX, uFaceY) + faceToUv(q);
}

/// 画面 uv → 纹理坐标（离屏纹理的行序相反，取色前要翻回来）。
vec2 uvToTex(vec2 p) {
    return uFlipY > 0.5 ? vec2(p.x, 1.0 - p.y) : p;
}

/// 眉脊的**实测**位置：沿竖直方向扫 7 个采样，取最暗的一点。
///
/// 为什么必须实测：地标只给了两个端点和一个「最高点」，而这三点连出来的
/// 曲线和真毛对不上——端点本身是眉弓两端，弦在中段落在毛的下缘，最高点
/// 又是毛的上缘，谁来当中线都偏 10~15px。真机第一版直接把地标当曲线，
/// 整条色带悬在眉毛顶上，看着像一道褐色的眉笔划痕，而不是「眉毛变浓了」。
///
/// 眉毛是那一带最暗的东西，所以扫一遍就够，不需要任何按肤色调的门限。
/// 返回 x = 沿 +y 的偏移（面部单位，+ 为向下），y = 该处亮度——后者用来
/// 判断「这一带到底有没有眉毛」，没有就退回地标。
///
/// **窗口为什么是 [-0.24, +0.12] 个眉长，而且偏上：** 眉头 / 眉尾两个点都
/// 在眉弓的两端，把它们连成弦，弦在中段大约落在毛的**下缘**——真实的毛在
/// 弦上方约 0.13 个眉长。所以窗口必须往上开得比往下多。第一版把窗口写成
/// [0, +0.22]（以为地标是「上缘」、毛在下面），结果两个采样点全落在上眼睑
/// 和睫毛上：色带被吸到眼皮下面 30px，整条眉凭空变成一道眼影。
vec2 browRidge(vec2 mid, float L) {
    vec2 best = vec2(0.0, 1.0);
    for (int k = 0; k < 7; k++) {
        float off = (float(k) - 4.0) * (0.06 * L);
        vec2 p = uvToTex(faceUv(mid + vec2(0.0, off)));
        float l = lumaOf(texture(uImage, clamp(p, 0.0, 1.0)).rgb);
        if (l < best.y) best = vec2(off, l);
    }
    return best;
}

/// 一条眉毛的色带权重（0 = 不染，1 = 吃满颜料）。
///
/// 三个点（眉头 / 眉峰 / 眉尾）都在**面部坐标**里（短边归一化，与 fd 同一
/// 尺度），定一条以「沿眉方向」为自变量的抛物线。像素到这个曲线的垂直
/// 距离决定它吃多少颜料。
///
/// 为什么用「过三点插值」而不是二次贝塞尔：贝塞尔两端的导数由控制点决定，
/// 把眉峰往上拖会把眉头一起带歪——用户只想改眉峰，眉毛却整体转了角度。
/// 过三点插值让两端严格落在真实眉头 / 眉尾上，中段才由眉峰顶起。
///
/// 中段那个控制点优先取 [browRidge] 的实测结果（真毛在哪），测不到才用
/// 地标给的眉峰——见那里的注释。
///
/// [arch] 是眉峰的垂直偏移、[thick] 是半线宽，两个都以**眉长**为单位，
/// 所以同一组参数在大小脸上是等比例的（不需要按 fd 再折算一次）。
float browBand(vec2 q, vec2 head, vec2 apex, vec2 tail, float arch, float thick) {
    vec2 axis = tail - head;
    float L = length(axis);
    // 三点几乎重合（大侧脸时很常见）就先放弃：那时「眉尾方向」完全由
    // 检测噪声决定，画出来是一团位置随机的墨点。
    if (L < 1e-4) return 0.0;
    vec2 ux = axis / L;
    vec2 uy = vec2(-ux.y, ux.x);
    vec2 d = q - head;
    float s = dot(d, ux) / L;          // 0 = 眉头，1 = 眉尾
    // 早退：眉毛不可能出现在这条带之外。这一句挡掉了脸上大部分像素，
    // 后面那十几次乘加只在一小条区域里算。
    if (s < -0.20 || s > 1.20) return 0.0;
    float v = dot(d, uy) / L;
    // 粗筛：色带离弦不会超过 0.6 个眉长（厚度 + 眉峰 + 实测偏移的极端值
    // 加起来也到不了），先挡掉这条竖带之外的像素，那 7 次采样才不白做。
    if (abs(v) > 0.62) return 0.0;

    // 中段控制点：地标给的眉峰 vs 实测的眉脊。
    vec2 ridge = browRidge(head + axis * 0.5, L);
    float msLand = clamp(dot(apex - head, ux) / L, 0.22, 0.78);
    float mvLand = dot(apex - head, uy) / L;
    // 亮度 0.34 以下才算「这一带真有毛」（眉毛 0.05~0.20、皮肤 0.55 以上）。
    float hasRidge = 1.0 - smoothstep(0.34, 0.46, ridge.y);
    float ms = mix(msLand, 0.5, hasRidge);
    // 实测偏移是沿 +y 量的，换成 uy 分量要乘 uy.y——左右两条眉的 uy 方向
    // 相反，直接加减会把一条画在毛上、另一条画在毛上面。
    float mv = mix(mvLand, ridge.x * uy.y / L, hasRidge) + arch;
    float tv = dot(tail - head, uy) / L;
    // 过 (0,0)、(ms,mv)、(1,tv) 三点的二次插值（拉格朗日形式）：
    //   b(s) = mv·s(s-1)/(ms(ms-1)) + tv·s(s-ms)/(1-ms)
    float k1 = 1.0 / (ms * (ms - 1.0));    // 恒负
    float k2 = 1.0 / (1.0 - ms);
    float curve = mv * s * (s - 1.0) * k1 + tv * s * (s - ms) * k2;
    // 斜率只用来把「竖直距离」换成「垂直距离」：眉尾翘起来那一段如果直接
    // 用竖直距离，色带在那个方向会明显变厚，看着像眉尾肿了一块。
    float slope = mv * (2.0 * s - 1.0) * k1 + tv * (2.0 * s - ms) * k2;
    float dist = abs(v - curve) / sqrt(1.0 + slope * slope);
    // 眉尾收细：真实眉毛本来就前粗后细。等宽色带的眉尾像被截断的刷子。
    float hw = thick * mix(1.0, 0.52, smoothstep(0.40, 1.0, s));
    float band = 1.0 - smoothstep(hw * 0.55, hw * 1.40, dist);
    // 两端收口：眉头淡进、眉尾淡出，否则是两根方头条。
    float ends = smoothstep(-0.06, 0.10, s) * (1.0 - smoothstep(0.84, 1.04, s));
    return band * ends;
}

/// 局部饱和度（0 = 灰，1 = 纯色）。眼白 / 牙齿的判据都用它。
float chromaOf(vec3 col) {
    float mx = max(col.r, max(col.g, col.b));
    float mn = min(col.r, min(col.g, col.b));
    return mx - mn;
}

/// 镜片反光：**偏白且几乎无彩**。
///
/// 门限不能只看「很亮」。「反光」的边缘是白与皮肤按比例混出来的：实测
/// 0.75–0.87 这一段有两万多像素，chroma 均值 0.10。门槛卡在 0.80–0.94
/// 时这一段只拿到两成权重，压完镜片内部到位、外沿还亮着——收出来是
/// 一枚**蛋壳**（v1.3.36 第一版模拟器上就是这样）。
///
/// 所以亮度这一段放平（0.70 起跳），真正防误伤的是 chroma：皮肤实测
/// 0.26–0.28，反光带 0.10 以下，眼白亮度上限只有 0.776 且「超出量」
/// 本来就只有零点零几——削光按超出量算，所以眼白最多掉 5 个亮度级，
/// 不会发灰。
float specularOf(vec3 col) {
    return smoothstep(0.70, 0.92, lumaOf(col))
         * (1.0 - smoothstep(0.05, 0.15, chromaOf(col)));
}

vec3 rgb2hsl(vec3 c) {
    float mx = max(max(c.r, c.g), c.b);
    float mn = min(min(c.r, c.g), c.b);
    float l = (mx + mn) * 0.5;
    float d = mx - mn;
    float h = 0.0;
    float s = 0.0;
    if (d > 0.0001) {
        s = l > 0.5 ? d / (2.0 - mx - mn) : d / (mx + mn);
        if (mx == c.r)      h = (c.g - c.b) / d + (c.g < c.b ? 6.0 : 0.0);
        else if (mx == c.g) h = (c.b - c.r) / d + 2.0;
        else                h = (c.r - c.g) / d + 4.0;
        h /= 6.0;
    }
    return vec3(fract(h), clamp(s, 0.0, 1.0), clamp(l, 0.0, 1.0));
}

float hue2rgb(float p, float q, float t) {
    if (t < 0.0) t += 1.0;
    if (t > 1.0) t -= 1.0;
    if (t < 1.0 / 6.0) return p + (q - p) * 6.0 * t;
    if (t < 0.5) return q;
    if (t < 2.0 / 3.0) return p + (q - p) * (2.0 / 3.0 - t) * 6.0;
    return p;
}

vec3 hsl2rgb(vec3 hsl) {
    if (hsl.y < 0.0001) return vec3(hsl.z);
    float q = hsl.z < 0.5 ? hsl.z * (1.0 + hsl.y)
                          : hsl.z + hsl.y - hsl.z * hsl.y;
    float p = 2.0 * hsl.z - q;
    return vec3(
        hue2rgb(p, q, hsl.x + 1.0 / 3.0),
        hue2rgb(p, q, hsl.x),
        hue2rgb(p, q, hsl.x - 1.0 / 3.0)
    );
}

/// 校准用的单个「相机原色」：在色环上旋转色相、按饱和度改变纯度。
/// 参数为 0 时 pure 就是单位向量、k = 1，于是矩阵恰好是单位阵。
vec3 calPrimary(float baseHue, float hue, float sat) {
    float h = fract((baseHue + hue * 0.6) / 360.0);
    vec3 pure = hsl2rgb(vec3(h, 1.0, 0.5));
    float k = 1.0 + clamp(sat, -100.0, 100.0) / 100.0 * 0.55;
    return mix(vec3(dot(pure, LUMA)), pure, k);
}

/// 相机原色校准（Lightroom 的「校准」面板）：3×3 颜色矩阵。
/// 它不是给某个色相带染色（那是混色器），而是改掉整幅图的三原色定义，
/// 所以红原色 +30、绿原色 +80 这类调整会让所有颜色一起偏。
/// 每行按行和归一化，把 (1,1,1) 钉在原位，白平衡才不会跟着漂。
vec3 applyCalibration(vec3 c) {
    mat3 m = mat3(
        calPrimary(0.0,   uCalRedHue,   uCalRedSat),
        calPrimary(120.0, uCalGreenHue, uCalGreenSat),
        calPrimary(240.0, uCalBlueHue,  uCalBlueSat));
    // m[0]/m[1]/m[2] 是三列；行和 = 每行三个元素之和。
    vec3 rows = vec3(
        m[0].x + m[1].x + m[2].x,
        m[0].y + m[1].y + m[2].y,
        m[0].z + m[1].z + m[2].z);
    rows = max(rows, vec3(0.05));
    mat3 norm = mat3(m[0] / rows, m[1] / rows, m[2] / rows);
    return norm * c;
}

/// 对某个色相带做 HSL 局部调整。
vec3 applyBand(vec3 c, float h, float s, float l, float centerDeg) {
    if (abs(h) + abs(s) + abs(l) < 0.001) return c;
    vec3 hsl = rgb2hsl(clamp(c, 0.0, 1.0));
    float deg = hsl.x * 360.0;
    float diff = abs(deg - centerDeg);
    diff = min(diff, 360.0 - diff);
    float w = 1.0 - smoothstep(18.0, 68.0, diff);
    w *= smoothstep(0.02, 0.16, hsl.y);
    vec3 target = vec3(
        fract(hsl.x + h / 100.0 * 0.09),
        clamp(hsl.y * (1.0 + s / 100.0 * 0.9), 0.0, 1.0),
        clamp(hsl.z + l / 100.0 * 0.30, 0.0, 1.0)
    );
    return mix(c, hsl2rgb(target), w);
}

float hash(vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

/// 值噪声（换天空的云）。三层叠加：第一层给形状，后两层给边缘，比单层
/// 明显「不是噪点」。不做 6~8 层 fBm——画面只有几百像素宽，再细的分层
/// 看不出来，只是白烧 GPU。
float skyCloud(vec2 p) {
    float sum = 0.0;
    float amp = 0.52;
    for (int i = 0; i < 3; i++) {
        vec2 i0 = floor(p);
        vec2 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float n00 = hash(i0);
        float n10 = hash(i0 + vec2(1.0, 0.0));
        float n01 = hash(i0 + vec2(0.0, 1.0));
        float n11 = hash(i0 + vec2(1.0, 1.0));
        sum += mix(mix(n00, n10, f.x), mix(n01, n11, f.x), f.y) * amp;
        p *= 2.11;
        amp *= 0.55;
    }
    return sum;
}

// 取蓝色切片 slice 内 (r,g) 对应的 LUT 值。
// 纹理按蓝色切片横向拼接：宽 = size*size，高 = size，x = b*size + r，y = g。
// 手动做 r/g 双线性，避免依赖采样过滤模式，也避免跨切片串色。
vec3 cubeSlice(vec3 c, float slice) {
    float n = uLutSize;
    float W = n * n;
    float rx = clamp(c.r, 0.0, 1.0) * (n - 1.0);
    float gy = clamp(c.g, 0.0, 1.0) * (n - 1.0);
    float r0 = floor(rx);
    float r1 = min(r0 + 1.0, n - 1.0);
    float fr = rx - r0;
    float g0 = floor(gy);
    float g1 = min(g0 + 1.0, n - 1.0);
    float fg = gy - g0;
    float x0 = (slice * n + r0 + 0.5) / W;
    float x1 = (slice * n + r1 + 0.5) / W;
    float y0 = (g0 + 0.5) / n;
    float y1 = (g1 + 0.5) / n;
    vec3 a = texture(uCubeLut, vec2(x0, y0)).rgb;
    vec3 b = texture(uCubeLut, vec2(x1, y0)).rgb;
    vec3 d = texture(uCubeLut, vec2(x0, y1)).rgb;
    vec3 e = texture(uCubeLut, vec2(x1, y1)).rgb;
    return mix(mix(a, b, fr), mix(d, e, fr), fg);
}

vec3 applyCubeLut(vec3 c) {
    if (uLutEnabled < 0.5) return c;
    float n = max(uLutSize, 2.0);
    float bv = clamp(c.b, 0.0, 1.0) * (n - 1.0);
    float b0 = floor(bv);
    float b1 = min(b0 + 1.0, n - 1.0);
    vec3 mapped = mix(cubeSlice(c, b0), cubeSlice(c, b1), bv - b0);
    return mix(c, mapped, clamp(uLutStrength / 100.0, 0.0, 1.0));
}

/// 亮度范围窗口：像素亮度落在 [lo, hi] 内权重为 1，两侧各 feather 的过渡带。
///
/// Lightroom 的「明亮度范围」蒙版就是这个东西 —— 它不认位置，只认这一点的
/// 亮度，所以整幅画面里所有落在这个亮度段的像素都会被调到。
float lumaWindow(float l, float lo, float hi, float feather) {
    float f = clamp(feather, 0.0, 0.5);
    float a = max(lo - f, 0.0);
    float b = min(hi + f, 1.0);
    // smoothstep 的两条边不能重合（GLSL 未定义），留 0.001 的硬边界余量。
    float up = smoothstep(a, max(lo, a + 0.001), l);
    // hi 到顶（Lightroom 的「亮部」范围，LumRange 末两值都是 1）时右侧
    // 根本没有过渡带，不能再渐出，否则纯白区域的柔光会被削掉一截。
    float down = (hi > 0.999)
        ? 1.0
        : 1.0 - smoothstep(min(hi, b - 0.001), b, l);
    return clamp(up * down, 0.0, 1.0);
}

/// 颜色范围蒙版：把**原图**像素转 HSV，在环形色相上取一段区间。
/// 色相是循环的（0.9→0.1 跨过红色），不能拿普通区间直接比大小。
vec3 rgb2hsv(vec3 c) {
    vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
    vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
    vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
    float d = q.x - min(q.w, q.y);
    float e = 1.0e-10;
    return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + e)),
                d / (q.x + e), q.x);
}

/// 环形色相窗口：从 lo 顺时针走 width 到 hi，两侧各 feather 过渡。
/// width 为 0（lo == hi）表示整圈都选中。
float hueWindow(float h, float lo, float hi, float feather) {
    float width = mod(hi - lo + 1.0, 1.0);
    if (width < 0.0001) return 1.0;
    float d = mod(h - lo + 1.0, 1.0);
    float f = clamp(feather, 0.001, width * 0.5);
    float up = smoothstep(0.0, f, d);
    float down = 1.0 - smoothstep(width - f, width, d);
    return clamp(up * down, 0.0, 1.0);
}

/// 颜色范围的权重 = 色相窗口 × 饱和度门 × 亮度门。
/// 饱和度门排除灰像素：灰色没有稳定色相，不排除会把整片中性色误选。
float colorWindow(vec3 rgb, float hueLo, float hueHi, float hueF,
                  float satMin, float l, float lumLo, float lumHi,
                  float lumF) {
    vec3 hsv = rgb2hsv(clamp(rgb, 0.0, 1.0));
    float hw = hueWindow(hsv.x, hueLo, hueHi, hueF);
    float lo = clamp(satMin, 0.0, 0.99);
    float sw = smoothstep(lo, min(lo + 0.12, 1.0), hsv.y);
    float lw = lumaWindow(l, lumLo, lumHi, lumF);
    return clamp(hw * sw * lw, 0.0, 1.0);
}

/// 蒙版权重：0 = 完全不作用，1 = 完全作用。
///
/// 只算几何形状，**不处理反转**——反转统一放在 maskWeight 里做，这样画笔蒙版
/// （权重来自纹理）和几何蒙版的反转语义才是同一个，不会一边翻一边不翻。
/// 参数顺序与一堆 uniform 一一对应，四组蒙版共用这一份几何计算，
/// 避免「改一处忘改另外三处」这类只在特定蒙版上才暴露的错。
float maskWeightOf(vec2 uv, float mode, float angle,
                   vec2 center, float size, float feather, float aspect) {
    if (mode < 0.5) return 0.0;
    // 用短边做基准，横竖构图下半径/过渡带视觉大小一致。
    float aspectX = uSize.x / max(uSize.y, 1.0);
    vec2 p = (uv - center) * vec2(aspectX, 1.0);
    float w;
    if (mode < 1.5) {
        // 线性渐变：沿角度方向投影，中心线处 0.5，前后各 size 过渡
        float a = radians(angle);
        vec2 dir = vec2(cos(a), sin(a));
        float halfW = max(size, 0.001);
        w = smoothstep(-halfW, halfW, dot(p, dir));
    } else {
        // 径向：椭圆，半径处开始向外衰减，羽化控制过渡带宽度
        float a = radians(angle);
        float ca = cos(a);
        float sa = sin(a);
        vec2 q = vec2(p.x * ca + p.y * sa, -p.x * sa + p.y * ca);
        q.y /= max(aspect, 0.2);
        float d = length(q) / max(size, 0.001);
        float f = clamp(feather / 100.0, 0.02, 1.0);
        w = 1.0 - smoothstep(1.0 - f, 1.0, d);
    }
    return clamp(w, 0.0, 1.0);
}

/// 局部调整：只作用于蒙版内，算法与全局参数保持同一套手感。
/// [clarity] 是局部清晰度，[detailFar] 来自第 1 步的远邻细节（负值 = 柔化）。
vec3 applyLocalOf(vec3 c, float temperature, float tint, float exposure,
                  float contrast, float highlights, float shadows,
                  float saturation, float clarity, float detailFar) {
    float temp = temperature / 100.0;
    c.r += temp * 0.16;
    c.b -= temp * 0.16;
    float tn = tint / 100.0;
    c.r += tn * 0.10;
    c.g -= tn * 0.10;
    c.b += tn * 0.04;

    c *= pow(2.0, exposure);
    c = (c - 0.5) * (1.0 + contrast / 100.0) + 0.5;

    float l = clamp(lumaOf(c), 0.0, 1.0);
    float hiMask = smoothstep(0.35, 0.90, l);
    float shMask = 1.0 - smoothstep(0.05, 0.52, l);
    c *= 1.0 - (highlights / 100.0) * hiMask * 0.95;
    c += (shadows / 100.0) * shMask * 0.55;

    float gray = lumaOf(c);
    c = mix(vec3(gray), c, 1.0 + saturation / 100.0);
    // 局部清晰度：和全局同一个系数，这样「蒙版里的清晰度 -75」和「全局 -75」
    // 手感一致，导进来的 XMP 才不会看起来比 Lightroom 里淡一截。
    c += detailFar * (clarity / 100.0) * 1.5;
    return clamp(c, 0.0, 1.0);
}

/// 单个蒙版在当前像素上的最终权重（含反转与整体强度）。
/// [brushW] 是画笔蒙版从权重纹理采到的值，只有 mode = 3 时才用得上；
/// [srcLuma] 是**原图**在这一点的亮度，只有 mode = 4（亮度范围）用得上。
///
/// 亮度一律取原图的亮度：如果取已经调过的颜色，蒙版边界会随调整量漂移，
/// 同一个蒙版在推曝光前后覆盖范围就变了——Lightroom 也是锁定在原图上算的。
float maskWeight(vec2 uv, float mode, float invert, float strength,
                 float angle, vec2 center, float size, float feather,
                 float aspect, float brushW, vec3 srcRgb, float srcLuma,
                 float lumLo, float lumHi, float lumF,
                 float hueLo, float hueHi, float hueF, float satMin) {
    if (mode < 0.5) return 0.0;
    float w;
    if (mode > 4.5) {                         // mode = 5：颜色范围
        w = colorWindow(srcRgb, hueLo, hueHi, hueF, satMin,
                        srcLuma, lumLo, lumHi, lumF);
    } else if (mode > 3.5) {                  // mode = 4：亮度范围
        w = lumaWindow(srcLuma, lumLo, lumHi, lumF);
    } else if (mode > 2.5) {                  // mode = 3：画笔
        w = brushW;
    } else {
        w = maskWeightOf(uv, mode, angle, center, size, feather, aspect);
    }
    if (invert > 0.5) w = 1.0 - w;
    return clamp(w * clamp(strength / 100.0, 0.0, 1.0), 0.0, 1.0);
}

/// 按「组」模型把 4 个权重归组，原地写回。
///
/// 从第 0 个开始（它恒为一组）；往后遇 add 就开启新组，遇 subtract /
/// intersect 就修正当前组的权重、并把自身清零（修正型蒙版自己不调色）。
/// 与 `lib/adjust/mask.dart` 的 `combineMaskWeights()` 是同一套语义，改一边
/// 必须改另一边。四个权重用展开的 inout 参数而不是数组，是为了避开运行效果
/// 编译器对动态下标寻址的支持差异。
/// 把一个「修正型」组件的权重并进当前组。
/// mode: 1 = 相减，2 = 相交，3 = 并集（Lightroom 同组多组件的默认语义）。
/// 并集取 max，是集合意义上的并，边缘不会因叠加而变亮。
float combinePair(float group, float part, float mode) {
    if (mode < 1.5) return max(0.0, group - part);
    if (mode < 2.5) return group * part;
    return max(group, part);
}

void combineMaskWeights(inout float w0, inout float w1,
                        inout float w2, inout float w3,
                        float c1, float c2, float c3) {
    float group = 0.0;
    if (c1 > 0.5) {                       // 修正第 0 组
        w0 = combinePair(w0, w1, c1);
        w1 = 0.0;
    } else {
        group = 1.0;                      // 第 1 个另起一组
    }
    if (c2 > 0.5) {
        if (group < 0.5) w0 = combinePair(w0, w2, c2);
        else             w1 = combinePair(w1, w2, c2);
        w2 = 0.0;
    } else {
        group = 2.0;
    }
    if (c3 > 0.5) {
        if      (group < 0.5) w0 = combinePair(w0, w3, c3);
        else if (group < 1.5) w1 = combinePair(w1, w3, c3);
        else                  w2 = combinePair(w2, w3, c3);
        w3 = 0.0;
    }
}

/// 用已归组的权重把局部调整混上去。权重为 0 时原样返回。
vec3 applyMask(vec3 c, float w,
               float temperature, float tint, float exposure, float contrast,
               float highlights, float shadows, float saturation,
               float clarity, float detailFar) {
    if (w <= 0.001) return c;
    vec3 base = clamp(c, 0.0, 1.0);
    vec3 local = applyLocalOf(base, temperature, tint, exposure, contrast,
                              highlights, shadows, saturation,
                              clarity, detailFar);
    return mix(c, local, clamp(w, 0.0, 1.0));
}

/// 8 点圆周平均，半径由 `dt` 给（已经乘过 `texel`）。
///
/// 「明暗平整」要用两个尺度各取一次均值，差值才是**低频**。抄两份循环
/// 看着更直白，但两个尺度必须用**同一组方向**：方向不一致时差值里会
/// 混进各向异性残差，脸上出现斜向的明暗条纹，而且只在某些角度看得见。
vec3 ringAvg(vec2 tuv, vec2 dt) {
    return (texture(uImage, clamp(tuv + vec2(dt.x, 0.0), 0.0, 1.0)).rgb +
            texture(uImage, clamp(tuv - vec2(dt.x, 0.0), 0.0, 1.0)).rgb +
            texture(uImage, clamp(tuv + vec2(0.0, dt.y), 0.0, 1.0)).rgb +
            texture(uImage, clamp(tuv - vec2(0.0, dt.y), 0.0, 1.0)).rgb +
            texture(uImage, clamp(tuv + dt * 0.707, 0.0, 1.0)).rgb +
            texture(uImage, clamp(tuv - dt * 0.707, 0.0, 1.0)).rgb +
            texture(uImage, clamp(tuv + vec2(dt.x, -dt.y) * 0.707, 0.0, 1.0)).rgb +
            texture(uImage, clamp(tuv + vec2(-dt.x, dt.y) * 0.707, 0.0, 1.0)).rgb)
           / 8.0;
}

void main() {
    // 显示空间坐标：暗角、局部蒙版这些几何一律用它。
    vec2 uv = FlutterFragCoord().xy / uSize;
    vec2 texel = 1.0 / uSize;

    // 纹理空间坐标。离屏渲染出来的图（裁剪/几何的产物、以及任何 toImage 结果）
    // 在部分引擎上的纹理行序与解码出来的图相反，采样时 y 是反的，而 drawImage
    // 会自动补偿——所以只有「用着色器采样它」时才需要翻回来。
    // 标记由 Dart 侧按图片来源给出，只影响取色，不影响上面的几何。
    //
    // 镜头畸变在这里处理：只动**采样坐标**，不动 uv。于是画面内容被拉直 /
    // 弯出去，而蒙版、暗角这些几何量仍然按屏幕坐标算——和 Lightroom
    // 「镜头校正是改图像内容，不是重新摆放蒙版」的语义一致。
    vec2 suv = uv;
    if (abs(uLensDistort) > 0.5) {
        float k = uLensDistort / 100.0;
        // 画面中心为原点，r2 归一到 0..2（对角线约等于 2），
        // 这样同一数值在不同画幅上的观感差不多。
        vec2 d = uv - 0.5;
        float r2 = dot(d, d) * 4.0;
        // 0.08 是「满值 ±100 在边角位移约 16%」。真实镜头的残余畸变通常
        // 只有几个百分点，系数再大就会把画面拉成万花筒——第一版用 0.22，
        // 拖到 -58 时房子已经歪得认不出来了。
        suv = 0.5 + d * (1.0 + k * 0.08 * r2);
        // 校正会把边角往外/往里推，露出画面之外。轻微反向缩放补掉，
        // 代价是四周裁掉一点点——比让用户看见一条黑边好。
        float zoom = 1.0 + abs(k) * 0.055;
        suv = 0.5 + (suv - 0.5) / zoom;
    }
    suv = clamp(suv, 0.0, 1.0);

    // 0.2 液化：位移场只动**取样坐标**，蒙版 / 暗角这些几何量仍按屏幕
    // 坐标算——和镜头畸变同一个语义（改的是图像内容，不是重新摆蒙版）。
    // A 通道是这一点的权重，边缘处按权重淡出，推拉才不会留下一条硬缝。
    vec4 warpv = texture(uWarp, uv);
    if (warpv.a > 0.002) {
        vec2 woff = (warpv.rg - 0.5) * (2.0 * kWarpMaxOffset);
        suv = clamp(suv + woff * warpv.a, 0.0, 1.0);
    }

    // 0.25 面部整形：478 点算出的位移场（瘦脸 / 大眼 / 脸型 / 眼鼻唇）。
    //
    // 同样只动取样坐标，蒙版与暗角不动。纹理只覆盖脸的**包围盒**——
    // 把 256×256 摊到整幅画面上，一只眼睛只剩三四个像素，大眼会糊成
    // 一团。所以先做一次「画面 uv → 纹理 uv」的线性映射，框外直接跳过。
    //
    // 这里刻意**不乘 A**：A 只是「这点有没有位移」的开关，边界的平滑
    // 过渡已经由 RG 的双线性插值给出。再乘一次等于把边界效果打对折。
    if (uFaceWarpOn > 0.5) {
        vec2 r0 = vec2(uFaceWarpL, uFaceWarpT);
        vec2 rs = max(vec2(uFaceWarpR, uFaceWarpB) - r0, vec2(1e-4));
        vec2 st = (uv - r0) / rs;
        if (st.x >= 0.0 && st.x <= 1.0 && st.y >= 0.0 && st.y <= 1.0) {
            vec4 fw = texture(uFaceWarp, st);
            if (fw.a > 0.002) {
                suv = clamp(suv + (fw.rg - 0.5) * (2.0 * kFaceWarpMax),
                            0.0, 1.0);
            }
        }
    }

    // 0.255 身形补全：瘦身 / 丰胸 / 提胸 / 美臀。
    //
    // 四项都是**取样坐标的位移**，和面部整形同一个语义：改的是图像内容，
    // 蒙版与暗角仍按屏幕坐标算。没走位移场纹理，是因为它们只需要「以某条
    // 线为中心的一维拉伸 / 一个椭圆内的径向推拉」，而锚点（肩/腰/臀线 +
    // 三个半宽）已经在 bodyBase 里，再烘一张 256 图是纯开销。
    //
    // 门控一律**双向有界**（bodyBand）：单边门控会让头、肩、背景一起
    // 跟着动，那是最容易被一眼看穿的假。
    if (uBodyCov > 0.5) {
        float shb = uBodyShoulder;
        float wab = uBodyWaist;
        float hpb = uBodyHip;
        float topb = (hpb > shb) ? hpb : wab;
        if (topb > shb + 0.02) {
            // 瘦身：取样点朝**外**取 ⇒ 内容朝内收。
            if (uSlimBody > 0.5) {
                float amt = uSlimBody / 100.0 * 0.055;
                float band = bodyBand(suv.y, shb, topb, 0.08);
                suv.x += (suv.x - uBodyCx) * amt * band;
            }
            // 丰胸：以胸廓中心为圆心的径向外扩（取样点朝内取）。
            if (uChestFull > 0.5) {
                float amt = uChestFull / 100.0 * 0.050;
                vec2 c0 = vec2(uBodyCx, mix(shb, wab, 0.42));
                vec2 sd = vec2(max(uBodyWaHalf, 0.03) * 1.25,
                               max((wab - shb) * 0.55, 0.02));
                float fall = 1.0 - smoothstep(0.30, 1.0,
                                              length((suv - c0) / sd));
                suv -= (suv - c0) * (amt * fall);
            }
            // 提胸：内容上移 ⇒ 取样点朝下。
            if (abs(uChestUp) > 0.5) {
                float amt = uChestUp / 100.0 * 0.035;
                float band = bodyBand(suv.y, shb, wab, 0.10);
                suv.y += amt * band;
            }
            // 美臀：臀线附近内容上移 ⇒ 取样点朝下。半身照 hpb = −1，
            // 这一项直接不执行（不是算个假的）。
            if (uHipUp > 0.5 && hpb > 0.0) {
                float amt = uHipUp / 100.0 * 0.040;
                float band = bodyBand(suv.y, max(hpb - 0.10, shb + 0.02),
                                      min(hpb + 0.10, 0.99), 0.06);
                suv.y += amt * band;
            }
        }
    }

    // 0.26 解析式五官几何：**降级路径**。
    //
    // 位移场要 478 点才烘得出来，而 478 点不落盘（太胖）。所以「重开一张
    // 老照片 / 缩略图 / 只有锚点没有特征」这些情况下用的是这四行公式。
    // 它们跟位移场互斥（uFaceWarpOn 门控），不会双算。
    //
    // 这段代码看起来是「活着的死代码」：保留它也是为了让 uniform 声明
    // 顺序不变——删掉 uSlimFace / uBigEyes 的读取，编译器会把这两个
    // uniform 裁掉，后面所有 uniform 的槽位整体前移一位，Dart 侧按索引
    // 写值就全部错位，而且不报错。
    if (uFaceOn > 0.5 && uFaceWarpOn < 0.5) {
        float fd = max(uFaceEye, 0.02);
        vec2 q = faceSpace(suv);
        vec2 dq = vec2(0.0);
        if (uBigEyes > 0.5) {
            // 取样点朝瞳孔收 ⇒ 视网膜上的影像变大。0.34 是「拉满约 1.5 倍」
            // 换算回来的系数：m = 1/(1-0.34) ≈ 1.5。
            float amt = uBigEyes / 100.0 * 0.34;
            vec2 relL = q - vec2(-0.5 * fd, 0.0);
            vec2 relR = q - vec2( 0.5 * fd, 0.0);
            float fallL = 1.0 - smoothstep(0.0, fd * 0.80, length(relL));
            float fallR = 1.0 - smoothstep(0.0, fd * 0.80, length(relR));
            dq -= relL * (fallL * amt) + relR * (fallR * amt);
        }
        if (uSlimFace > 0.5) {
            // 取样点朝**外**取 ⇒ 脸缘看起来往里收。
            //
            // 横向起点必须落在鼻翼**外侧**：从 0.10fd 起，鼻子会被一起
            // 压窄，出来是「瘦脸把鼻子也瘦了」。0.42fd 大致是颧骨内侧，
            // 再往里就是鼻梁，一点都不能动。
            float amt = uSlimFace / 100.0 * 0.24;
            float ax = abs(q.x);
            float bandY = smoothstep(-0.10 * fd, 0.60 * fd, q.y)
                        * (1.0 - smoothstep(1.20 * fd, 1.70 * fd, q.y));
            // 峰值落在颧骨外侧（0.80fd），往 1.60fd 缓慢衰减到 0。
            //
            // 衰减段不能短：位移的**梯度**才是让碎发变成条纹的原因，
            // 不是位移本身。在 0.24fd 的距离里从满值掉到 0，脸缘外的
            // 每根头发都会被横向拉开一道；拉到 0.80fd 之后梯度减半，
            // 条纹就看不见了。
            float bandX = smoothstep(0.40 * fd, 0.80 * fd, ax)
                        * (1.0 - smoothstep(0.85 * fd, 1.60 * fd, ax));
            float side = q.x < 0.0 ? -1.0 : 1.0;
            dq.x += side * (amt * fd * 0.55 * bandY * bandX);
        }
        suv = clamp(suv + faceToUv(dq), 0.0, 1.0);
    }

    // 0.3 身体美型：同样只动取样坐标。顺序是先纵向后横向——纵向改完 y，
    // 横向的「这是不是腰、这是不是腿」才落在正确的部位上。
    if (uBodyCov > 0.01) {
        float bdTop = uBodyTop;
        float bdBot = uBodyBottom;
        float bdChin = uBodyChin;
        float bdSh = uBodyShoulder;
        float bdWa = uBodyWaist;
        // 半身照没有臀线：用腰到画面底部 35% 的位置顶替，瘦腰的窗口才有个下界。
        float bdHip = uBodyHip > 0.0 ? uBodyHip : bdWa + (bdBot - bdWa) * 0.35;
        float bdCr = uBodyCrotch;
        float bdKnee = uBodyKnee;
        float bdHH = max(uBodyHeadH, 0.04);
        float bdShH = max(uBodyShHalf, 0.02);
        float bdWaH = max(uBodyWaHalf, 0.02);
        float bdHipH = max(uBodyHipHalf, 0.02);
        float bdSpan = max(bdBot - bdTop, 0.05);

        // —— 纵向 ——
        // 肩颈左右混合权重：0 = 画面左侧，1 = 画面右侧。
        // 中轴附近留一段渐变而不是直接 if，否则只调一侧时中线两侧
        // 的位移幅度突然跳变，会拉出一道竖纹。
        float bdSideW = smoothstep(-0.05, 0.05, suv.x - uBodyCx);

        if (uHeighten > 0.5) {
            suv.y = bodyStretch(suv.y, bdTop, bdBot, uHeighten / 100.0 * 0.10);
        }
        if (abs(uWaistLength) > 0.5 && bdHip > bdWa) {
            suv.y = bodyStretch(suv.y, bdWa, bdHip, uWaistLength / 100.0 * 0.05);
        }
        if (uLengthenLeg > 0.5 && bdCr > 0.0 && bdKnee > bdCr) {
            // 满值 1.25 倍（像素蛋糕的 RenderDegreeRanges 也是 1.0→1.255）。
            // 大腿 / 小腿两个滑杆只决定这 25% 怎么分，不叠加总量。
            float sAll = uLengthenLeg / 100.0 * 0.25;
            float wt = max(1.0 + uLegThigh / 100.0 * 0.7, 0.15);
            float ws = max(1.0 + uLegShank / 100.0 * 0.7, 0.15);
            float sum = wt + ws;
            suv.y = bodyStretchLegs(suv.y, bdChin, bdCr, bdKnee, bdBot,
                                    sAll * 2.0 * wt / sum,
                                    sAll * 2.0 * ws / sum);
        }
        float vNeckLen = mix(uNeckLength, uNeckLengthR, bdSideW);
        if ((abs(uNeckLength) > 0.5 || abs(uNeckLengthR) > 0.5) && bdSh > bdChin) {
            // 脖长**不做归一化**：归一化会把脸一起压扁。这里只拉颈段，
            // 下方整体平移，量控制在 6% 画幅内，脚底那一点拉伸看不出来。
            float sN = vNeckLen / 100.0 * 0.06;
            float lN = bdSh - bdChin;
            if (suv.y > bdChin && suv.y < bdSh) {
                suv.y = bdChin + (suv.y - bdChin) / (1.0 + sN);
            } else if (suv.y >= bdSh) {
                suv.y -= lN * sN / (1.0 + sN);
            }
        }

        // —— 横向 ——（取样点朝外 = 内容被收；朝内 = 内容被撑开）
        float bdSd = suv.x < uBodyCx ? -1.0 : 1.0;
        float bdAx = abs(suv.x - uBodyCx);

        if (abs(uBodyAuto) > 0.5) {
            // 满值每侧收 3% 画幅，并且**轮廓外一个半宽就衰减到 0**：
            // 等量位移会把背景一起拉，有纹理的墙会出现随滑杆移动的糊带。
            float ref = bodyHalfAt(suv.y, bdSh, bdWa, bdHip, bdShH, bdWaH, bdHipH);
            float wn = 1.0 - smoothstep(1.05, 1.85, bdAx / max(ref, 0.02));
            // 头不参与：头窄得靠「小头」，让塑形把脸也压窄会变成尖头人。
            // 从颈根到肩下一点淡入，脖子跟着收一半是自然的。
            float headGate = smoothstep(bdChin, mix(bdSh, bdWa, 0.15), suv.y);
            suv.x += bdSd * (uBodyAuto / 100.0 * 0.030)
                   * bodyBand(suv.y, bdTop, bdBot, bdSpan * 0.12) * wn * headGate;
        }
        if (abs(uShoulderWidth) > 0.5) {
            float amt = uShoulderWidth / 100.0 * 0.035;
            float wy = bodyBand(suv.y,
                               bdSh - (bdWa - bdSh) * 0.30,
                               bdSh + (bdWa - bdSh) * 0.30,
                               max((bdWa - bdSh) * 0.35, 0.01));
            float wn = 1.0 - smoothstep(0.55, 1.25, bdAx / bdShH);
            suv.x -= bdSd * amt * wy * wn;
        }
        if (uSlimWaist > 0.5) {
            float wy = bodyBand(suv.y,
                               bdWa - (bdHip - bdWa) * 0.50,
                               bdWa + (bdHip - bdWa) * 0.50,
                               max((bdHip - bdWa) * 0.45, 0.01));
            // 只在腰的「半宽」以内收：超出去的已经是手臂和背景，
            // 一起收会把背景拉进来，出现一条随滑杆移动的暗带。
            float wn = 1.0 - smoothstep(0.78, 1.28, bdAx / bdWaH);
            suv.x += bdSd * (uSlimWaist / 100.0 * 0.040) * wy * wn;
        }
        if (uSlimArm > 0.5) {
            // 手臂在躯干外缘之外：窗口卡在肩线的 0.85..2.0 倍半宽，
            // 幅度给得比瘦腰小一半，宁可少收也不要啃到背景。
            float wy = bodyBand(suv.y, bdSh + (bdWa - bdSh) * 0.10, bdWa,
                                max((bdWa - bdSh) * 0.40, 0.01));
            float wn = smoothstep(0.85, 1.15, bdAx / bdShH)
                     * (1.0 - smoothstep(1.45, 2.00, bdAx / bdShH));
            suv.x += bdSd * (uSlimArm / 100.0 * 0.026) * wy * wn;
        }
        if (bdCr > 0.0 && bdKnee > bdCr) {
            // 腿按「距离中轴的相对位置」收外侧：内侧不动，于是腿变细而
            // 两腿间隙自然变大——比把两条腿往中间挤自然得多。
            float wn = smoothstep(0.18, 0.42, bdAx / max(bdHipH * 0.60, 0.02))
                     * (1.0 - smoothstep(0.95, 1.45, bdAx / max(bdHipH * 0.60, 0.02)));
            if (uSlimThigh > 0.5) {
                float wy = bodyBand(suv.y, bdCr, bdKnee, max((bdKnee - bdCr) * 0.45, 0.01));
                suv.x += bdSd * (uSlimThigh / 100.0 * 0.032) * wy * wn;
            }
            if (uSlimShank > 0.5) {
                float wy = bodyBand(suv.y, bdKnee, bdBot, max((bdBot - bdKnee) * 0.45, 0.01));
                suv.x += bdSd * (uSlimShank / 100.0 * 0.030) * wy * wn;
            }
        }
        float vSlimNeck = mix(uSlimNeck, uSlimNeckR, bdSideW);
        if (vSlimNeck > 0.5 && bdSh > bdChin) {
            // 脖子半宽约是肩半宽的 0.4：用肩宽当尺子比凭空猜绝对值稳。
            float wn = 1.0 - smoothstep(0.85, 1.35, bdAx / max(bdShH * 0.42, 0.015));
            float wy = bodyBand(suv.y, bdChin, bdSh, max((bdSh - bdChin) * 0.35, 0.01));
            suv.x += bdSd * (vSlimNeck / 100.0 * 0.020) * wy * wn;
        }
        float vSwanNeck = mix(uSwanNeck, uSwanNeckR, bdSideW);
        if (vSwanNeck > 0.5 && bdSh > bdChin) {
            // 天鹅颈 = 颈侧内收 + 斜方肌下压。下压是「取样点往上取」，
            // 这样屏幕上那一段显示的是它上方的颈线，视觉上被压平。
            float a = vSwanNeck / 100.0;
            suv.x += bdSd * a * 0.016
                   * bodyBand(suv.y, bdChin, bdSh + (bdWa - bdSh) * 0.10, max((bdSh - bdChin) * 0.40, 0.01))
                   * (1.0 - smoothstep(0.70, 1.50, bdAx / max(bdShH * 0.75, 0.02)));
            float wn = smoothstep(0.45, 0.85, bdAx / bdShH)
                     * (1.0 - smoothstep(1.00, 1.60, bdAx / bdShH));
            float wy = bodyBand(suv.y,
                                bdSh - (bdWa - bdSh) * 0.45,
                                bdSh + (bdWa - bdSh) * 0.25,
                                max((bdWa - bdSh) * 0.30, 0.01));
            suv.y -= a * 0.022 * wy * wn;
        }
        float vRightShoulder = mix(uRightShoulder, uRightShoulderR, bdSideW);
        if (vRightShoulder > 0.5) {
            // 直角肩：肩头外侧上提。取样点往下取 ⇒ 屏幕上的肩线往上走。
            float wn = smoothstep(0.60, 0.95, bdAx / bdShH)
                     * (1.0 - smoothstep(1.15, 1.75, bdAx / bdShH));
            float wy = bodyBand(suv.y,
                                bdSh - (bdWa - bdSh) * 0.35,
                                bdSh + (bdWa - bdSh) * 0.20,
                                max((bdWa - bdSh) * 0.25, 0.01));
            suv.y += (vRightShoulder / 100.0) * 0.020 * wy * wn;
        }
        if (uSmallHead > 0.5) {
            // 小头：以头中心做椭圆缩放（头是竖的，横向半径取 0.92）。
            // 取样点远离中心 ⇒ 屏幕上头部变小。
            vec2 hc = vec2(uBodyCx, (bdTop + bdChin) * 0.5);
            vec2 rel = suv - hc;
            float r = max(bdHH * 1.15, 0.04);
            float dd = length(vec2(rel.x / (r * 0.92), rel.y / r));
            float w = 1.0 - smoothstep(0.70, 1.02, dd);
            suv = mix(suv, hc + rel * (1.0 + uSmallHead / 100.0 * 0.20), w);
        }

        suv = clamp(suv, 0.0, 1.0);
    }

    vec2 tuv = uFlipY > 0.5 ? vec2(suv.x, 1.0 - suv.y) : suv;

    // 「这块像素不是人」的权重，给换天空用。
    //
    // 默认 1（没有人像分割时整幅都算背景）：换天空在一张**没有人物的风景照**
    // 上最常用，而那种照片分割不出人物、`uSegOn=0`。写成 1 而不是 0，
    // 天空块才能独立于人物掩码工作；有掩码时下面会用 `segSoftBg` 覆盖它。
    float skyBgW = 1.0;

    // 0.03 眼瞳大小：把取样点朝瞳心收 ⇒ 虹膜被放大、眼白占比变小。
    //
    // 为什么不跟「大眼」一起进位移场：大眼是**几何形变**（眼裂、眼睑一起
    // 变形），而瞳孔大小是**内容倍率**——只换虹膜与眼白的比例，眼裂一点
    // 不能动。位移场是 478 点烘出来的 256 方格，一格就是 1/256 画面宽，
    // 正脸特写下约 4 像素，而虹膜直径才二三十像素，烘进去会糊成一圈方块。
    //
    // 半径取 0.44 个眼半宽：人眼虹膜直径约等于睑裂宽度的 0.42，也就是
    // 归一化半径 0.44 处正是虹膜外缘。倍率在那里最强、到 0.95 衰减到 0，
    // 所以眼白靠外那圈被压薄，而眼角与眼睑不动。拉满朝心收 0.30，对应
    // 虹膜放大约 1/(1-0.30) ≈ 1.4 倍——再多就成猫眼了。
    if (uEyeGeomOn > 0.5 && uPupilSize > 0.5) {
        float amt = uPupilSize / 100.0;
        for (int ei = 0; ei < 2; ei++) {
            float ecx = (ei == 0) ? uEyeLCx : uEyeRCx;
            float ecy = (ei == 0) ? uEyeLCy : uEyeRCy;
            float ehw = max((ei == 0) ? uEyeLHw : uEyeRHw, 1e-4);
            float ehh = max((ei == 0) ? uEyeLHh : uEyeRHh, 1e-4);
            vec2 rel = suv - vec2(ecx, ecy);
            float rr = length(vec2(rel.x / ehw, rel.y / ehh));
            float w = 1.0 - smoothstep(0.30, 0.95, rr);
            suv -= rel * (w * amt * 0.30);
        }
        suv = clamp(suv, 0.0, 1.0);
        tuv = uFlipY > 0.5 ? vec2(suv.x, 1.0 - suv.y) : suv;
    }

    // 0. 取样（去除色差：R/B 通道反向偏移）
    vec3 c;
    if (uChromatic > 0.5) {
        vec2 shift = (uv - 0.5) * (uChromatic / 100.0) * 0.006;
        c.r = texture(uImage, clamp(tuv + shift, 0.0, 1.0)).r;
        c.g = texture(uImage, tuv).g;
        c.b = texture(uImage, clamp(tuv - shift, 0.0, 1.0)).b;
    } else {
        c = texture(uImage, tuv).rgb;
    }

    // 0.4 修复画笔：RG 是「从哪儿取像素」的偏移，A 是这一点抹上去的强度。
    // 不是真的抹除再补画，而是把邻域的像素搬过来——所以羽化必须够软，
    // 否则会看到一块边界清楚的补丁（那正是我们要避免的观感）。
    vec4 healv = texture(uHeal, uv);
    if (healv.a > 0.002) {
        vec2 hoff = (healv.rg - 0.5) * (2.0 * kHealMaxOffset);
        vec2 hdisp = clamp(suv + hoff, 0.0, 1.0);
        vec2 htuv = uFlipY > 0.5 ? vec2(hdisp.x, 1.0 - hdisp.y) : hdisp;
        vec3 hs = texture(uImage, htuv).rgb;
        // 留 12% 原色：完全换成取样点会让这块皮肤少一点本来的血色与
        // 噪点纹理，反而显眼。
        c = mix(c, mix(hs, c, 0.12), healv.a);
    }

    // 0.55 瑕疵清除（sampler 8）
    //
    // 磨皮做不到这件事：它是保边平滑，压的是整片高频，痘淡了但毛孔也没
    // 了。祛痘要的是**只把那一小块换掉**——所以先用 DoG + 连通域在 Dart
    // 侧把痘、斑、汗珠找出来（lib/adjust/blemish.dart），在这儿按图施工。
    //
    // 替换的取法：在半径内采 8 个方向，把「比中心亮」和「比中心暗」的
    // 各平均一遍。中心是痘（暗）时用亮的那个平均值填，中心是汗珠（亮）
    // 时用暗的填。比起「取邻域最大值」不会跳到反光点上、比起「整片模糊」
    // 又不会把旁边的毛孔抹掉。
    if (uBlemishOn > 0.5) {
        vec4 bm = texture(uBlemishMap, uv);
        float wDark = bm.r * (uBlemish / 100.0);
        float wSpot = bm.g * (uBlemishSpot / 100.0);
        float wShine = bm.b * (uBlemishShine / 100.0);
        // A 通道装的是**线状**瑕疵，而且把两类压在了同一个通道的两个
        // 半区里：`[0, 0.49]` 是红血丝，`[0.51, 1]` 是双眼皮贴。
        //
        // 为什么要分流：两个滑杆读同一个通道时，「祛双眼皮贴」会把血丝
        // 的点也按胶带处理（胶带的做法是「拿邻域暗色填回来」）。真机上
        // 实测：只在两只上眼皮贴了胶带的照片，拖「祛双眼皮贴」到 100，
        // 胶带一个像素没变，脸颊与眼角的 13 块亮斑被压暗——那 13 块正是
        // 红血丝通道撒的点。分流之后每个滑杆只碰自己那一类。
        //
        // 中间留 0.49–0.51 死区：A 是 8 位，0.5 落到第 128 级是 0.50196，
        // 正好跨线。
        float aVein = clamp(bm.a / 0.49, 0.0, 1.0) * (1.0 - step(0.5, bm.a));
        float aTape = clamp((bm.a - 0.51) / 0.49, 0.0, 1.0);
        //
        // 各自再**收紧**（0.40–0.85 的 smoothstep），把一片软糊的权重
        // 变成「只有点子中心附近才算数」。
        //
        // 为什么：一条 2–3 px 的红线在 512 的分析图上要撒半径 4.5 的软圆
        // 才不会被双线性采样稀释掉，而这片十几像素宽的带子会顺手盖住
        // **旁边的雀斑**。雀斑的 R/G 与血丝同档（实测都是 1.55 上下），
        // 于是拖满之后红线是淡了，脸颊上却多出一片「发灰的斑驳」——
        // 用户看到的是「把脸弄脏了」。收紧之后带子的有效宽度回到跟线
        // 同量级，雀斑在带子外围，权重自动归零。
        float wVein = smoothstep(0.40, 0.85, aVein) * (uBlemishVein / 100.0);
        float wTape = smoothstep(0.40, 0.85, aTape) * (uBlemishTape / 100.0);
        if (max(max(wDark, max(wSpot, wShine)), max(wVein, wTape)) > 0.004) {
            // v1.3.53：不再「搬别处的像素」。
            //
            // 旧写法在 8 个方向里挑**最亮**的样本平均，再拿它把整块
            // 像素换掉。两个后果：均匀皮肤上会挑到眼白、鼻尖高光、额头
            // 油点，mix 进来就是一枚白补丁；而且这一块的毛孔与色相一起
            // 没了，手机上非常显眼。真机取证（v1.3.52 棚拍人像）：祛痘
            // 拉满只改了 2691 个像素，改的全是额头与脸颊的高光，痘一颗
            // 没动；检测同时报出 207 处「瑕疵」，绝大多数是睫毛根、鼻翼
            // 沟与发际碎影。
            //
            // 现在只做**亮度归一**：以这一片皮肤的双环均值为参考，把当前
            // 像素的明暗按乘法拉回去。乘法保留色相比例与毛孔纹理，不会
            // 出现「一块没纹理的平皮」。
            float rpx = 10.0 * clamp(max(uSize.x, uSize.y) / 1400.0, 0.7, 4.0);
            vec2 dt = texel * rpx;
            // 双环：单环正好落在另一颗痘 / 一根发丝上时会被带偏，外环把
            // 参考值拉回这片皮肤的底色。
            vec3 ref = mix(ringAvg(tuv, dt), ringAvg(tuv, dt * 1.8), 0.35);
            // 基准一律取**原图**：c 已经被美白 / 匀肤 / 三维重塑改过，
            // 拿它去比原图的邻域均值等于混了两套颜色空间。
            vec3 blRaw = texture(uImage, tuv).rgb;
            float lcRaw = max(lumaOf(blRaw), 0.02);
            float lr = max(lumaOf(ref), 0.02);
            // 极暗（睫毛 / 鼻孔）与极亮（眼白 / 镜面高光）不施工：
            // 掩码歪一格时，这两类最容易被刷成一枚白斑。
            float safe = smoothstep(0.16, 0.30, lcRaw) *
                         (1.0 - smoothstep(0.90, 0.99, lcRaw));
            float ratio = clamp(lr / lcRaw, 0.72, 1.45);
            float wP = clamp(max(max(wDark, wSpot), wShine), 0.0, 1.0) * safe;
            c *= mix(1.0, ratio, wP * 0.80);
            // 痘的红晕、斑的褐色：只在掩码内把色度往中性收一点点。
            // 不带参考色的亮度，所以美白过的照片上不会冒出一块原色斑点。
            c = mix(c, vec3(lumaOf(c)), wP * 0.20);
            // 双眼皮贴：亮条压回周围皮肤，不换一粒来源不明的暗像素。
            c = mix(c, ref, clamp(wTape, 0.0, 1.0) * 0.55);
        }
        // 红血丝不换像素、只改颜色：它是一条**红色**的细纹，明暗和周围
        // 皮肤差不多。削掉多余的红再补一点血色，纹理与毛孔一格不动——
        // 换成邻域像素反而会抹出一条没毛孔的白线。
        if (wVein > 0.004) {
            float rg = c.r / max(c.g, 0.02);
            // 门控：只有「红得明显超出皮肤常态」的像素才动。
            //
            // 1.30–1.55 这一档是实测出来的：皮肤 R/G 在 1.30–1.47、
            // 唇与血丝在 1.57–1.93。但**血丝在画面上永远不是纯色**——
            // 一条 1–2 px 的细线缩到预览尺寸后，每个像素都是线和皮肤的
            // 混合，实测 R/G 落在 1.50–1.60。
            //
            // 门控写成 1.45–1.65 时这些混合像素只拿到 0.28 的权重，滑杆
            // 拖到 97 也只降 8% 的红（看上去像没生效）。改成从 1.30 起跳
            // 后混合像素拿到 0.85，而**纯皮肤**（1.35）只有 0.18——再乘上
            // 掩码（只铺在血管上，带宽十几个像素），脸上其他位置几乎
            // 不动（实测整块脸颊 R-G 只降 1.3%）。
            float gate = smoothstep(1.30, 1.44, rg);
            // 暗部不参与：睫毛、眉丝也是「细长 + 偏红」，形状上与血丝
            // 没有区别。检测侧已经把眼睑 / 眉毛整块挖掉了，这里是第二道
            // 保险——换一张锚点偏了的照片时，至少不会把睫毛染成绿色。
            // 皮肤 lq 在 0.5 以上，睫毛 0.10–0.20，0.16–0.34 这一档
            // 卡在两者中间。
            float lit = smoothstep(0.16, 0.34, lumaOf(c));
            float k = clamp(wVein, 0.0, 1.0) * gate * lit;
            // **只削掉「比绿蓝多出来的那部分红」**，不要做 R→G 的替换。
            //
            // 替换式写法（`c.r = mix(c.r, max(c.g, c.b) * 1.02, k)`）在
            // k→1 时会把 R 压到 G 以下，再叠上后面给 G/B 补的那点增益，
            // R/G 就翻到 1 以下——睫毛整片变绿，脸颊上的血丝变成灰线。
            // 「修一处坏两处」比不修还糟。
            //
            // 削「超出的那部分」是单调的：无论 k 多大，R 都只会逼近
            // 1.30 * max(G, B)，永远不会掉到 G 以下，色相只往中性走。
            //
            // **目标必须等于皮肤本底**（实测 1.34–1.45），不能更低。
            // 试过 1.15：血丝本身确实淡了，但掩码是一条约二十像素宽的
            // 带子，带子里那些**本来就没问题的皮肤**（R/G 1.35）也会被
            // 削到 1.15——一片发青发灰的斑块贴在脸颊上。数值上 R 仍然
            // 高于 G（所以不是「绿」），但放在暖肤色里看就是一块霉斑。
            // 定在 1.30 之后，带内的健康皮肤差值只有两三档，肉眼看不
            // 出来；而血丝自己（1.55 以上）会被削掉二十几档。
            float excess = max(0.0, c.r - max(c.g, c.b) * 1.30);
            c.r -= excess * clamp(k, 0.0, 1.0);
            c.g *= 1.0 + 0.018 * k;
            c.b *= 1.0 + 0.012 * k;
        }
    }

    // 0.6 人像美颜（只作用于肤色区域）
    // 「明暗平整」必须进这道门。它是唯一一项**不依赖磨皮**也能独立生效的
    // 美颜参数（压的是低频明暗，不是毛孔），漏进来之前它单独拖动完全没有
    // 反应——实测把滑杆拉到 94，整张截图与原图逐像素相同，连一个像素都
    // 没变，而面板上数字明明在动。
    //
    // 「皮肤质感」不加：它只改「磨皮回加多少细节」，磨皮本身是 0 时它该
    // 什么都不做，进了门反而白算一遍 12 次采样。
    float beautyMax = max(max(uBeautyAuto,
                              max(uSkinSmooth, max(uSkinEven, uSkinWhiten))),
                          uSkinLevel);
    if (beautyMax > 0.5) {
        float auto = uBeautyAuto / 100.0;
        // 一键美颜按 0.75 / 0.70 / 0.55 的比例分配；单项滑杆取两者较大值，
        // 于是「先按一键、再单独加强磨皮」是叠加而不是互相覆盖。
        float amtSmooth = max(uSkinSmooth / 100.0, auto * 0.75);
        float amtEven   = max(uSkinEven   / 100.0, auto * 0.70);
        float amtWhite  = max(uSkinWhiten / 100.0, auto * 0.55);
        // 有分割掩码时以掩码为准：米色墙、木地板、米白背景布都能通过
        // 下面那套颜色判据，但它们的掩码是「背景」，权重直接归零。
        float skin = skinAt(c, uv);
        // 磨皮的**力度**系数：没做人脸定位时恒为 1（整脸一档，行为与
        // 加这个变量之前完全一样）。有锚点时按 T 区 / 眼周 / 唇周分档，
        // 见下面那段。
        float zone = 1.0;
        // 五官保护区：1 = 完全按皮肤处理，0 = 一点都不碰。
        // 没有锚点时恒为 1，行为与加这个变量之前逐像素一致。
        float featureKeep = 1.0;
        // 有人脸锚点时再叠一层空间门控。
        //
        // 只靠上面那三条颜色判据是不够的：暖灰色的墙、木地板、米色背景布
        // 完全满足「R>G>B + 中等饱和 + 中等亮度」，磨皮和美白会把背景一起
        // 磨掉、一起提亮（实测一张米色背景的棚拍，背景亮了 8 级）。
        // 没定位人脸时保留纯颜色判据——那是第一期的行为，不能因为
        // 加了门控就整个失效。
        if (uFaceOn > 0.5) {
            float fd = max(uFaceEye, 0.02);
            vec2 fq = faceSpace(uv);
            // 椭圆比脸框（1.06 / 1.36 个眼距）略大一圈，把脖子与耳朵
            // 带进来一点，1.0–1.5 之间软过渡，不会切出硬边。
            vec2 fq2 = vec2(fq.x / 1.30, (fq.y - 0.15 * fd) / 1.50);
            skin *= 1.0 - smoothstep(1.0, 1.5, length(fq2));

            // ——— 分区差异化磨皮 ———
            //
            // 同一档力度往整张脸上抹，是「廉价」最直接的来源：额头和鼻梁
            // 油脂多、毛孔粗，磨到七成还嫌不够；眼周皮肤只有 0.5 mm 厚，
            // 同样的力度会在上下眼睑磨出一层「磨砂玻璃」似的哑光，细纹
            // 反而更明显。所以力度按解剖位置分档，半径与细节保留率不变
            // （改半径会让同一张脸上出现两种纹理颗粒，一眼就看出拼接）。
            //
            // T 区从额头上方一路连到鼻梁，是一根**窄的竖带**；用椭圆会
            // 顺着两颊横着铺开，把脸颊也一起加到 +30%。
            float tz = (1.0 - smoothstep(0.16 * fd, 0.46 * fd, abs(fq.x)))
                     * smoothstep(-1.30 * fd, -1.02 * fd, fq.y)
                     * (1.0 - smoothstep(0.30 * fd, 0.58 * fd, fq.y));
            // 眼周：上下眼睑各一圈。两枚椭圆的横半径**不能**越过鼻梁：
            // 圆心在 ±0.52fd、横半径 0.46fd 时，内侧边缘落在 |x| = 0.06fd，
            // 中间那条鼻梁仍是 T 区。写成 0.54fd 时两枚在 x = 0 处重叠，
            // 鼻梁净系数变成 1 + 0.30 − 0.58 = 0.72，恰好是最该磨的地方
            // 反而被削弱。
            float ez = max(
                faceEllipse(fq, vec2(-0.52 * fd, 0.04 * fd),
                            vec2(0.46 * fd, 0.40 * fd)),
                faceEllipse(fq, vec2( 0.52 * fd, 0.04 * fd),
                            vec2(0.46 * fd, 0.40 * fd)));
            // 唇周：人中与嘴角的皮肤薄，磨狠了唇线会糊成一团。
            float lz = faceEllipse(fq, vec2(0.0, 1.18 * fd),
                                   vec2(0.68 * fd, 0.42 * fd));
            zone = clamp(1.0 + 0.30 * tz - 0.58 * ez - 0.46 * lz, 0.34, 1.32);

            // ——— 五官保护区（镂空）———
            //
            // zone 只调「磨皮力度」，眼周 / 唇周最低还有 0.34；明暗平整、
            // 匀肤、美白三项连 zone 都不挂，只有 skin 一层颜色权重。有
            // 分割掩码时 skinAt 把下限抬到 0.30，眼白、虹膜、唇色、鼻孔
            // 这些**根本不是皮肤**的像素照样被平均、被压低频、被往邻域
            // 色度上拉：眼窝和鼻影的立体结构就这么被抹平，与上一轮的
            // 分区重打光互相抵消。这就是「磨完像戴面具」的直接来源。
            //
            // 商业软件这一步靠脸部解析做五官镂空。这里没有解析图，用同一
            // 套 fq/fd 面部坐标生成连续权重，跟着 478 点锚点缩放；边界用
            // faceEllipse 软收，不会切出硬边。保护区比 zone 的眼周/唇周
            // **小一圈**——眼袋、卧蚕、法令纹是用户最想磨的地方，不能
            // 一起护住；眉毛单独一条，磨皮把眉丝糊成灰是最显眼的破绽。
            float eyeCore = max(
                faceEllipse(fq, vec2(-0.52 * fd, 0.00 * fd),
                            vec2(0.42 * fd, 0.26 * fd)),
                faceEllipse(fq, vec2( 0.52 * fd, 0.00 * fd),
                            vec2(0.42 * fd, 0.26 * fd)));
            float browCore = max(
                faceEllipse(fq, vec2(-0.56 * fd, -0.56 * fd),
                            vec2(0.40 * fd, 0.16 * fd)),
                faceEllipse(fq, vec2( 0.56 * fd, -0.56 * fd),
                            vec2(0.40 * fd, 0.16 * fd)));
            float lipCore = faceEllipse(fq, vec2(0.0, 1.18 * fd),
                                        vec2(0.52 * fd, 0.26 * fd));
            float nostrilCore = max(
                faceEllipse(fq, vec2(-0.20 * fd, 0.95 * fd),
                            vec2(0.13 * fd, 0.10 * fd)),
                faceEllipse(fq, vec2( 0.20 * fd, 0.95 * fd),
                            vec2(0.13 * fd, 0.10 * fd)));
            float feature = max(max(eyeCore, browCore),
                                max(lipCore, nostrilCore));
            // 留 12% 而不是归零：完全不动会在保护区四周留下「没磨过」的
            // 原图孤岛，颗粒和旁边对不上，一眼看得出拼接。
            featureKeep = 1.0 - 0.88 * feature;
        }
        // 一处乘下去，四项美颜（磨皮 / 明暗平整 / 匀肤 / 美白）同时收敛：
        // 分开在每个使用点各乘一次，迟早会漏掉一项——上一轮「立体」的
        // 阴影就是这样被削掉两次而失效的。
        skin *= featureKeep;
        if (skin > 0.002) {
            float l0b = lumaOf(c);
            // 平滑半径跟画面尺寸走：预览 1024 与导出 6000 上观感一致。
            float rpx = (2.0 + 10.0 * amtSmooth)
                      * clamp(max(uSize.x, uSize.y) / 1400.0, 0.7, 4.0);
            vec2 dt = texel * rpx;
            // 双边的容忍度必须**松**。雀斑、痘印、毛孔本身就是亮度边缘，
            // 权重一收紧就把它们当成「该保留的边界」，磨完跟没磨一样
            // （实测满值只把高频压掉 21%）。真正负责「不糊出皮肤」的是
            // 外面的 skinWeight：眼睛、嘴唇、发丝那里权重本来就是 0。
            float k = mix(60.0, 4.5, clamp(amtSmooth, 0.0, 1.0));
            // 12 个采样：内圈 4 个（0.55r）补过渡，外圈 8 个铺平大块。
            // 只用一圈时半径一大就漏采样，皮肤上会留下「没磨到的小岛」。
            vec4 acc = vec4(c, 1.0);
            acc += beautyTap(tuv, dt * 0.55, l0b, k);
            acc += beautyTap(tuv, -dt * 0.55, l0b, k);
            acc += beautyTap(tuv, vec2(dt.x, -dt.y) * 0.55, l0b, k);
            acc += beautyTap(tuv, vec2(-dt.x, dt.y) * 0.55, l0b, k);
            acc += beautyTap(tuv, vec2( dt.x,  0.0), l0b, k);
            acc += beautyTap(tuv, vec2(-dt.x,  0.0), l0b, k);
            acc += beautyTap(tuv, vec2( 0.0,  dt.y), l0b, k);
            acc += beautyTap(tuv, vec2( 0.0, -dt.y), l0b, k);
            acc += beautyTap(tuv, dt * 0.707, l0b, k);
            acc += beautyTap(tuv, -dt * 0.707, l0b, k);
            acc += beautyTap(tuv, vec2(dt.x, -dt.y) * 0.707, l0b, k);
            acc += beautyTap(tuv, vec2(-dt.x, dt.y) * 0.707, l0b, k);
            vec3 blurred = acc.rgb / max(acc.a, 0.0001);

            // 磨皮：回加一部分细节，保住皮肤的质感（完全抹平像塑料）。
            //
            // 回加多少由「皮肤质感」决定：0.25 是中性值，观感与加这个参数
            // 之前完全一致；正负两端把回加率拉到 1.00 / 0.05。
            // 上沿到 1.0：正值拉到顶时**完全恢复**原始纹理（磨皮归零），
            // 而不是「磨得轻一点」。只给到 0.62 时实测 +89 只把高频从原图
            // 的 70% 抬到 76%，滑杆看着有反应、手上没感觉。
            // 下沿到 0.05：一点细节都不回加就是一块橡皮鼻，宁可留一丝。
            float dd = uSkinDetail / 100.0;
            float dkeep = clamp(dd >= 0.0 ? 0.25 + 0.75 * dd : 0.25 + 0.20 * dd,
                                0.05, 1.0);
            vec3 smoothc = blurred + (c - blurred) * dkeep;
            // 负值方向必须**同时加重磨皮本身**，光压回加率等于没做。
            //
            // 原先负值只把回加率从 0.25 压到 0.05，行程不到正值的四分之一：
            // 磨皮 54 时拖到 −92，与 0 的两次截图逐像素相同（真机实测），
            // 用户看到的是「滑杆坏了、数字还照动」。负值的语义就是「更
            // 细腻」，所以让它把混合强度一起推到满（−100 ≈ 磨皮 100），
            // 两个方向叠加才有肉眼可见的变化。
            float amtDetail = dd < 0.0
                ? clamp(amtSmooth * (1.0 - 0.9 * dd), 0.0, 1.0)
                : clamp(amtSmooth, 0.0, 1.0);
            c = mix(c, smoothc, clamp(amtDetail * skin * zone, 0.0, 1.0));

            // 明暗平整：只压**低频**起伏，细节一像素不动。
            //
            // 两处写法上的坑，都是真机量出来的：
            //
            // ① 半径不能拿 `rpx` 算。`rpx` 跟着 `amtSmooth` 走，磨皮是 0 时
            //    它退到最小值，2.6 倍只有 5 个纹素——那不是「大半径均值」，
            //    就是又磨了一遍皮。实测单独拖这一项，3×3 高频掉了 63%、
            //    低频只掉 1%，跟参数名写的正好相反。这一项能独立生效，
            //    半径就必须独立：取画面短边的 4.5%（1080 预览约 48px、
            //    6000 导出约 270px），这是「一块受光不均」的尺度。
            // ② 补偿量必须是 `大半径均值 − 小半径均值`，不能是
            //    `大半径均值 − 当前像素`。后者把像素往 48px 均值上拉，
            //    细纹理也一起被拉平了（它就是「当前像素 − 均值」里的高频
            //    那部分）。两个均值相减只留下低频差，磨皮磨出来的
            //    `blurred` 正好当那个小半径基准。
            //
            // 只补 0.85 而不是全平：全平之后脸的立体感一起没了，出来像
            // 一张贴纸。高光处再收一道门，否则鼻梁会被抬成一片白。
            if (uSkinLevel > 0.5) {
                // 两个尺度各自独立取，**都不挂 `amtSmooth`**：这一项能单独
                // 用，半径就不能跟着磨皮的强度跑（磨皮是 0 时 rpx 只有 2 个
                // 纹素，跟像素本身差不多，「小尺度」退化成当前像素，一相减
                // 又把细纹一起补掉了）。大尺度取画面短边 4.5%、小尺度取它
                // 的 0.30，通带落在 13..41px（1080 预览）——正好是「一块
                // 受光不均」，毛孔级别的细节在这个尺度上两边一样，相减为 0。
                float rBig = max(0.045 * min(uSize.x, uSize.y), 12.0);
                float rSml = rBig * 0.30;
                vec3 big = ringAvg(tuv, texel * rBig);
                vec3 sml = ringAvg(tuv, texel * rSml);
                float lv = uSkinLevel / 100.0 * 0.85 * skin
                         * (1.0 - smoothstep(0.72, 0.98, l0b));
                c += vec3(lumaOf(big) - lumaOf(sml)) * lv;
            }


            // 匀肤：只把色度往邻域平均靠，亮度保持原样，于是肤色更匀
            // 但立体感（鼻影、脸颊的明暗）一点都不丢。
            float lb = lumaOf(blurred);
            vec3 chroma = c - vec3(lumaOf(c));
            vec3 chromaAvg = blurred - vec3(lb);
            float ce = clamp(amtEven * skin, 0.0, 1.0);
            c = vec3(lumaOf(c)) + mix(chroma, chromaAvg, ce);

            // 美白：暗处提得多、亮处几乎不动（高光不糊），同时轻微去黄。
            float lift = (1.0 - smoothstep(0.50, 1.00, l0b)) * amtWhite * skin;
            c += vec3(0.075, 0.062, 0.052) * lift;
            c.b += 0.022 * lift;
        }
    }

    // 0.62 按分割掩码生效的区域效果：背景虚化 / 头发柔顺 / 衣服平整
    //
    // 三者共用一件事：**只在掩码指定的通道里做低频处理**。权重直接来自
    // 掩码，所以效果边界与人物轮廓完全重合，不需要再叠空间衰减——
    // 这正是分割图存在的意义：以前「背景虚化」只能做成整幅模糊 + 晕影，
    // 因为根本不知道人物在哪。
    //
    // 没有掩码时整段跳过（uSegOn = 0），三项参数置灰，面板上会说原因。
    if (uSegOn > 0.5) {
        vec4 segm = segAt(uv);
        float rscale = clamp(max(uSize.x, uSize.y) / 1400.0, 0.7, 4.0);
        // 交给块外的换天空用（见 main 顶部 `skyBgW` 的说明）。这里只算
        // 一次：`segSoftBg` 是 5 点平均，比 `segm.a` 干净得多，换天空的
        // 边缘就靠它——直接用 `segm.a` 会在发丝外沿留一圈硬边。
        skyBgW = smoothstep(0.28, 0.82, segSoftBg(uv));

        // 背景虚化：12 点圆盘，模拟浅景深的散景。
        //
        // 必须用**圆盘**而不是方形网格：方核在大半径下会沿对角线累加，
        // 高光点被糊成十字星芒。邻域像素也各自查一次掩码，只让背景
        // 参与平均——否则人物会被背景的像素染进来，轮廓外出现一圈
        // 灰雾，这是假虚化最容易被看穿的地方。
        //
        // 掩码只有 96×96（纹理 1.5 KB），12 次采样基本全在缓存里，
        // 比再取 12 次原图便宜得多，所以这里不做「只在边缘判断」的省法。
        if (uBgBlur > 0.5 && segm.a > 0.002) {
            float amt = uBgBlur / 100.0;
            // 16 点两圈：内圈 8 点补实、外圈 8 点铺边，两圈角度错开 22.5°。
            // 只用一圈时采样点间距 = 2πr/8，半径一大就出现「重影的亮点」——
            // 背景里的高光会被抽成 8 个一模一样的斑。
            // ——— 焦平面：这一版才有「景深」———
            //
            // 上一版整片背景一个半径，出来像「背景被糊了」而不是「焦点在
            // 人身上」。单张照片没有深度图，纵深只能用画面位置代理：焦平面
            // 取人脸中心（那是主体，应该清晰），`uBgFocus` 让它上下移动，
            // 离它越远半径越大，半屏高以外吃满。
            //
            // 起步给 0.30 而不是 0：紧贴焦平面的背景留一点点虚化，否则主体
            // 周围会挂一圈「过分清楚」的环，比整片糊更假——真实的浅景深里，
            // 主体背后一两步远的地方就已经开始虚了。
            float focusY = uFaceOn > 0.5 ? uFaceY : 0.5;
            focusY = clamp(focusY - uBgFocus / 100.0 * 0.30, 0.0, 1.0);
            float depthR = clamp(abs(tuv.y - focusY) / 0.50, 0.0, 1.0);
            float rpx = (4.0 + 26.0 * amt) * rscale * (0.30 + 0.70 * depthR);
            vec2 dt = texel * rpx;
            vec3 acc = c;
            float ws = 1.0;
            // 半径按**奇偶**交错，不是前一半内圈后一半外圈。
            //
            // 写成 `(i < 8) ? 内 : 外` 会因为角度是均匀递增的，变成
            // 「左半圆用半径 0.58、右半圆用半径 1.0」——模糊强度左右不对称。
            // 实测左侧墙像素差 2.29、右侧 3.83，差了 67%，一开始还以为是
            // 墙面噪点不同。奇偶交错之后 16 个方向各自独立，半径分布各向同性。
            //
            // 奇偶判定用 `mod(float(i), 2.0)` 而**不是** `i % 2`：整数取模
            // 过不了 Flutter 的 SkSL 校验（`operator '%' is not allowed`），
            // 编出来的 shader 在 Vulkan/Impeller 上照跑、在 GLES 后端整段
            // 失效——构建日志里只有一行 "Compiled to invalid SkSL"，
            // 本机模拟器看不出任何异常。
            for (int i = 0; i < 16; i++) {
                float ang = (float(i) + 0.5) * 0.3926991;  // 22.5°
                float rr = (mod(float(i), 2.0) < 0.5) ? 0.58 : 1.0;
                vec2 t2 = clamp(tuv + vec2(cos(ang), sin(ang)) * dt * rr, 0.0, 1.0);
                float nb = segAt(segUv(t2)).a;
                // 散景：邻域越亮权重越大。
                //
                // 真实光圈下，背景里一个亮点会把整个圆盘铺满，而不是跟
                // 周围的暗部一比一平均——算术平均得到的是「灰雾」，亮点
                // 糊完还是亮的但缩小了，一眼就看得出是低通滤波。按亮度
                // 加权之后亮点摊成一块圆斑，这才是「焦外」的观感。
                vec3 sc = texture(uImage, t2).rgb;
                float lw = 1.0 + 2.2 * smoothstep(0.72, 0.96, lumaOf(sc));
                acc += sc * nb * lw;
                ws += nb * lw;
            }
            // 混合权重在过渡带上**往下压**，不是往上抬。
            //
            // 掩码只有 96×96，双线性放大到原图后，人物轮廓外有一条约一个
            // 掩码格（1080 宽时约 11px）宽的渐变带，那一段的 segm.a 从 1
            // 平滑落到 0。起初写的是 smoothstep(0.04, 0.70)——意思是「只要
            // 还算背景就按大强度糊」，结果 a≈0.5 处拿到 0.65 的模糊量：
            // 人物剪影外挂着一圈**半糊不糊**的亮边，差异热图上是个楔形亮条。
            //
            // 反过来做才对：越靠近人物，模糊越少。道理是真实的景深——
            // 紧贴主体的背景本来就从清晰连续过渡到虚化，而一圈「糊得跟
            // 远景一样」的带子才会把主体和背景割成两张纸片。
            // 0.30~0.86 让渐变带的模糊量趋近 0，纯背景（a→1）才吃满强度。
            float bgk = smoothstep(0.30, 0.86, segm.a);
            c = mix(c, acc / ws, bgk * amt * 0.92);
        }

        // 头发柔顺：小半径均匀核 + 保留 0.42 的细节。
        //
        // 纯模糊会把发丝糊成一片色块（看起来像塑料假发）。保留四成
        // 高频，等于「压掉毛躁的碎光、留住头发的走向」——这也是
        // 像素蛋糕那档「头发柔顺」真正在做的事，只是它还会顺便
        // 修补发缝（那要生成式，不在这一版）。
        if (uHairSmooth > 0.5 && segm.g > 0.002) {
            float amt = uHairSmooth / 100.0;
            vec2 dt = texel * (1.5 + 5.0 * amt) * rscale;
            c = mix(c, softenIn(tuv, dt, c, 0.42), segm.g * amt);
        }

        // 衣服平整：同一条路子，但细节保留得更多（0.72）。
        //
        // 衣服和头发不一样：牛仔的斜纹、格纹、条纹、logo 都是**内容**，
        // 不能当噪声压掉。实测 0.58 会把整条牛仔裤的布纹抹成一块平滑的
        // 蓝色——那看着像「磨皮磨到裤子上」，不像「熨平」。
        // 0.72 只压掉褶皱那几百像素尺度的明暗起伏，布纹原样留着。
        if (uClothSmooth > 0.5 && segm.b > 0.002) {
            float amt = uClothSmooth / 100.0;
            vec2 dt = texel * (1.5 + 6.5 * amt) * rscale;
            c = mix(c, softenIn(tuv, dt, c, 0.72), segm.b * amt);
        }

        // ———————————————— 换背景 ————————————————
        //
        // 掩码 A 已经是「这个像素是背景」的权重，换背景本质上只是按权重
        // 换色。真正决定成败的是三件事，各给一根滑杆：
        //   · 颜色（色相/明度）——纯色与柔和渐变都能调出来，不需要 15 个
        //     色卡；色卡是「选择」，色相是「连续」，后者反而更好用；
        //   · 阴影（保留阴影）——原背景投在人身上的暗要留在新背景上，
        //     否则人像一张贴纸。做法是拿**原图**的亮度调制新背景；
        //   · 边缘（边缘收边）——发丝外沿的半透明像素不能留一圈白边，
        //     做法是把「算作背景」的门限往里抬（白边是算错了，不是没算）。
        if (uBgSwap > 0.5 && segm.a > 0.002) {
            float amt = uBgSwap / 100.0;
            float hue = mix(0.585, 0.075,
                            clamp(uBgHue / 100.0 * 0.5 + 0.5, 0.0, 1.0));
            float lit = mix(0.22, 0.94,
                            clamp(uBgBright / 100.0 * 0.5 + 0.5, 0.0, 1.0));
            vec3 target = hsl2rgb(vec3(hue, 0.26, lit));
            // 0.30 + 1.45·l 在 l≈0.48 处约等于 1：中性灰背景换了颜色但
            // 明暗不变，这才叫「换背景」而不是「叠一层色膜」。
            float l0 = lumaOf(texture(uImage, tuv).rgb);
            target *= mix(1.0, clamp(0.30 + 1.45 * l0, 0.35, 1.25),
                          uBgShadow / 100.0);
            float lo = 0.30 + 0.32 * (uBgEdge / 100.0);
            float ab0 = segSoftBg(uv);
            float bgk = smoothstep(lo, lo + 0.56, ab0);
            // 原背景色 / 前景色：沿掩码梯度往两侧各走 8 个纹素采样。
            //
            // 为什么需要它们：`mix(c, target, bgk)` 把原图直接往新底色混，
            // 可过渡带里的 `c` 本身就是「前景·a + 原背景·(1-a)」，于是
            // 原背景按 (1-bgk) 整份留了下来——原背景什么色，发丝外沿就挂
            // 一圈什么色的描边。真机实测（蓝招牌 → 绿底）过渡带 B−R 从
            // 正常的 +8 涨到 +31，一眼是圈青蓝。
            //
            // 正确做法是先把那份原背景扣掉再补新底色：
            //     orig = fg·a + bg·(1-a)
            //     out  = fg·a + target·(1-a)
            //     ⇒ out = orig + (target - bg)·(1-a)
            // 加减式而不是反解 fg（那要除以 a，a→0 会把噪声放大成彩点）。
            //
            // 那个 `(1-a)` 取的是掩码的 `bgk`，而 bgk 和像素里真实的背景
            // 占比不同源（一个走 192→512 格点插值，一个走图像重采样），
            // 偏差是双向的。
            //
            // v1.3.42 真机把这条链路查到底了（蓝招牌 → 绿底，头顶一段，
            // 三版同取景同参数，量过渡带 B−R 与该列 alpha 应有值的偏差）：
            //     1.3.40   +22.2      1.3.41   +20.9      1.3.42   +20.2
            // 也就是说**加减式在这里几乎没起作用**，因为残留的主体根本
            // 不在过渡带里——把换背景拉到 0 对比原图就看见：头顶右侧那
            // 4~6 个像素在原图里本来就是蓝白色的招牌下沿，掩码把它判成
            // 了头发，于是原样保留；「换背景 100」与「0」在这些像素上逐
            // 字节相同（70,86,102 / 70,97,112 / 73,88,100…）。
            //
            // 试过的第二条路：用像素自己反解覆盖率
            //     a = ⟨orig − bg, fg − bg⟩ / |fg − bg|²
            // **失败了，别重试**。纯头发的灰在「黑→绿」这条线上投影出
            // 0.28 的「背景占比」，而真正该被换掉的蓝招牌像素投影也是
            // 0.29——两者在颜色空间里不可分。偏差确实压到 12.8，但头发
            // 上冒出一层黄绿色颗粒（背景被硬塞进纯前景），比原来那圈蓝
            // 更难看。真实背景色不是全局常数，这一招在 shader 里没有出路。
            //
            // 结论：这条边缘在本项目的分割精度（192 格，一格 21 像素）
            // 下已经到底了。要再改善得动掩码本身（区域级后处理 / 更强
            // 的模型），不是在 fragment 里调系数。
            vec2 sx = vec2(texel.x * 4.0, 0.0);
            vec2 sy = vec2(0.0, texel.y * 4.0);
            float gx = segSoftBg(clamp(uv + sx, 0.0, 1.0)) -
                       segSoftBg(clamp(uv - sx, 0.0, 1.0));
            float gy = segSoftBg(clamp(uv + sy, 0.0, 1.0)) -
                       segSoftBg(clamp(uv - sy, 0.0, 1.0));
            vec2 gdir = vec2(gx, gy);
            float w = bgk;
            vec3 bgOld = c;
            if (length(gdir) > 0.02) {
                vec2 n = normalize(gdir);
                vec3 bgN = texture(uImage,
                    clamp(tuv + n * texel * 8.0, 0.0, 1.0)).rgb;
                // 纯背景区必须用自己当 bgOld：原背景有渐变或纹理时
                // `c ≠ 邻居`，用邻居会在纯底色上浮出残影（实测标准差
                // 0.2 → 8）。过渡带（bgk≈0.5）拿邻居色去扣，纯背景
                // （bgk→1）拿自己。中间线性过渡。
                //
                // 试过把曲线收成 `smoothstep(0.55, 0.90, bgk)`，想让纯
                // 背景更彻底地等于 target——真机结果反了：偏差 20.9→20.2
                // （噪声级），纯背景标准差 1.11→1.54。原因是 bgk 在
                // 0.7~0.9 这一段被 smoothstep 压得比自身还小，反而更多
                // 地采了邻居。直接用 bgk 是最稳的。
                bgOld = mix(bgN, c, bgk);
            }
            c = c + (target - bgOld) * (w * amt);
        }

        // 背景色相 / 背景明度：**独立于「换背景」**生效。
        //
        // 原先这两根写在上面的分支里，只有「换背景」非零才有反应——真机
        // 实测单独拖它们时画面一个像素都不变，滑杆数字照动。而「把灰墙
        // 换成暖调」「把过曝的窗压暗」本来就不该逼用户先整块换掉背景。
        if (segm.a > 0.002
            && (abs(uBgHue) > 0.5 || abs(uBgBright) > 0.5)) {
            vec3 bg = texture(uImage, tuv).rgb;
            vec3 hsl = rgb2hsl(bg);
            // 色相：绕色轮转，幅度限制在 ±0.30 圈——超过就是换了个色系，
            // 那是「换背景」该干的事，不是调色。
            hsl.x = fract(hsl.x + uBgHue / 100.0 * 0.30);
            // 明度：正提负压，最暗压到 0.05 而不是 0，否则暗部细节全丢。
            float dLit = uBgBright / 100.0;
            hsl.z = dLit >= 0.0
                ? mix(hsl.z, min(hsl.z + 0.38, 0.97), dLit)
                : mix(hsl.z, max(hsl.z * 0.35, 0.05), -dLit);
            vec3 tinted = hsl2rgb(hsl);
            float bwk = smoothstep(0.30, 0.86, segSoftBg(uv));
            c = mix(c, tinted, bwk);
        }

        // ———————————————— 头发三项 ————————————————
        //
        // 发缝填充：发缝是一道**亮**线（露出头皮），所以判据是「比周围
        // 头发亮」。填充用横向拉长的核：头发的走向是垂的，横向模糊正好
        // 把缝填上，纵向模糊会把发丝走向一起抹掉。
        if (uHairPart > 0.5 && segm.g > 0.002) {
            float amt = uHairPart / 100.0;
            vec2 dt = texel * (2.0 + 9.0 * amt) * rscale;
            vec3 soft = softenIn(tuv, vec2(dt.x * 1.7, dt.y * 0.30), c, 0.30);
            float bright = smoothstep(0.015, 0.13, lumaOf(c) - lumaOf(soft));
            c = mix(c, soft, segm.g * amt * (0.30 + 0.70 * bright));
        }

        // 头发光泽：按头发自身的明度分两路。
        //
        // 旧版只在 luma > 0.42 处加亮，深色头发一个像素都不动——真机拉满
        // 只有 429 个像素响应（全是发梢那几缕反光），滑杆形同虚设。但直接
        // 在暗部加亮又确实会得到「一头灰」，所以拆成两段：暗发做小幅提亮
        // （保持色相、不抬饱和），中亮发做受光带反光，已经接近白的地方
        // 不再加，防过曝成白块。
        if (uHairGloss > 0.5 && segm.g > 0.002) {
            float amt = uHairGloss / 100.0;
            float l = lumaOf(c);
            float darkLift = 0.10 * (1.0 - smoothstep(0.34, 0.62, l));
            float sheen = 0.11 * smoothstep(0.28, 0.66, l)
                        * (1.0 - smoothstep(0.80, 0.95, l));
            c += vec3(darkLift + sheen) * (amt * segm.g);
        }

        // 发量：把头发**分股的暗沟**填浅。
        //
        // 不动轮廓——那要重绘边缘，而掩码外面根本没有头发像素可用，硬扩
        // 只会把背景色拉进来。改的是厚度感：一股一股之间的细暗沟填到与
        // 周围同亮度，头发就显得更厚实。与「发缝填充」的区别在尺度：
        // 发缝是几厘米的大缝（半径 12px 以上），这里是几毫米的分股线
        // （半径 6px）。两者可以叠用而不会互相抵消。
        if (uHairFull > 0.5 && segm.g > 0.002) {
            float amt = uHairFull / 100.0;
            vec3 soft = ringAvg(tuv, texel * 6.0 * rscale);
            float dl = lumaOf(soft) - lumaOf(c);
            float groove = smoothstep(0.008, 0.070, dl);
            c += vec3(max(0.0, dl)) * (groove * amt * segm.g * 1.35);
            // 受光面再提一点：体积感来自「亮处更亮」，而不是整体变亮。
            float l2 = lumaOf(c);
            float lit2 = smoothstep(0.42, 0.74, l2)
                       * (1.0 - smoothstep(0.88, 0.99, l2));
            c += vec3(0.040) * (amt * segm.g * lit2);
        }

        // 祛白发：白发是「低饱和 + 高亮」，正好是头发的反面。压向发色而
        // 不是压成黑：直接乘 0.4 会得到一片死黑。
        if (uHairGray > 0.5 && segm.g > 0.002) {
            float amt = uHairGray / 100.0;
            float g = (1.0 - smoothstep(0.05, 0.15, chromaOf(c)))
                    * smoothstep(0.46, 0.74, lumaOf(c));
            c = mix(c, vec3(lumaOf(c) * 0.52) * vec3(1.02, 0.98, 0.96),
                    segm.g * g * amt * 0.85);
        }

        // 发色：只转头发色相，皮肤与衣服不动。
        if (abs(uHairTone) > 0.5 && segm.g > 0.002) {
            vec3 hsl = rgb2hsl(clamp(c, 0.0, 1.0));
            hsl.x = fract(hsl.x + uHairTone / 100.0 * 0.13);
            c = mix(c, hsl2rgb(hsl), segm.g * 0.85);
        }

        // ———————————————— 衣物四项 ————————————————
        //
        // 粗褶皱压的是「几百像素尺度的明暗起伏」（褶子），细褶皱压的是
        // 几十像素（布纹）。两者半径差一个量级，合成一根的结果是「想压
        // 褶子就把布纹一起抹了」——牛仔的斜纹没了，看着像塑料布。
        if (uClothCrease > 0.5 && segm.b > 0.002) {
            float amt = uClothCrease / 100.0;
            vec3 soft = ringAvg(tuv, texel * (7.0 + 24.0 * amt) * rscale);
            float dl = lumaOf(soft) - lumaOf(c);
            c += vec3(dl) * (amt * segm.b * 0.88);
        }
        if (uClothFine > 0.5 && segm.b > 0.002) {
            float amt = uClothFine / 100.0;
            vec3 soft = ringAvg(tuv, texel * (1.5 + 4.5 * amt) * rscale);
            float dl = lumaOf(soft) - lumaOf(c);
            c += vec3(dl) * (amt * segm.b * 0.72);
        }
        // 祛汗渍：比周围暗的那一片（湿痕）。提回布色，不动已经比周围亮的。
        if (uClothSweat > 0.5 && segm.b > 0.002) {
            float amt = uClothSweat / 100.0;
            vec3 soft = ringAvg(tuv, texel * 12.0 * rscale);
            float dark = smoothstep(0.010, 0.070, lumaOf(soft) - lumaOf(c));
            c += vec3(max(0.0, lumaOf(soft) - lumaOf(c)))
               * (dark * amt * segm.b * 1.6);
        }
        // 边缘平整：只在剪影那一圈（掩码 0.1..0.9）做柔化，让边线更利。
        if (uClothEdge > 0.5) {
            float amt = uClothEdge / 100.0;
            float edge = smoothstep(0.06, 0.30, segm.b)
                       * (1.0 - smoothstep(0.62, 0.94, segm.b));
            vec3 soft = softenIn(tuv, texel * 4.5 * rscale, c, 0.55);
            c = mix(c, soft, edge * amt * 0.75);
        }
    }

    // ———————————————— 换天空（不依赖人物掩码）————————————————
    //
    // 这块刻意放在 `uSegOn` 分支**外面**：天空的判据是颜色与高度，
    // 人物掩码只用来「别盖到人」。放在里面时，一张没有人物的风景照
    // （分割不出人物 → `uSegOn=0`）换天空是彻底失效的——而那正是
    // 换天空最常用的素材。`skyBgW` 在有人物时由掩码算出，没人时是 1。
    //
    // 纹理尺度自带一份 `srs`：`rscale` 是 uSegOn 块里的局部变量。
    float srs = clamp(max(uSize.x, uSize.y) / 1400.0, 0.7, 4.0);
    // ———————————————— 换天空 ————————————————
    //
    // 与「换背景」是两件事：换背景把**整块**背景换成一个色（墙、布、
    // 房间都行），换天空只动上方那片天，人还在原处。所以判据是三个
    // 「与」：
    //   · `skyBgW`——这块像素不是人（没人像掩码时恒 1）；
    //   · 颜色——蓝（`b − r` 有明显差）或高亮低饱和（阴天/逆光过曝）；
    //   · 高度——离脸越远越像天。脸以下一律不算，那里是墙和地面。
    //
    // 天是**程序化生成**的（竖直渐变 + 三层值噪声当云），不是贴图：
    // 贴图要素材、要管版权、还得按分辨率缩放；而四档天色用两端的渐变
    // 色就能表达完整。原天的高频（云影、光斑）最后乘回去一层，否则换
    // 完是一块死渐变，与发丝的边界像贴纸。
    if (uSkyAmt > 0.5 && skyBgW > 0.002) {
        float samt = uSkyAmt / 100.0;
        float sfd = max(uFaceEye, 0.02);
        vec3 o = texture(uImage, tuv).rgb;
        float l0 = lumaOf(o);
        float omx = max(max(o.r, o.g), o.b);
        float omn = min(min(o.r, o.g), o.b);
        float osat = (omx - omn) / max(omx, 0.004);
        // 蓝：b 比 r 高出一截。灰墙/水泥地的 b−r 通常落在 ±0.01 内。
        float blue = smoothstep(0.012, 0.11, o.b - o.r);
        // 色相守卫：红绿比。
        //
        // 光有「蓝」不够。街景里那块蓝色招牌、霓虹灯箱、LED 屏全是蓝，
        // 一拉强度整块招牌就被染成蓝紫（一张没有天空的室内图能整片复现）。
        // 天与人造蓝的区别在**红分量**：
        //
        //   · 天是大气散射出来的光，红、绿都被一并散进来，所以是「灰蓝」。
        //     晴空 r/g 落在 0.50~0.63、蓝调时刻 0.50、阴天 0.92；
        //   · 人造蓝是发光体或颜料，红被压得很低而绿留在中间，是「纯蓝」。
        //     招牌 r/g 0.30、LED 0.33、纯蓝 0。
        //
        // 为什么用 r/g 而不是直观的 r/b：**受光后的招牌**红会抬起来，
        // (40,100,210) 的 r/b 是 0.19，与蓝调时刻天空的 0.25 只差 0.06，
        // 一条门限放哪儿都会误伤另一半；同一块像素的 r/g 是 0.40，
        // 与天空的 0.50 拉开了 0.10，门限才有地方放。
        //
        // 只乘在 `blue` 上，**不能提到 `cand` 外面**：白天空走的是下面
        // `pale` 分支，它的红绿比接近 1，提到外面虽不影响它，但以后谁把
        // `pale` 的门限一改就会连带削掉阴天——而阴天是最常见的户外光线。
        blue *= smoothstep(0.38, 0.52, o.r / max(o.g, 0.004));
        // 蓝通道的绝对下限：天是**发光**的，衣物是反射的。
        //
        // 深色织物和沥青的 b−r 也能到 0.10（藏青衣服 (45,52,70) 就是
        // 0.098，与晴空同一个量级），只按差值判会把整件藏青外套换掉。
        // 它们的蓝通道只有 0.27，而天即使到了蓝调时刻也有 0.47：
        // 天再暗也是光源，衣服再亮也是反射。
        //
        // 代价是**夜色天空**换不干净（(20,45,95) 的 b=0.37 只拿到 0.79）。
        // 这是有意的取舍：把「灰天换成星空」是最常见的用法，把「星空
        // 换成黄昏」几乎没人做，而深色衣服被染色是一眼可见的错。
        blue *= smoothstep(0.26, 0.40, o.b);
        // 高亮低饱和：阴天、逆光过曝的天。门限抬到 0.62 是为了避开
        // 白衬衫与白墙——它们的亮度常落在 0.55~0.75 这一段。
        float pale = smoothstep(0.62, 0.88, l0)
                   * (1.0 - smoothstep(0.10, 0.30, osat));
        float cand = clamp(max(blue, pale), 0.0, 1.0);
        // 高度以眼距为单位、向上为正。
        //
        // **不能写成「比脸高才算天」**：第一版是 `smoothstep(0.15,1.35,up)`，
        // 等于在画面里画了一条水平线，只有线上半换天——远景天空一直低到
        // 地平线（常在脸下方），于是天空下半截留成原色，四档看起来都像
        // 「只换了一个角」。而颜色判据（蓝 / 高亮低饱和）本来就足够把地面
        // 排除掉，这里只需要「别在画面最底边也换」。
        //
        // 没人像时按整幅算（到画面底 0.95 才开始衰减）；有人像时脸下方
        // 1.2 个眼距内仍有权重——那是地平线所在的常见高度。
        float up = uFaceOn > 0.5
            ? (uFaceY - uv.y) / sfd
            : (0.95 - uv.y) / 0.55;
        float high = smoothstep(-1.20, 0.60, up);
        // 四档天色。写成 if 阶梯而不是嵌套 mix：档位要**硬切**，
        // mix 链会在两档之间混出一片脏紫（洋红 + 土黄）。
        vec3 top = vec3(0.13, 0.38, 0.78);
        vec3 bot = vec3(0.60, 0.78, 0.94);
        float cl = 0.55;
        if (uSkyTone > 16.7) {
            top = vec3(0.22, 0.16, 0.40); bot = vec3(0.99, 0.60, 0.32); cl = 0.45;
        }
        if (uSkyTone > 50.0) {
            top = vec3(0.52, 0.57, 0.64); bot = vec3(0.86, 0.88, 0.90); cl = 0.85;
        }
        if (uSkyTone > 83.3) {
            top = vec3(0.02, 0.04, 0.13); bot = vec3(0.09, 0.13, 0.28); cl = 0.00;
        }
        // uv.y = 0 是画面顶（见 faceSpace 的约定），所以顶部给 top 色。
        float sv = clamp((uv.y - 0.02) / 0.80, 0.0, 1.0);
        vec3 sky = mix(top, bot, sv);
        float dep = clamp(uSkyDepth / 100.0, 0.0, 1.0);
        if (cl > 0.01) {
            float asp = max(uSize.x, 1.0) / max(uSize.y, 1.0);
            vec2 cp = vec2(uv.x * asp, uv.y * 1.55) * 3.4;
            float n = skyCloud(cp);
            float cov = smoothstep(0.46, 0.78, n) * cl * (0.35 + 0.65 * dep);
            vec3 cloud = mix(vec3(0.98, 0.98, 1.00), bot, 0.18);
            sky = mix(sky, cloud, cov);
        }
        // 浓度：低浓度往灰里收（像雾天），高浓度保留满饱和。
        sky = mix(vec3(lumaOf(sky)), sky, 0.55 + 0.45 * dep);
        // 原天的高频乘回去：云影、树隙里的光斑都在这层里。
        float shf = clamp(l0 - lumaOf(ringAvg(tuv, texel * 14.0 * srs)),
                          -0.12, 0.12);
        sky += vec3(shf) * 0.85;
        float wk = skyBgW * cand * high;
        c = mix(c, sky, wk * samt);
    }

    // 0.65 五官与气色：全部以人脸锚点为圆心。
    //
    // 用的是 uv（屏显坐标）而不是 suv：这些效果是「在某块区域上作画」，
    // 不该跟着液化的大眼瘦脸一起漂——否则推一下脸，黑眼圈会跑掉。
    if (uFaceOn > 0.5) {
        float fd = max(uFaceEye, 0.02);
        // 环形采样的半径缩放：与磨皮那段同一个公式（按短边？不——用长边
        // 上限 1400 归一）。**不能直接借用上面的 `rscale`**：那是
        // `if (uSegOn > 0.5)` 块里的局部变量，这一段没有掩码时根本不存在，
        // 而这里的光泽度 / 眼袋 / 下颌线都要在没掩码的照片上也能用。
        float frs = clamp(max(uSize.x, uSize.y) / 1400.0, 0.7, 4.0);
        vec2 fq = faceSpace(uv);
        float lq = lumaOf(c);
        // 肤色冷暖与唇色都要跟着掩码走：没有掩码时退回颜色判据，
        // 有掩码时「脖子以下的手臂」也算皮肤，而背景里的暖色物体不算。
        float sk = skinAt(c, uv);

        // 光泽度：只提受光面，而且只提「比周围亮」的那一部分。
        //
        // 整体加亮得到的是「把脸打白一档」，不是光泽。光泽是**局部反差**：
        // 颧骨凸起处的反光更亮、沟里不动。所以拿 9px 环均值当「周围」，
        // 只把高于它的那部分抬起来，再叠一层很轻的底光——没有底光时，
        // 深肤色的人拖到 100 只看到「高光边更硬」，读不出通透。
        if (uSkinGloss > 0.5) {
            float amt = uSkinGloss / 100.0;
            float lit = smoothstep(0.30, 0.74, lq)
                      * (1.0 - smoothstep(0.90, 1.00, lq));
            vec3 soft = ringAvg(tuv, texel * 9.0 * frs);
            float hf = max(0.0, lq - lumaOf(soft));
            float gw = amt * lit * sk;
            c += vec3(0.048, 0.046, 0.044) * gw;
            c += vec3(hf) * (gw * 0.85);
        }

        // 肤色冷暖：全局，但只吃肤色。正值加暖（红黄），负值加冷（蓝）。
        if (abs(uSkinWarm) > 0.5) {
            float sw = uSkinWarm / 100.0;
            c += vec3(0.060, 0.018, -0.038) * (sw * sk);
        }

        // 立体（v1.3.51）：不再是「中轴提亮 + 两侧压暗」那条粗带，
        // 而是按标准正脸的受光结构分部位重打光。
        //
        // 依据：像素蛋糕 40_FaceStereo 链用两张贴在人脸网格上的模板——
        // gg（高光：额头 T 区、鼻梁细线、鼻尖、鼻小柱、苹果肌、下巴）与
        // yy（阴影：眼窝上缘、鼻梁两侧、鼻底、下颌缘、脸颊外侧），再用
        // EnableIsolateFaceParsing 把范围锁在人脸上。不复用它的素材，
        // 只按同一套解剖位置程序化生成连续权重：模板是刚性纸片，侧脸
        // 会错位；这里跟着 478 点算出的 fd / fq 走，换脸自动缩放。
        if (uSculpt > 0.5) {
            float amt = uSculpt / 100.0;
            float ax = abs(fq.x) / fd;
            float fy = fq.y / fd;
            // 额头以上、下颌以下、脸颊外侧都不画。外缘收到 1.15 才起步，
            // 是想留住 yy 模板里脸颊外侧那道弧影；再外面是头发，不碰。
            float faceGate = (1.0 - smoothstep(1.15, 1.45, ax))
                           * smoothstep(-1.62, -1.32, fy)
                           * (1.0 - smoothstep(1.80, 2.10, fy));
            // 高光只落中间调：暗部提亮是「涂白」，亮部再提糊成一片斑。
            float hl = smoothstep(0.32, 0.55, lq)
                     * (1.0 - smoothstep(0.78, 0.96, lq));
            // 阴影也只压中间调：鼻孔与眼窝本来就是暗的，再压只会脏。
            // 下限比高光低 0.12：鼻侧、下颌本来就比额头暗一档，用同一道
            // 门限会把最该压的地方排除掉——第一版实测鼻侧只压了 1 级。
            float sh = smoothstep(0.20, 0.40, lq)
                     * (1.0 - smoothstep(0.82, 0.98, lq));
            // 有掩码就直接用 sk（头发会被压到 0），没掩码才给暗部 0.30
            // 兜底——和丰盈同一条规矩。
            float sm = uSegOn > 0.5 ? sk : max(sk, 0.30);
            float gate = faceGate * sm * amt;
            // 阴影另给一条权重：鼻侧与下颌的皮肤本来就在肤色判据的
            // 亮度下限以下，跟着 sk 走会只剩两三成力度，压出来全是高光，
            // 没有阴影——那就又回到「中轴涂白」，不是重打光。脸域门控
            // 已经把范围锁住了，这里只需要挡住极暗的头发。
            float smd = max(sk, 0.55);

            // 额头 T 区：上宽下窄的一条竖带，收在眉心。
            float tw = mix(0.42, 0.12, smoothstep(-1.50, -0.45, fy));
            float tzone = (1.0 - smoothstep(tw * 0.45, tw, ax))
                        * smoothstep(-1.58, -1.25, fy)
                        * (1.0 - smoothstep(-0.55, -0.32, fy));
            // 鼻梁：0.05~0.15 眼距的细线。这道线是「立体」和「涂白」的分界，
            // 原来那根 0.16~0.60 的宽轴带把两颊一起抬了，看着像戴面具。
            float bridge = (1.0 - smoothstep(0.05, 0.15, ax))
                         * smoothstep(-0.48, -0.24, fy)
                         * (1.0 - smoothstep(0.58, 0.80, fy));
            float tip = faceEllipse(fq, vec2(0.0, 0.79 * fd),
                                    vec2(0.13 * fd, 0.10 * fd));
            float colum = faceEllipse(fq, vec2(0.0, 0.92 * fd),
                                      vec2(0.07 * fd, 0.05 * fd));
            float cheek = max(
                faceEllipse(fq, vec2(-0.72 * fd, 0.52 * fd),
                                vec2(0.42 * fd, 0.26 * fd)),
                faceEllipse(fq, vec2( 0.72 * fd, 0.52 * fd),
                                vec2(0.42 * fd, 0.26 * fd)));
            float chin = faceEllipse(fq, vec2(0.0, 1.56 * fd),
                                     vec2(0.38 * fd, 0.22 * fd));
            float hi = max(max(max(tzone, bridge), max(tip, colum)),
                           max(cheek, chin));

            float noseSide = max(
                faceEllipse(fq, vec2(-0.25 * fd, 0.34 * fd),
                                vec2(0.15 * fd, 0.38 * fd)),
                faceEllipse(fq, vec2( 0.25 * fd, 0.34 * fd),
                                vec2(0.15 * fd, 0.38 * fd)));
            // 鼻底阴影落在鼻小柱高光**下面**，两处不能叠：叠了鼻尖会发脏。
            float noseBase = faceEllipse(fq, vec2(0.0, 1.02 * fd),
                                         vec2(0.28 * fd, 0.08 * fd));
            float socket = max(
                faceEllipse(fq, vec2(-0.50 * fd, -0.28 * fd),
                                vec2(0.34 * fd, 0.14 * fd)),
                faceEllipse(fq, vec2( 0.50 * fd, -0.28 * fd),
                                vec2(0.34 * fd, 0.14 * fd)));
            float jawEdge = max(
                faceEllipse(fq, vec2(-0.62 * fd, 1.72 * fd),
                                vec2(0.42 * fd, 0.18 * fd)),
                faceEllipse(fq, vec2( 0.62 * fd, 1.72 * fd),
                                vec2(0.42 * fd, 0.18 * fd)));
            // 脸颊外侧那道弧影只在边缘压 0.6：满压会把整张脸画出一圈黑框。
            float cheekEdge = max(
                faceEllipse(fq, vec2(-1.02 * fd, 0.60 * fd),
                                vec2(0.18 * fd, 0.80 * fd)),
                faceEllipse(fq, vec2( 1.02 * fd, 0.60 * fd),
                                vec2(0.18 * fd, 0.80 * fd)));
            float sd = max(max(noseSide, noseBase),
                           max(max(socket, jawEdge), cheekEdge * 0.60));

            c += vec3(0.060, 0.057, 0.053) * (hi * hl * gate);
            c *= 1.0 - (0.065 * sd * sh * faceGate * smd * amt);
        }

        // 亮眼：只提「亮 + 低饱和」的像素，那就是眼白。
        // 瞳孔深、睫毛深、虹膜有彩，都不会亮起来——否则是一双塑料发光眼。
        if (uBrightEyes > 0.5) {
            float amt = uBrightEyes / 100.0;
            float w = max(
                faceEllipse(fq, vec2(-0.5 * fd, 0.0), vec2(0.32 * fd, 0.22 * fd)),
                faceEllipse(fq, vec2( 0.5 * fd, 0.0), vec2(0.32 * fd, 0.22 * fd)));
            if (w > 0.002) {
                float sclera = smoothstep(0.20, 0.48, lq)
                             * (1.0 - smoothstep(0.10, 0.26, chromaOf(c)));
                float k = w * sclera * amt;
                c = mix(c, c * 1.42 + vec3(0.010, 0.016, 0.024), k);
                c.r -= 0.055 * k;   // 压掉血丝的红
            }
        }

        // 祛红眼：眼白上的血丝是**弥漫的红**，不是孤立的斑点——检测抓
        // 不到（缩到 512 之后眼白只剩十来个像素，连连通域都凑不出来）。
        // 所以走几何：巩膜椭圆里只挑「亮 + 低饱和 + R 偏高」的像素，
        // 把 R 拉回 G/B 的水平。
        //
        // 不加亮、不发蓝：眼白原本 0.6–0.85 的亮度，一加就成一对塑料
        // 发光眼；往灰蓝偏又显得「没血色」。
        if (uRedEye > 0.5) {
            float amt = uRedEye / 100.0;
            // 比「亮眼」那两枚收一点：巩膜边缘与虹膜交界处的过渡带
            // 本来就带色，圈画大了会把虹膜外圈一起洗白。
            float w = max(
                faceEllipse(fq, vec2(-0.5 * fd, 0.0), vec2(0.30 * fd, 0.20 * fd)),
                faceEllipse(fq, vec2( 0.5 * fd, 0.0), vec2(0.30 * fd, 0.20 * fd)));
            if (w > 0.002) {
                // 饱和度门限比「亮眼」松（0.16–0.34 对 0.10–0.26）：
                // 充血的眼白饱和度本来就比健康眼白高，用同一道门等于
                // 把最该处理的那部分排除在外——「越红越不生效」。
                float sclera = smoothstep(0.16, 0.42, lq)
                             * (1.0 - smoothstep(0.16, 0.34, chromaOf(c)));
                float rg = c.r / max(c.g, 0.02);
                // 正常眼白 R/G ≈ 1.00–1.05，血丝 1.15 往上。1.05–1.26
                // 软过渡，边界上不会切出一块「处理过的眼白」。
                float gate = smoothstep(1.05, 1.26, rg);
                float k = w * sclera * gate * amt;
                float tgt = max(c.g, c.b) * 1.01;
                c.r = mix(c.r, tgt, k * 0.90);
            }
        }

        // 黑眼圈：只提暗处。眼袋鼓起来那道亮线不动，否则眼袋会变成两个包。
        if (uDarkCircle > 0.5) {
            float amt = uDarkCircle / 100.0;
            float w = max(
                faceEllipse(fq, vec2(-0.55 * fd, 0.60 * fd), vec2(0.50 * fd, 0.30 * fd)),
                faceEllipse(fq, vec2( 0.55 * fd, 0.60 * fd), vec2(0.50 * fd, 0.30 * fd)));
            if (w > 0.002) {
                // 门限 0.20..0.72 是照「眼袋比周围暗」写的，但皮肤本身亮度
                // 就在 0.55~0.65，正常青影只拿到 0.15 的放行量，拉满只抬
                // 3 级——数字在动、画面不动（v1.3.54 离屏矩阵实测）。
                // 改成只挡真正的亮面：高光 / 油光 0.86 以上才归零。
                float shade = 1.0 - smoothstep(0.52, 0.86, lq);
                // 这里不能只认 skinWeight：眼下本来就是暗的，而 skinWeight
                // 有亮度下限，最需要提亮的地方权重恰好是 0。
                c += vec3(0.085, 0.078, 0.086)
                   * (amt * shade * w * max(sk, 0.30));
            }
        }

        // 祛眼袋：眼下那块**鼓起**的软组织。
        //
        // 与黑眼圈（0.60 眼距，一整片弥漫的青影）不是一回事：眼袋是
        // 0.46 眼距附近一条「上亮下暗」的弧形——包顶反光、包底阴影。
        //
        // 「压平」不能靠**横向**参考环：眼袋半宽就有 0.40 眼距，横向
        // 半径给到 0.48 眼距才勉强跨出去，那时已经落到鼻梁侧影和脸缘
        // 暗部，参考值被系统性拉低，压平退化成「整块压暗」。给到跨不
        // 出去就反过来——环上采样点全在袋内，局部和参考一起被抬高，
        // 差值只剩两三成（实测 max 24，肉眼看不出）。横向这条路两头
        // 都堵。
        //
        // 眼袋是**竖直方向**的一条起伏，所以低通也只沿竖直做：上下各
        // 取两个点，跨度 0.45 眼距（139px，眼袋厚 148px），让当前像素
        // 朝这五点均值靠。采样点故意偏下（-1.00 / -0.45 / 0 / +0.60 /
        // +1.05），上方那两点才不会一路顶到眼睑缘的暗线——对称取会让
        // 均值偏暗，压出来的是一块灰。之后再叠一层薄暗部提亮收青影。
        if (uEyeBag > 0.5) {
            float amt = uEyeBag / 100.0;
            float w = max(
                faceEllipse(fq, vec2(-0.52 * fd, 0.46 * fd),
                            vec2(0.40 * fd, 0.24 * fd)),
                faceEllipse(fq, vec2( 0.52 * fd, 0.46 * fd),
                            vec2(0.40 * fd, 0.24 * fd)));
            if (w > 0.002) {
                float sw = max(sk, 0.30);
                // 0.45 眼距换算成画面 uv 的纵向长度（短边归一化 ⇒ 横竖同尺）。
                // tuv 的 y 方向随 uFlipY 翻，所以「向下」要带符号，否则五个
                // 采样点全落在眼睑缘那侧，均值偏暗，压出来是一块灰。
                float vy = faceToUv(vec2(0.0, 0.45 * fd)).y;
                float sg = uFlipY > 0.5 ? -1.0 : 1.0;
                float acc = lq;
                acc += lumaOf(texture(uImage,
                        clamp(tuv + vec2(0.0, -1.00 * vy * sg), 0.0, 1.0)).rgb);
                acc += lumaOf(texture(uImage,
                        clamp(tuv + vec2(0.0, -0.45 * vy * sg), 0.0, 1.0)).rgb);
                acc += lumaOf(texture(uImage,
                        clamp(tuv + vec2(0.0,  0.60 * vy * sg), 0.0, 1.0)).rgb);
                acc += lumaOf(texture(uImage,
                        clamp(tuv + vec2(0.0,  1.05 * vy * sg), 0.0, 1.0)).rgb);
                acc /= 5.0;
                float shade = 1.0 - smoothstep(0.28, 0.76, lq);
                c += vec3(acc - lq) * (amt * w * sw * 0.80);
                c += vec3(0.030, 0.027, 0.031) * (amt * w * shade * sw);
            }
        }

        // ——— 眼镜反光（v1.3.36）———
        //
        // 戴眼镜拍的人像里，镜片上常有一大块被打爆的白：边缘柔、中间没有
        // 任何像素信息（传感器早就溢出了）。它进不了瑕疵图——面积上千、
        // 长宽比接近 1，被「面积 > 900 丢」整块滤掉；就算留下了，也不能按
        // 「换掉一小块」处理：镜片后面是眼睛，邻域里取不到第二只眼睛。
        //
        // 所以只做**削光**，而且用「软肩」：先把环上的皮肤本底量出来，再把
        // 本底以上的亮部按比例压回去。**不要写成「阈值 + 压平」**——那是
        // 第一版的做法，反光的软边落在阈值上只压掉一半，外面一圈还亮着，
        // 镜片收出来是一枚**蛋壳**（模拟器上两次）。
        if (uGlassGlare > 0.5) {
            float amt = uGlassGlare / 100.0;
            // 镜片窗口：中心比眼睛略高（-0.05 眼距），半宽 0.72、半高 0.48，
            // 比真镜片大一圈——窗口边界必须落在反光外面，反光自己的软边
            // 才是该被看见的边界。
            float w = max(
                lensWin(fq, vec2(-0.55 * fd, -0.05 * fd),
                        vec2(0.72 * fd, 0.48 * fd)),
                lensWin(fq, vec2( 0.55 * fd, -0.05 * fd),
                        vec2(0.72 * fd, 0.48 * fd)));
            if (w > 0.002) {
                float lc = lumaOf(c);
                // 本底 = **固定脸点**的皮肤亮度（额头 / 两颊 / 下巴）。
                //
                // 不能用「当前像素周围一圈」：样本会随像素滑过邻域里的
                // 睫毛、发丝、镜框而跳变，压出来的亮度跟着跳——镜片里
                // 是一片**条纹**（v1.3.36 第三版模拟器上就是这样，整块
                // 镜片像被水冲过）。用取「最暗的三个」也不救：序统计本身
                // 就是跳变的来源。
                //
                // 也不能用镜片周围的环：环就落在反光里，均值被一起抬高，
                // 差值只剩两三成（眼袋那轮栽过）。
                //
                // 固定点是**整帧常数**：位置不动，样本不动，压出来才是
                // 均匀的一块。
                vec3 s0 = texture(uImage, clamp(uvToTex(faceUv(vec2(0.0, -1.05 * fd))), 0.0, 1.0)).rgb;
                vec3 s1 = texture(uImage, clamp(uvToTex(faceUv(vec2(-0.85 * fd, 0.52 * fd))), 0.0, 1.0)).rgb;
                vec3 s2 = texture(uImage, clamp(uvToTex(faceUv(vec2( 0.85 * fd, 0.52 * fd))), 0.0, 1.0)).rgb;
                vec3 s3 = texture(uImage, clamp(uvToTex(faceUv(vec2(0.0, 1.50 * fd))), 0.0, 1.0)).rgb;
                // 打爆的点不参与（反光盖到额头时就是它）；四点全爆则退回
                // 一个中灰，宁可少压一点。
                float w0 = 1.0 - specularOf(s0);
                float w1 = 1.0 - specularOf(s1);
                float w2 = 1.0 - specularOf(s2);
                float w3 = 1.0 - specularOf(s3);
                float sw = w0 + w1 + w2 + w3;
                float base = sw > 0.6
                    ? (lumaOf(s0) * w0 + lumaOf(s1) * w1
                     + lumaOf(s2) * w2 + lumaOf(s3) * w3) / sw
                    : 0.58;
                base = clamp(base, 0.34, 0.68);
                vec3 tinc = sw > 0.6
                    ? (s0 * w0 + s1 * w1 + s2 * w2 + s3 * w3) / sw
                    : c;

                // 软肩：本底以上按比例压。`drive` 是「超出得多不多」的
                // 软门（0.10–0.22 个亮度单位）——眼白比本底只高 0.14 上下，
                // 拿到零点几的权重，最多掉十来个亮度级，不会发灰；镜片中
                // 心的反光高出 0.3–0.4，拿满。
                float over = max(lc - base, 0.0);
                float drive = smoothstep(0.10, 0.22, over);
                // **绝对亮度下限**：只碰「已经接近溢出」的像素。
                //
                // 只靠「比本底亮多少」不够——脸颊高光比本底高 0.2，也在
                // 软门里。压下去之后**深色的雀斑不动、亮皮肤变暗**，相对
                // 反差反而被拉大，整张脸像被锐化过一遍，还多出一片白点
                // （v1.3.36 第七版：一张没戴眼镜的照片，左颊全是亮斑）。
                // 这块皮肤实测最亮 0.72，所以下限从 0.72 起跳。
                //
                // 也试过「用局部有没有毛孔高频来分反光与亮皮肤」：分得准，
                // 但边界是**逐像素**的——高频一有就归零，反光外沿于是收出
                // 一圈锯齿状的亮边（v1.3.36 第八版）。亮度下限是**连续**的，
                // 收边自然是渐变的。
                float blown = smoothstep(0.72, 0.88, lc);
                // 饱和像素也不动（第三道网）：镜片反光 chroma 0.02–0.10，
                // 皮肤 0.19–0.28。
                float sk2 = 1.0 - smoothstep(0.14, 0.30, chromaOf(c));
                float k = w * amt * drive * blown * sk2;
                // **写成「减掉超出的部分」，不能写成 `base + over * (1 - c*k)`。**
                // 后者在 `over = 0`（也就是所有比本底暗的像素）时算出
                // `newL = base`，再 `c *= newL / lc` 就成了「把暗部提到本底」
                // ——倍数高达十几倍，整片镜片炸成橙蓝条纹（v1.3.36 第三版
                // 在模拟器上就是这样）。减法形式在 over = 0 时恒等于原值。
                float newL = lc - over * (0.85 * k);
                c *= newL / max(lc, 1e-3);
                // 反光的白没有色相，压暗之后是一片灰。把周围皮肤的色相
                // （亮度归一化后）带过来，才像皮下透出来的眼睛。
                vec3 tint = clamp(tinc / max(lumaOf(tinc), 1e-3), 0.0, 1.5);
                c = mix(c, tint * lumaOf(c), k * 0.55);
            }
        }

        // 下颌线：沿下颌缘的一条暗带 + 线本身的高光。
        //
        // 几何用**直线**拼下颌缘：下巴尖 (0, 1.95 眼距) 与下颌角
        // (±1.30 眼距, 1.05 眼距) 连一条，斜率 0.69。这里不能写椭圆——
        // 椭圆在这个位置是一个圆斑，压出来像脸上贴了块灰影；下颌缘是
        // 一条边，只有跟它同走向的带子才读得出「轮廓」。
        if (uJawLine > 0.5) {
            float amt = uJawLine / 100.0;
            float xa = abs(fq.x) / fd;
            // **两边都先除 fd 再相减。** 写成 `(fq.y - yEdge) / fd` 时，
            // 减号左边是 uv 单位（0.1~0.3）、右边是「几个眼距」（1.95），
            // 结果恒为 -12 左右，`band` 永远是 0——真机上拖到 95 零变化，
            // 而 build、analyze、全测全绿（v1.3.34 真机验收抓出来的）。
            float yu = fq.y / fd;
            float yEdge = 1.95 - 0.69 * xa;
            float d = yu - yEdge;
            float band = 1.0 - smoothstep(0.10, 0.34, abs(d));
            if (band > 0.002 && xa < 1.50) {
                vec3 soft = ringAvg(tuv, texel * 7.0 * frs);
                float hf = lq - lumaOf(soft);
                float w = band * sk;
                // 暗带压在下颌缘的**下方**（脖子那一侧）：压在上方会顺着
                // 脸颊再画一道线，下巴反而显宽。
                float below = smoothstep(-0.06, 0.22, d);
                c *= 1.0 - 0.15 * amt * w * below;
                // 高光项**必须夹住上界**：`hf` 在头发与脸交界、鼻翼两侧
                // 可以到 0.4~0.5（那是细发丝的高对比），乘 0.70 就是上百级
                // 色差——真机上那道「下颌线」会变成一条白边。下颌缘本身的
                // 高光只有几个亮度级，所以上限取 0.05 并把系数抬到 1.2。
                c += vec3(clamp(hf, 0.0, 0.05)) * (amt * w * 1.2);
            }
        }

        // ——— 面部丰盈（v1.3.21）———
        //
        // 六项一个模板：椭圆选区 × 「只提暗处」× 肤色权重。
        //
        // 「只提暗处」这一条不能省。不加 luma 门限的话，额头高光和法令纹
        // 的沟底会被一起提亮——沟没变浅，整块区域反而更平更假（石膏感）。
        // 减阴影的全部意义就是**只在阴影里**加光。
        //
        // 选区位置全部以 fd（一个瞳距）为单位，换一张脸自动跟着缩。
        // 常数折算：眼中心 y=0、眉 -0.43、发际 -1.58、嘴 1.18、下巴尖 1.95。
        //
        // 权重用 max(sk, 0.30) 而不是 sk：阴影处的 skinWeight 有亮度下限，
        // 最需要提亮的地方恰好是 0（黑眼圈踩过同一个坑）。代价是头发也会
        // 拿到 0.30，所以每个椭圆的范围都刻意收在脸内，够不到发际与脖子。
        if (uForeheadFull > 0.5 || uEyeSocket > 0.5 || uCheekFull > 0.5 ||
            uNasolabial > 0.5 || uChinFull > 0.5 || uFaceFlat > 0.5) {
            // 有分割掩码时直接用 sk（掩码会把头发压到 0），没有掩码才退回
            // 「至少 0.30」的兜底——兜底是给暗部用的，不是给头发的。
            float skm = uSegOn > 0.5 ? sk : max(sk, 0.30);
            // 两条门限，不是一个：
            // - 沟槽类（眼窝 / 法令纹 / 唇下）用严的，只提真正的暗部，
            //   往亮处一提就会把沟边的亮面也抬起来，沟反而更明显；
            // - 补光类（额头 / 面颊 / 全脸）用松的，因为额头本身就亮，
            //   卡在 0.80 的话额头丰盈拉满几乎什么都不变（第一版实测）。
            float shade = 1.0 - smoothstep(0.26, 0.80, lq);
            float shadeL = 1.0 - smoothstep(0.52, 0.96, lq);

            // v1.3.53：祛纹分类里那三项（法令纹 / 眼窝 / 全脸平整）过去
            // 用的是「椭圆选区 × 只提暗处 × 加灰」。真机上拖法令纹到 100，
            // 出来的是鼻翼两侧**两团圆斑**——选区是圆的、shade 只按绝对
            // 亮度判、加的是灰，三件事叠一起必然如此（热图已归档）。
            //
            // 改成「只填真正的凹陷」：拿周围皮肤当参考，只补比周围暗的
            // 那一层，而且用乘法保住色相与毛孔纹理。像素蛋糕的高低频也
            // 是这个思路——只处理差分区间内的成分，区间外原样保留。
            vec3 fillAround = ringAvg(tuv, texel * 11.0 * frs);
            vec3 fillRaw = texture(uImage, tuv).rgb;
            float ddFill = lumaOf(fillAround) - lumaOf(fillRaw);
            // 上界同样重要：0.20 以上是睫毛、鼻孔、唇缝这类「黑线」，
            // 不是皮肤上的沟，提亮它会刷出一道白线。
            float groove = smoothstep(0.004, 0.045, ddFill) *
                           (1.0 - smoothstep(0.10, 0.20, ddFill));
            float litFill = smoothstep(0.22, 0.38, lumaOf(fillRaw));

            // 额头：眉线以上、发际线以内。上下都留一截，别吃眉毛和头发。
            if (uForeheadFull > 0.5) {
                float w = faceEllipse(fq, vec2(0.0, -0.98 * fd),
                                      vec2(0.86 * fd, 0.44 * fd));
                c += vec3(0.090, 0.087, 0.083) *
                     (uForeheadFull / 100.0 * shadeL * w * skm);
            }

            // 眼窝：上睑上方那块凹。比黑眼圈（眼下）高一个眼距的三分之一。
            if (uEyeSocket > 0.5) {
                float w = max(
                    faceEllipse(fq, vec2(-0.50 * fd, -0.26 * fd),
                                vec2(0.42 * fd, 0.20 * fd)),
                    faceEllipse(fq, vec2( 0.50 * fd, -0.26 * fd),
                                vec2(0.42 * fd, 0.20 * fd)));
                float k = uEyeSocket / 100.0 * w * skm * groove * litFill;
                c *= 1.0 + (min(ddFill, 0.075) * k * 0.85) /
                            max(lumaOf(c), 0.05);
            }

            // 苹果肌：和腮红同一个位置，但只加亮不加色——加色是化妆，
            // 加亮是丰盈，两件事分开两个滑杆，免得「想显年轻结果变成猴屁股」。
            if (uCheekFull > 0.5) {
                float w = max(
                    faceEllipse(fq, vec2(-0.72 * fd, 0.50 * fd),
                                vec2(0.48 * fd, 0.32 * fd)),
                    faceEllipse(fq, vec2( 0.72 * fd, 0.50 * fd),
                                vec2(0.48 * fd, 0.32 * fd)));
                c += vec3(0.092, 0.088, 0.084) *
                     (uCheekFull / 100.0 * shadeL * w * skm);
            }

            // 法令纹：鼻翼外侧 → 嘴角的两条**斜带**，不是两枚圆椭圆。
            // 原来画两个 0.30×0.42 眼距的椭圆，真机热图上就是左右各一团
            // 圆形亮斑，位置与纹的走向毫无关系。
            if (uNasolabial > 0.5) {
                float band = 0.0;
                for (int s = 0; s < 2; s++) {
                    float sg = s == 0 ? -1.0 : 1.0;
                    vec2 a = vec2(sg * 0.34 * fd, 0.62 * fd);
                    vec2 b = vec2(sg * 0.62 * fd, 1.30 * fd);
                    vec2 ab = b - a;
                    float t = clamp(dot(fq - a, ab) / dot(ab, ab), 0.0, 1.0);
                    float dist = length(fq - (a + ab * t));
                    float along = smoothstep(0.0, 0.12, t) *
                                  (1.0 - smoothstep(0.88, 1.0, t));
                    band = max(band,
                        (1.0 - smoothstep(0.10 * fd, 0.26 * fd, dist)) * along);
                }
                float k = uNasolabial / 100.0 * band * skm * groove * litFill;
                c *= 1.0 + (min(ddFill, 0.075) * k * 0.90) /
                            max(lumaOf(c), 0.05);
            }

            // 下巴：唇下阴影到下巴尖。上缘停在唇下，别把下唇一起提亮
            // （唇一提就显薄，等于偷偷改了唇形）。
            if (uChinFull > 0.5) {
                float w = faceEllipse(fq, vec2(0.0, 1.58 * fd),
                                      vec2(0.54 * fd, 0.34 * fd));
                c += vec3(0.085, 0.082, 0.079) *
                     (uChinFull / 100.0 * shade * w * skm);
            }

            // 全脸平整：整张脸的低频提亮，相当于把六个局部一起拖的省事版。
            // 幅度刻意压到单项的三分之二以下，否则和「立体」叠起来会糊成
            // 一张没有结构的平脸。
            if (uFaceFlat > 0.5) {
                float vy = 1.0 - smoothstep(1.02 * fd, 1.55 * fd, abs(fq.y));
                float hx = 1.0 - smoothstep(1.00 * fd, 1.42 * fd, abs(fq.x));
                // 「平整」是填平小凹坑，不是把整张脸刷白一档。
                float k = uFaceFlat / 100.0 * vy * hx * skm * groove * litFill;
                c *= 1.0 + (min(ddFill, 0.060) * k * 0.70) /
                            max(lumaOf(c), 0.05);
            }
        }

        // 牙齿：嘴部区域里「亮 + 低饱和」= 牙。
        //
        // 有牙齿掩码时以掩码为准。掩码是 Dart 侧在内唇多边形里做颜色聚类
        // 得到的（见 ToothField），比这个椭圆强两处：边界贴着牙列本身
        // （笑开的臼齿、露龈都在多边形里），而唇红上的润唇膏高光根本不可能
        // 被选中——它在多边形之外。椭圆只能按「眼距」猜嘴在哪，唇厚的人
        // 会把下半截牙漏掉。
        //
        // 颜色判据仍保留：掩码说的是「位置」，判据说的是「这颗像素确实像
        // 牙」。两者相乘才不会把牙龈和牙缝一起提亮。有掩码时把判据抬成
        // 软门（0.75 起），否则掩码边缘 0.5 的位置被二次收边压成 0.25，
        // 牙列外缘会出现一圈没白透的边。
        if (uTeethWhite > 0.5) {
            float amt = uTeethWhite / 100.0;
            float w;
            if (uToothOn > 0.5) {
                w = texture(uToothMap, tuv).r;
            } else {
                w = faceEllipse(fq, vec2(0.0, 1.18 * fd), vec2(0.52 * fd, 0.20 * fd));
            }
            if (w > 0.002) {
                float tooth = smoothstep(0.40, 0.70, lq)
                            * (1.0 - smoothstep(0.10, 0.28, chromaOf(c)));
                if (uToothOn > 0.5) tooth = mix(0.75, 1.0, tooth);
                float k = w * tooth * amt;
                // 黄牙的本质是黄，不是暗：先去色再提亮。
                c = mix(c, mix(vec3(lq), c, 0.30) * 1.16, k);
            }
        }

        // ———————————————— 牙齿补全（排齐 / 边缘补齐 / 祛瑕）————————————————
        //
        // 「牙齿」那一项只做美白，这三项补的是「白之外」的毛病：缝、
        // 外缘、牙面上的黑点。三者都**只在掩码内**，唇红上一个像素都不碰
        // ——牙列外的美白会把嘴唇洗成粉色，那是这类功能最常见的翻车。
        float lq2 = lumaOf(c);
        if (uToothOn > 0.5
            && (uTeethAlign > 0.5 || uTeethEdge > 0.5 || uTeethSpot > 0.5)) {
            float tm = texture(uToothMap, tuv).r;
            if (tm > 0.002) {
                // 排齐：沿牙列方向（横向）做小半径平滑。牙缝是竖的暗线，
                // 横向模糊正好填掉；牙齿的纵向明暗梯度保得住，不会变平板。
                if (uTeethAlign > 0.5) {
                    float amt = uTeethAlign / 100.0;
                    vec2 dt = texel * (1.5 + 5.0 * amt);
                    vec3 soft = (texture(uImage, clamp(tuv + vec2(dt.x, 0.0), 0.0, 1.0)).rgb +
                                 texture(uImage, clamp(tuv - vec2(dt.x, 0.0), 0.0, 1.0)).rgb +
                                 texture(uImage, clamp(tuv + vec2(dt.x, dt.y * 0.30), 0.0, 1.0)).rgb +
                                 texture(uImage, clamp(tuv - vec2(dt.x, dt.y * 0.30), 0.0, 1.0)).rgb) / 4.0;
                    c = mix(c, soft, tm * amt * 0.85);
                }
                // 祛瑕：牙面比周围暗的点（菜渣、龋斑）提到周围亮度。
                if (uTeethSpot > 0.5) {
                    float amt = uTeethSpot / 100.0;
                    vec3 soft = ringAvg(tuv, texel * 4.0);
                    float dark = smoothstep(0.008, 0.050, lumaOf(soft) - lq2);
                    c += vec3(max(0.0, lumaOf(soft) - lq2))
                       * (dark * amt * tm * 1.7);
                }
                // 边缘补齐：掩码 0.1..0.7 的那一圈（牙列外缘的半透明像素）
                // 也按美白处理，否则牙齿与唇之间挂一圈黄边。
                if (uTeethEdge > 0.5) {
                    float amt = uTeethEdge / 100.0;
                    float rim = smoothstep(0.05, 0.28, tm)
                              * (1.0 - smoothstep(0.42, 0.86, tm));
                    c = mix(c, mix(vec3(lq2), c, 0.35) * 1.10, rim * amt * 0.85);
                }
            }
        }

        // ———————————————— 眼白 / 虹膜 / 双眼皮 / 眼神光 ————————————————
        //
        // 这四项要知道「瞳仁在哪儿、眼裂多大」，妆区图里没有，所以走
        // AdjustSchema.eyeGeomFloat 那九个 float（两眼的中心与半宽半高）。
        // 半径全部用**眼半宽/半高**归一化：大小眼、近景远景同一组常数。
        if (uEyeGeomOn > 0.5) {
            for (int ei = 0; ei < 2; ei++) {
                float ecx = (ei == 0) ? uEyeLCx : uEyeRCx;
                float ecy = (ei == 0) ? uEyeLCy : uEyeRCy;
                float ehw = max((ei == 0) ? uEyeLHw : uEyeRHw, 1e-4);
                float ehh = max((ei == 0) ? uEyeLHh : uEyeRHh, 1e-4);
                vec2 d = vec2((uv.x - ecx) / ehw, (uv.y - ecy) / ehh);
                float r = length(d);
                float inEye = 1.0 - smoothstep(0.76, 1.04, r);
                // 虹膜环。**必须单独算，不能复用上面的 `d`。**
                //
                // `d` 的两个轴各除以「眼半宽」和「眼半高」，而真人眼裂的
                // 宽高比约 2.4（实测这张脸：半宽 67.5px、半高 28.5px）。
                // 于是同一个 `r` 在横向是 0.44×67.5=30px、纵向是
                // 0.44×28.5=13px —— 画出来是一个**横着压扁的椭圆环**：
                // 横向落到虹膜外的眼白上，纵向越过睑缘爬到上眼皮。
                // 真机表现是「美瞳拉到 100，整只眼睛连眼皮一起被涂成一
                // 块蓝」，中间那颗棕色虹膜反而原样留着（因为它在环里）。
                //
                // 虹膜是**圆的**，所以先把纵向折算回「以画面宽为单位」的
                // 尺度（dy 乘 H/W），再统一用眼半宽归一化。实测半径：
                // 虹膜 0.385 个眼半宽（这张脸 26px / 67.5px），瞳孔约 0.15。
                //
                // 系数是 **H/W 而不是 W/H**：uv 的一格在 x 方向是 W 个像素、
                // 在 y 方向是 H 个像素，要把纵向距离换成「宽度单位」得乘
                // H/W。反着写（乘 W/H）会把环拉成竖椭圆——真机上第一版就是
                // 这样，颜色虽然收进了虹膜，形状却比虹膜高一截。
                float ar = max(uSize.y, 1.0) / max(uSize.x, 1.0);
                vec2 di = vec2(uv.x - ecx, (uv.y - ecy) * ar) / ehw;
                float ri = length(di);
                float irisRing = smoothstep(0.13, 0.19, ri)
                               * (1.0 - smoothstep(0.34, 0.40, ri));
                // 旧名保留给「眼白净化」这类按眼裂算的项（它们本来就该
                // 跟着眼裂的椭圆走），虹膜两项改用 [irisRing]。
                float ring = irisRing;

                // 眼白净化：只吃「亮 + 低饱和」，那是巩膜。虹膜有彩、
                // 瞳孔深，都不动——否则得到一双塑料发光眼。
                //
                // 1.11 而不是 1.06：巩膜本来就压在 0.75 以上的亮度，6% 的
                // 提亮在 8 位量化里只剩 3–4 级，真机上拉满实测最大差 15，
                // 等于没做。11% 才有「眼白干净了」的观感，又不至于烧白。
                if (uEyeWhite > 0.5 && inEye > 0.002) {
                    float amt = uEyeWhite / 100.0;
                    float sc = smoothstep(0.16, 0.40, lq2)
                             * (1.0 - smoothstep(0.09, 0.22, chromaOf(c)));
                    c = mix(c, mix(vec3(lq2), c, 0.60) * 1.11,
                            inEye * sc * amt * 0.9);
                }
                // 虹膜矫正：只转虹膜环的色相，瞳孔与外圈不动。
                if (abs(uIrisFix) > 0.5 && ring > 0.002) {
                    float k = uIrisFix / 100.0;
                    vec3 hsl = rgb2hsl(clamp(c, 0.0, 1.0));
                    // 0.10 而不是 0.05：虹膜只有 20 多像素宽、又落在低饱和
                    // 的棕色上，0.05 圈色相在真机上最大只改 13 级（看不出来）。
                    hsl.x = fract(hsl.x + k * 0.10);
                    hsl.y = clamp(hsl.y * (1.0 + k * 0.45), 0.0, 1.0);
                    c = mix(c, hsl2rgb(hsl), ring * abs(k) * 0.72);
                }
                // 美瞳：虹膜环换色。比「虹膜矫正」彻底——校正在原色上偏
                // 一点，美瞳是直接换一个瞳色。
                if (uContactLens > 0.5 && ring > 0.002) {
                    float amt = uContactLens / 100.0;
                    float hue = fract(0.55 + uContactHue / 100.0 * 0.16);
                    vec3 lens = hsl2rgb(vec3(hue, 0.55, 0.38));
                    c = mix(c, mix(lens, c, 0.22), ring * amt * 0.85);
                }
                // 卧蚕：下睑下方一条亮带 + 上缘一道浅影。只有亮带是一道
                // 白杠，有影才像「鼓起来的一小条」。
                if (uAegyoSal > 0.5) {
                    float amt = uAegyoSal / 100.0;
                    float band = 1.0 - smoothstep(0.55, 1.05,
                        length(vec2(d.x / 0.92, (d.y - 0.92) / 0.30)));
                    float shade = 1.0 - smoothstep(0.55, 1.05,
                        length(vec2(d.x / 0.85, (d.y - 0.66) / 0.16)));
                    // 0.055 → 0.115：卧蚕是「鼓起来的一条肉」，比周围亮
                    // 15~25% 才看得出来。0.055 只有 13 级灰，真机上等于
                    // 没做。上缘那道影同步加到 0.055，否则亮带是一条白杠。
                    c += vec3(0.115) * (band * amt);
                    c -= vec3(0.055) * (shade * amt * 0.8);
                }
                // 双眼皮：睑缘上方压一条浅沟。
                //
                // 0.11 而不是 0.052：原来是 13 级灰、宽度 0.44 眼半高的软
                // 斜坡，真机上几乎看不出来（实测最大差 13）。真褶子在侧光
                // 下是一条明显暗线，0.11 约 28 级才够。
                if (uDoubleLid > 0.5) {
                    float amt = uDoubleLid / 100.0;
                    float crease = -1.02 - 0.26 * (1.0 - d.x * d.x);
                    float cw = 1.0 - smoothstep(0.35, 1.0,
                                                abs(d.y - crease) / 0.20);
                    float gate = 1.0 - smoothstep(0.88, 1.12, abs(d.x));
                    c -= vec3(0.11) * (cw * gate * amt);
                }
                // 眼神光：虹膜上的一个小亮点。位置绕圆心转，默认在左上
                // ——真实光源多在上方，眼神光落在同一侧才不假。
                //
                // 尺寸与强度是真机量出来的：原来全亮核心只有 0.10×0.30 个
                // 眼半宽（约 2 像素），拉满只改动 77 个像素，等于没做。
                // 真人的眼神光大约是虹膜直径的 1/6，且核心是过曝的白点、
                // 边缘才羽化——所以改成「0.17 宽的圆盘 + 快速衰减」。
                if (uCatchLight > 0.5) {
                    float amt = uCatchLight / 100.0;
                    float ang = -2.30 + uCatchAngle / 100.0 * 3.1416;
                    vec2 off = vec2(cos(ang), sin(ang)) * 0.30;
                    float spot = 1.0 - smoothstep(0.34, 1.0,
                        length(vec2((d.x - off.x) / 0.17,
                                    (d.y - off.y) / 0.15)));
                    float inside = 1.0 - smoothstep(0.50, 0.76, r);
                    c += vec3(0.46) * (spot * inside * amt);
                }
            }
        }

        // ———————————————— 妆容 ————————————————
        //
        // 妆区图（sampler 10）给的是「这点在不在妆区」，颜色由滑杆现算。
        // 所以这十项不需要任何素材包：眼影是沿睑缘的软色带，眼线是同一
        // 条带上的硬边，美瞳是虹膜环上的换色。
        if (uMakeupOn > 0.5) {
            vec4 mk = texture(uMakeupMap, tuv);

            // 眼影：把眼皮压暗一点并染上色。**乘**而不是加——加色会反光，
            // 眼皮上出现一块不该有的高光，一眼看出是贴的。
            if (uEyeShadow > 0.5 && mk.r > 0.002) {
                float amt = uEyeShadow / 100.0;
                float hue = fract(0.075 + uEyeShadowHue / 100.0 * 0.085);
                // 色相基准 v1.3.32 从 0.885（洋红）挪到 0.075（棕红）：
                // 参数默认值是 0，原来那个 0.885 意味着**一开就是一头紫**，
                // 真机上像贴了一片紫纸。现在整段都落在暖色区间：
                // -100 玫瑰红 → 0 棕 → +100 金棕。
                // 目标亮度跟着皮肤走：亮皮肤上不至于变脏，暗皮肤上不至于
                // 变出一块发光的粉。
                float lc = clamp(lumaOf(c) * 0.42, 0.06, 0.45);
                vec3 tint = hsl2rgb(vec3(hue, 0.38, lc));
                // 「先乘后加」：乘 0.60 保住眼窝原本的明暗关系（按绝对色
                // 混会把整片眼皮抹成一块死色），加 tint*0.22 负责色相。
                vec3 shaded = c * 0.60 + tint * 0.22;
                c = mix(c, shaded, mk.r * amt * 0.85);
            }
            // 眼线 / 睫毛：按眼部几何**现算**，不读妆区图的 G 通道。
            //
            // 妆区图是 256² 的，一个纹素在 1080 宽的预览里约等于 9px；而
            // 眼线只有 3~5px 宽，落进掩码就变成一串断续的点——真机上
            // 「眼线」拉到 93 只有 30 个像素发生变化（同一通道的「睫毛」
            // 1043 个，也同样是断的）。线宽是**像素**量级的东西，只能
            // 在全分辨率上解析求解。掩码那条路留作兜底：万一眼部几何
            // 拿不到（uEyeGeomOn = 0），至少还能画出一条虚的。
            if (uEyeGeomOn > 0.5
                && (uEyeLiner > 0.5 || uLashLine > 0.5)) {
                float amtL = uEyeLiner / 100.0;
                float amtS = uLashLine / 100.0;
                float px = 1.0 / max(uSize.y, 1.0);
                for (int ei = 0; ei < 2; ei++) {
                    float ecx = (ei == 0) ? uEyeLCx : uEyeRCx;
                    float ecy = (ei == 0) ? uEyeLCy : uEyeRCy;
                    float ehw = max((ei == 0) ? uEyeLHw : uEyeRHw, 1e-4);
                    float ehh = max((ei == 0) ? uEyeLHh : uEyeRHh, 1e-4);
                    float edx = (uv.x - ecx) / ehw;
                    if (abs(edx) > 1.16) continue;
                    // 上睑弧线：中间高、两端低（与妆区图的 lid 同一公式，
                    // 两边必须一致，否则眼线和眼影带的走向会对不上）
                    float lid = -0.52 - 0.42 * (1.0 - edx * edx);
                    float edy = (uv.y - ecy) / ehh;
                    float dist = abs(edy - lid);
                    // 线宽以眼高为单位，但**不窄于 1.5 个像素**
                    float w = 0.16 * (1.0 - 0.40 * abs(edx));
                    w = max(w, 1.5 * px / ehh);
                    float lin = 1.0 - smoothstep(w * 0.30, w, dist);
                    if (uEyeLiner > 0.5 && lin > 0.002) {
                        // 硬边是刻意的：羽化过的眼线看起来像黑眼圈。
                        float hard = lin * lin;
                        c = mix(c, vec3(0.055, 0.048, 0.050),
                                hard * amtL * 0.92);
                    }
                    if (uLashLine > 0.5 && lin > 0.002) {
                        // 一根一根：横向高频阈值。位置只跟画面 x 有关，
                        // 预览与导出用同一个随机序列，不会闪。
                        float stroke = step(0.40,
                            hash(vec2(floor(uv.x * 900.0), 7.0)));
                        c = mix(c, vec3(0.060, 0.050, 0.055),
                                lin * stroke * amtS * 0.88);
                    }
                }
            } else if (mk.g > 0.002) {
                if (uEyeLiner > 0.5) {
                    float amt = uEyeLiner / 100.0;
                    c = mix(c, mix(c, vec3(0.055, 0.048, 0.050), 0.88),
                            smoothstep(0.22, 0.72, mk.g) * amt);
                }
                if (uLashLine > 0.5) {
                    float amt = uLashLine / 100.0;
                    float stroke = step(0.42,
                        hash(vec2(floor(uv.x * 760.0), 3.0)));
                    c = mix(c, vec3(0.060, 0.050, 0.055),
                            mk.g * amt * stroke * 0.85);
                }
            }
            // 修容：沿**脸缘内侧**的一条竖向暗带（颧弓下缘 → 下颌角）。
            //
            // v1.3.32 改几何：原来只拿「离中线的绝对距离」当门，0.05..0.26
            // 又是**画面 uv** 单位，跟脸的尺度无关——脸小的时候整条门都在
            // 脸外，脸大的时候腮红整块被压暗，两边都不对。现在用眼距当尺
            // （`uFaceEye`），并且加「眼线以下」的门：修容从来不在太阳穴
            // 上，也不会压到笑肌正中间。
            if (uContour > 0.5) {
                float amt = uContour / 100.0;
                // 换成 faceSpace 再比：它在 uv 里是各向不同的（x 按宽、
                // y 按高归一），直接比长度会让竖构图的纵向门被放大约两成。
                float fe = max(uFaceEye, 1e-3);
                vec2 cq = faceSpace(uv);
                float dxn = abs(cq.x) / fe;
                float dyn = cq.y / fe;
                float outer = smoothstep(0.55, 0.90, dxn);
                float lower = smoothstep(-0.25, 0.30, dyn);
                // 下颌以下收干净：`uFaceY` 是**两眼中点**，下巴在 2.2 个
                // 眼距以下，1.35~1.75 正好是「下颌角到下巴」这一段。少了
                // 这一刀，修容会顺着脖子一路压到锁骨上。
                float jawCut = 1.0 - smoothstep(1.35, 1.75, dyn);
                float w = outer * lower * jawCut * sk;
                // 0.15 → 0.19：0.15 在真机上只有 30 级（12%），读不出
                // 「立体」，只像两边有点脏。
                c *= 1.0 - 0.19 * amt * w;
            }
            // 雀斑妆：面颊里撒一层固定的小点。位置只跟画面坐标有关，
            // 缩放预览与导出时都不闪（用随机数就会闪）。
            if (uFreckleArt > 0.5 && mk.a > 0.002) {
                float amt = uFreckleArt / 100.0;
                vec2 g = uv * 520.0;
                float n2 = hash(floor(g));
                float dotm = smoothstep(0.88, 0.96, n2)
                           * (1.0 - smoothstep(0.22, 0.46,
                                               length(fract(g) - 0.5)));
                c = mix(c, c * vec3(0.52, 0.40, 0.33), dotm * mk.a * amt * 0.9);
            }
            // 唇釉：正值给下唇加高光（只加在本来就亮的地方），负值哑光。
            if (abs(uLipGloss) > 0.5 && mk.b > 0.002) {
                float k = uLipGloss / 100.0;
                if (k > 0.0) {
                    c += vec3(0.11) * (k * mk.b * smoothstep(0.42, 0.80, lq2));
                } else {
                    c = mix(c, mix(vec3(lq2), c, 0.55), -k * mk.b * 0.55);
                }
            }
        }

        // ———————————————— 祛妆 ————————————————
        //
        // 反向能力：这张脸本来就有妆，把它减掉。判据是同一张妆区图加
        // 饱和度——唇、眼、颊三块里高饱和的像素降饱和、提一点明度。
        // 全脸祛妆是三者合并，单项可以留一点（比如眼妆留、口红去）。
        if (uMakeupOn > 0.5) {
            vec4 mk2 = texture(uMakeupMap, tuv);
            float all = uRemoveMakeup / 100.0;
            float wLip = max(all, uRemoveLip / 100.0) * mk2.b;
            float wEye = max(all, uRemoveEye / 100.0) * max(mk2.r, mk2.g);
            float wCheek = max(all, uRemoveBlush / 100.0) * mk2.a;
            float wm = max(wLip, max(wEye, wCheek));
            if (wm > 0.002) {
                vec3 hsl = rgb2hsl(clamp(c, 0.0, 1.0));
                // 只压「比皮肤艳」的那部分：唇色本来就艳，降到皮肤水平就
                // 够了，全降到 0 会得到一张没有血色的脸。
                hsl.y *= 1.0 - 0.80 * wm;
                hsl.z = mix(hsl.z, 0.70, 0.20 * wm);
                c = mix(c, hsl2rgb(hsl), clamp(wm, 0.0, 1.0) * 0.92);
            }
            // 眉色减淡：用眉妆那三点几何，把画出来的眉压回肉色。
            if (uRemoveBrow > 0.5 && uBrowOn > 0.5) {
                float amt = uRemoveBrow / 100.0;
                float bw = max(
                    browBand(fq, faceSpace(vec2(uBrowLHx, uBrowLHy)),
                                 faceSpace(vec2(uBrowLAx, uBrowLAy)),
                                 faceSpace(vec2(uBrowLTx, uBrowLTy)), 0.0, 0.10),
                    browBand(fq, faceSpace(vec2(uBrowRHx, uBrowRHy)),
                                 faceSpace(vec2(uBrowRAx, uBrowRAy)),
                                 faceSpace(vec2(uBrowRTx, uBrowRTy)), 0.0, 0.10));
                if (bw > 0.002) {
                    vec3 hsl = rgb2hsl(clamp(c, 0.0, 1.0));
                    hsl.y *= 1.0 - 0.85 * amt * bw;
                    hsl.z = mix(hsl.z, 0.62, 0.45 * amt * bw);
                    c = mix(c, hsl2rgb(hsl), bw * amt * 0.85);
                }
            }
        }

        // ———————————————— 祛纹九项 ————————————————
        //
        // 纹路图给的是「这点有多像一条凹陷的暗线」，本区域提多少由滑杆
        // 决定。九项共用一次检测、一次采样，只是门控不同。
        //
        // 提亮而不是模糊：纹是**一条**暗线，模糊会把线两侧的皮肤一起抹平，
        // 出来是一片糊；只把线本身往周围皮肤的亮度抬，毛孔还在、线没了。
        if (uWrinkleOn > 0.5) {
            vec4 wf = texture(uWrinkleMap, tuv);
            float ax2 = abs(fq.x) / fd;
            float lift = 0.0;
            // 抬头纹在额部靠外，川字纹在中线——同一通道按离中线远近分。
            //
            // 门控的位置必须和检测的**区域**对得上。检测把「|x−中线| <
            // 0.42 个脸宽」收进额部通道，换算成眼距单位是 0.39；上一版门控
            // 写到 0.20..0.52，整个额部只落在斜坡的中段，最强处也只有 0.42
            // ——实测滑杆 97 时画面零变化（差值 <3/255，我一开始以为掩码
            // 没传到着色器）。现在让它在 0.10..0.24 内到满，中线留一条窄
            // 缝给川字纹。
            lift = max(lift, wf.r * (uForeheadLine / 100.0)
                             * smoothstep(0.10, 0.24, ax2));
            lift = max(lift, wf.r * (uGlabellaLine / 100.0)
                             * (1.0 - smoothstep(0.30, 0.52, ax2)));
            lift = max(lift, wf.g * (uCrowFeet / 100.0));
            // 鼻背（靠中线）/ 脸颊（靠外）同理。
            lift = max(lift, wf.b * (uNoseLine / 100.0)
                             * (1.0 - smoothstep(0.08, 0.22, ax2)));
            lift = max(lift, wf.b * (uCheekLine / 100.0)
                             * smoothstep(0.12, 0.30, ax2));
            // 嘴周（靠中线）/ 木偶（靠外）。
            lift = max(lift, wf.a * (uPerioralLine / 100.0)
                             * (1.0 - smoothstep(0.18, 0.36, ax2)));
            lift = max(lift, wf.a * (uMarionetteLine / 100.0)
                             * smoothstep(0.10, 0.24, ax2));
            // 颈纹：下脸通道里「下巴以下」的那一半。
            //
            // 判据是「下巴线有没有」而不是「有没有检测到人体」：半身照、
            // 头肩像里脖子清清楚楚，MediaPipe 的 pose 却常常给不出可信
            // 的肩线（uBodyCov = 0），整项就这么被关掉了——真机上滑杆
            // 拉到 93，零像素变化。现在没有身形时由 Dart 端用**面部
            // 下巴点**填 uBodyChin，脖子还在就还能祛颈纹。
            if (uBodyChin > 0.01) {
                float below = smoothstep(uBodyChin - 0.005,
                                         uBodyChin + 0.020, uv.y);
                lift = max(lift, wf.a * (uNeckLine / 100.0) * below);
            }
            // 唇纹：只唇内。
            if (uMakeupOn > 0.5) {
                float lipm = texture(uMakeupMap, tuv).b;
                lift = max(lift, wf.a * (uLipLine / 100.0) * lipm);
            }
            if (lift > 0.002) {
                float rsw = clamp(max(uSize.x, uSize.y) / 1400.0, 0.7, 4.0);
                vec3 around = ringAvg(tuv, texel * 12.0 * rsw);
                // lq2 是牙齿块之前算的「处理链中途亮度」，而 around 采的是
                // 原图——两者不同源。磨皮 / 美白一开，dd 就凭空变大或变负，
                // 提亮量完全不可控。这里全部改用原图。
                vec3 wlRaw = texture(uImage, tuv).rgb;
                float dd = lumaOf(around) - lumaOf(wlRaw);
                // 只认「比周围暗一点点」的浅凹槽：极黑的结构（睫毛、鼻孔、
                // 唇缝）不是纹，补它只会刷出一道白线。
                float lit = smoothstep(0.22, 0.38, lumaOf(wlRaw));
                float k = clamp(lift, 0.0, 1.0) * lit *
                          smoothstep(0.004, 0.040, dd) *
                          (1.0 - smoothstep(0.10, 0.20, dd));
                // 乘法保色相与纹理；加法 `c += vec3(dd)*1.15` 会把暗线
                // 冲成灰白一片，而且 dd 没有上限，遇到纯黑像素能直接
                // 加 0.5 —— 这就是「乱来」最直观的那一层。
                // 0.85 → 1.0、上限 0.070 → 0.10（v1.3.54）：补到与周围同亮
                // 是这一段的**数学上限**，乘 0.85 等于永远留 15% 纹在脸上；
                // 而真纹的凹陷常到 0.08~0.12，压在 0.070 又是给深纹打七折。
                // 两处一起收，真机上抬头纹拉满只差 16 级——「拉到底没反应」。
                float add = min(max(dd, 0.0), 0.10) * k;
                c *= 1.0 + add / max(lumaOf(c), 0.05);
            }
        }

        // 红润：加的是血色不是洋红——R 提得多、G 一点点、B 不动。
        if (uBlush > 0.5) {
            float amt = uBlush / 100.0;
            // 有妆区图时用 A 通道（面颊椭圆）：它的位置按颊点而不是
            // 「左右各 0.75 个眼距」定，脸宽的人腮红不会跑到鬓角上。
            float w = uMakeupOn > 0.5
                ? texture(uMakeupMap, tuv).a
                : max(faceEllipse(fq, vec2(-0.75 * fd, 0.55 * fd),
                                  vec2(0.46 * fd, 0.38 * fd)),
                      faceEllipse(fq, vec2( 0.75 * fd, 0.55 * fd),
                                  vec2(0.46 * fd, 0.38 * fd)));
            // **v1.3.32 换成乘法着色。** 原来是加 `vec3(0.155,0.042,0.016)`：
            // R 独涨 0.15、G/B 几乎不动，两块地方被匀匀地推成一片粉白，
            // 底下的毛孔、雀斑、明暗起伏全被冲掉——真机上看就是贴了两张
            // 粉红贴纸，边界还很清楚。
            //
            // 血色是**乘**出来的：皮肤本身的明暗与纹理全部保留，只是把
            // G/B 压下去一点（降低饱和度偏红），R 微升。w 再平方一次，
            // 羽化边从「6 个分析像素」拉长到十来个，边界看不出来。
            float bw = w * w * amt * sk;
            c = mix(c, c * vec3(1.045, 0.845, 0.815), bw * 0.85);
            // 极浅的底光：不加这一点，深色皮肤上的腮红只剩「变暗」。
            c += vec3(0.030, 0.004, 0.002) * bw;
        }

        // 眉妆：沿眉头 → 眉峰 → 眉尾三点连成的曲线揉一条色带。
        //
        // 为什么值得单独做一项：眉毛是脸上信息量最大的一条线，稀疏、断眉、
        // 两边不对称都一眼能看见；而前面那七项几何滑杆只能把眉毛挪位置，
        // 挪不出「多出来的一截毛」。补形只能靠颜料。
        //
        // 三个点是**画面 uv**，先换成面部坐标（短边归一化）再用：同一个
        // 眉长在横竖构图里才是同一个数，否则横构图的色带会被拉成一条片。
        //
        // 没有地标（uBrowOn = 0）整段跳过——眉形不是椭圆能兜底的东西，
        // 猜一个位置画上去只会画在额头上。
        if (uBrowTint > 0.5 && uBrowOn > 0.5) {
            float amt = uBrowTint / 100.0;
            // 眉峰最多抬 / 压一成眉长。这个量是**被颜料本身限制住**的：
            // 颜料只能把已有的毛压暗，压不出一撮新的毛。抬到两成（第一版）
            // 时色带上半截落在额头的皮肤上，真机上看就是眉毛上方浮着一片
            // 灰云。想要真的改眉形要用「眉毛」那五根几何滑杆——那是位移场，
            // 真的把毛搬走。
            float arch = uBrowArch / 100.0 * 0.10;
            // 半线宽 0.088 眉长（整条色带约是眉长的 18%）：真机量过，这张
            // 测试图上眉毛实际厚 24px、眉长 115px ≈ 0.21 眉长，色带宽过它
            // 才会盖住整条毛。滑杆把半线宽拉到 0.040~0.136。
            float thick = 0.088 * (1.0 + 0.55 * uBrowWeight / 100.0);
            float w = max(
                browBand(fq, faceSpace(vec2(uBrowLHx, uBrowLHy)),
                             faceSpace(vec2(uBrowLAx, uBrowLAy)),
                             faceSpace(vec2(uBrowLTx, uBrowLTy)), arch, thick),
                browBand(fq, faceSpace(vec2(uBrowRHx, uBrowRHy)),
                             faceSpace(vec2(uBrowRAx, uBrowRAy)),
                             faceSpace(vec2(uBrowRTx, uBrowRTy)), arch, thick));
            if (w > 0.002) {
                // 这一带的「毛发量」：只看当前像素不行——毛与毛之间的皮肤
                // 只有几像素宽，单点判断会说「这里没有毛」，于是断眉的空洞
                // 永远补不上色，反倒是毛外侧的皮肤被涂了一片。取四邻域
                // （间距 ≈ 半线宽）一起看，才是「这一带到底有没有毛」。
                //
                // 只有已经落进色带的像素才走这 4 次采样，代价换一整块自然
                // 得多的填充：眉毛变浓的本质就是「毛之间的缝被填上了」。
                float e = 0.030 * fd;   // ≈ 0.088 眉长，见下面 thick 的推导
                float near = (lq
                    + lumaOf(texture(uImage, clamp(uvToTex(faceUv(fq + vec2(e, 0.0))), 0.0, 1.0)).rgb)
                    + lumaOf(texture(uImage, clamp(uvToTex(faceUv(fq + vec2(0.0, e))), 0.0, 1.0)).rgb)
                    + lumaOf(texture(uImage, clamp(uvToTex(faceUv(fq - vec2(e, 0.0))), 0.0, 1.0)).rgb)
                    + lumaOf(texture(uImage, clamp(uvToTex(faceUv(fq - vec2(0.0, e))), 0.0, 1.0)).rgb)) * 0.2;
                // 落在毛里（含毛之间的缝）给足，落在毛外的皮肤只给四成——
                // 这就是「变浓」和「贴了一条眉贴」的分界。
                float hair = 1.0 - smoothstep(0.10, 0.36, near);
                float fill = mix(0.42, 1.0, hair);
                // 眉色是**把原像素压暗**，不是盖一个固定色：固定色在逆光
                // 照片上比皮肤还亮，在暗调照片上又变成两块黑斑。
                // 系数 0.44 是照真机调的：0.50 时毛发之间的皮肤只掉 15%，
                // 一张本来就浓的眉看不出「补过」。
                vec3 m = mix(vec3(0.46, 0.46, 0.46), vec3(0.44, 0.34, 0.27),
                             uBrowTone / 100.0 * 0.5 + 0.5);
                c = mix(c, c * m + vec3(0.005), w * fill * amt * 0.90);
            }
        }

        // 口红：嘴部椭圆里「有颜色 + 不是牙齿」的像素才是唇。
        // 牙齿的特征正好相反（亮而低饱和），口腔内部则很暗，两条门限
        // 正好把它们夹在外面——所以不用画唇形也不会涂到牙上。
        //
        // v1.3.22 的调整，都是被「一键风格」把值推上去之后才暴露的。
        //
        // **色彩空间定案：`c` 是 gamma 编码（sRGB）值，不是线性值。**
        // 这一条我用探针实测过：把 lq / R/G / chroma 直接画到嘴上读像素，
        // 脸颊肤色 lq=0.576、R/G=1.30——按线性算这两项该是 0.36 / 1.76。
        // 之前我拿 sRGB 截图换算成线性值去设门限，两版都对不上数据：
        // 第一版 R/G 门限写成 1.32~1.52（皮肤的 1.47 刚好越线）→ 上唇上方
        // 那圈皮肤整块被染红；第二版改按线性写成 2.02~2.40 → 唇的 1.93
        // 被关在门外，口红彻底不生效、面板上却还显示 75。
        //
        // 探针实测（人像档 + 上镜，1080×2400，照片区 566×781）：
        //
        // | 采样点 | lq | R/G | chroma |
        // |---|---|---|---|
        // | 人中（皮肤） | 0.478 | 1.47 | 0.302 |
        // | 脸颊 / 嘴角外皮肤 | 0.576 | 1.30 | 0.286 |
        // | 上唇 | 0.286~0.400 | 1.57~1.93 | 0.25~0.26 |
        // | 唇缝 | 0.498 | 1.74 | 0.333 |
        // | 下唇 | 0.420 | 1.63 | 0.275 |
        // | 下唇高光 | 0.549 | 1.47 | 0.282 |
        // | 嘴角外头发 | 0.282 | 1.40 | 0.184 |
        //
        // 三条判据的分工（数字全部来自上表，不是换算值）：
        // 1. `rg` 1.45~1.62 是唯一真正分得开唇与皮肤的判据：唇 1.57~1.93、
        //    皮肤 1.30~1.47。人中 1.47 落在门限起点，只拿到 13% 的权重；
        //    嘴角外头发 1.40 直接出局。
        // 2. `lq` 上限 0.60~0.78 只挡牙齿与最亮的高光——**不能指望它挡皮肤**，
        //    皮肤 0.576 和唇缝 0.498 几乎挨在一起。下唇高光的 R/G 也掉到
        //    1.47，和皮肤一样，所以那一小块本来就不该上色。
        // 3. `lq` 下限 0.10~0.20 挡口腔内部（几乎没有可见光）。
        //
        // 色度不参与分唇与皮肤：`chromaOf` 返回 `max - min` 的绝对差，
        // 皮肤 0.302 比唇 0.25 还高，它只能挡灰白（牙齿/高光）。
        //
        // 半宽 0.52fd / 半高 0.30fd 不能再收：fd≈135px 时嘴唇实际是
        // ±0.33fd 宽、0.91~1.45fd 高，收到 0.46 时椭圆边缘正好落在唇外，
        // 口红整块失效（75 和 100 的结果一模一样）。
        if (uLipTint > 0.5) {
            float amt = uLipTint / 100.0;
            // 有妆区图时以**唇形**为准，没有才退回椭圆。
            //
            // 椭圆是按眼距猜嘴在哪：唇厚的人下半截唇露在椭圆外，嘴角
            // 外的一小块皮肤又被染红（看起来像口红花了）。妆区图的 B
            // 通道是「外唇椭圆减内唇开口」，边界贴着唇缘，还会在嘴角
            // 收细——这是「口红跟着唇形走」与「整片叠色」的分界。
            float w = uMakeupOn > 0.5
                ? texture(uMakeupMap, tuv).b
                : faceEllipse(fq, vec2(0.0, 1.18 * fd), vec2(0.52 * fd, 0.30 * fd));
            if (w > 0.002) {
                float ch = chromaOf(c);
                // R/G 比才是唇与皮肤的分界线：皮肤 1.30~1.47、唇 1.57~1.93。
                // 色度判据在这里分不开（皮肤 max-min 比唇还高），只能靠这一条
                // 挡住上唇上方那圈皮肤。
                float rg = c.r / max(c.g, 1e-3);
                float lip = smoothstep(0.045, 0.14, ch)          // 唇比灰白有颜色
                          * smoothstep(1.45, 1.62, rg)           // 唇比皮肤偏红
                          * (1.0 - smoothstep(0.60, 0.78, lq))   // 牙齿比唇亮得多
                          * smoothstep(0.10, 0.20, lq);          // 口腔内部太暗，别染
                float k = w * lip * amt * 0.75;
                if (k > 0.001) {
                    // 色号：0 = 正红，负偏莓紫、正偏橘红（色相环上 ±0.055 圈）。
                    float hTarget = fract(uLipHue / 100.0 * 0.055);
                    vec3 hsl = rgb2hsl(c);
                    float dh = fract(hTarget - hsl.x + 0.5) - 0.5;
                    hsl.x = fract(hsl.x + dh);
                    // 饱和度往「口红」那一档靠，但保留原有结构的一定比例：
                    // 只取 max(原值, 下限) 在本来就偏红的唇上等于没动
                    // （实测 R 通道纹丝不动，只掉了 G/B），不像涂了口红。
                    hsl.y = clamp(hsl.y * 0.35 + 0.58, 0.0, 0.98);
                    // 口红本身略深于唇色，压一点亮度才不像「贴纸」。
                    hsl.z = clamp(hsl.z * 0.92, 0.03, 0.85);
                    c = mix(c, hsl2rgb(hsl), k);
                }
            }
        }
    }

    // 1. 空间类效果：近邻细节 / 远邻局部对比
    float l0 = lumaOf(c);
    // 留一份**原图**颜色：亮度 / 颜色范围蒙版必须按未调整的像素判定，
    // 否则推曝光、拉曲线之后选区会跟着漂（Lightroom 也是锁在原图上算的）。
    vec3 srcRgb = c;
    vec3 nearAvg = c;
    float detailNear = 0.0;
    float detailFar = 0.0;
    float spatial = abs(uTextureAmt) + abs(uClarity) + uSharpen
                  + uNoiseReduction + uColorNoise
                  // 局部清晰度也要算进来：否则全局清晰度为 0 时 detailFar
                  // 根本没算，蒙版里的清晰度就是个静默无效项。
                  + abs(uMask0Clarity) + abs(uMask1Clarity)
                  + abs(uMask2Clarity) + abs(uMask3Clarity);
    if (spatial > 0.5) {
        vec3 n = vec3(0.0);
        n += texture(uImage, tuv + vec2(-1.0, -1.0) * texel).rgb;
        n += texture(uImage, tuv + vec2( 1.0, -1.0) * texel).rgb;
        n += texture(uImage, tuv + vec2(-1.0,  1.0) * texel).rgb;
        n += texture(uImage, tuv + vec2( 1.0,  1.0) * texel).rgb;
        n += texture(uImage, tuv + vec2( 0.0, -1.0) * texel).rgb * 2.0;
        n += texture(uImage, tuv + vec2( 0.0,  1.0) * texel).rgb * 2.0;
        n += texture(uImage, tuv + vec2(-1.0,  0.0) * texel).rgb * 2.0;
        n += texture(uImage, tuv + vec2( 1.0,  0.0) * texel).rgb * 2.0;
        n += c * 4.0;
        n /= 16.0;
        detailNear = l0 - lumaOf(n);

        vec2 ft = texel * 7.0;
        vec3 f = vec3(0.0);
        f += texture(uImage, tuv + vec2( ft.x, 0.0)).rgb;
        f += texture(uImage, tuv + vec2(-ft.x, 0.0)).rgb;
        f += texture(uImage, tuv + vec2(0.0,  ft.y)).rgb;
        f += texture(uImage, tuv + vec2(0.0, -ft.y)).rgb;
        f /= 4.0;
        detailFar = l0 - lumaOf(f);
        nearAvg = n;
    }

    c += detailNear * (uTextureAmt / 100.0) * 0.9;
    c += detailFar  * (uClarity / 100.0) * 1.5;
    // 锐化：半径决定取样距离、细节决定小反差的抬升、蒙版把锐化收进边缘。
    // 三个新参数取默认值时，下面整段退化成原来的 detailNear * 1.8。
    float shAmt = uSharpen / 100.0;
    if (shAmt > 0.001) {
        float radius = clamp(uSharpenRadius, 0.5, 3.0);
        float sd = clamp(uSharpenDetail / 100.0, 0.0, 1.0);
        float sm = clamp(uSharpenMasking / 100.0, 0.0, 1.0);
        float detail = detailNear;
        if (radius > 1.05) {
            vec2 rt = texel * radius;
            vec3 wide = vec3(0.0);
            wide += texture(uImage, tuv + vec2( rt.x, 0.0)).rgb;
            wide += texture(uImage, tuv + vec2(-rt.x, 0.0)).rgb;
            wide += texture(uImage, tuv + vec2(0.0,  rt.y)).rgb;
            wide += texture(uImage, tuv + vec2(0.0, -rt.y)).rgb;
            // 4 邻域（不含中心）的残差天然比 8 邻域加权大约一倍，先归一到
            // 同一量级再混，否则半径一变大就把整张图顶成浮雕。
            detail = mix(detailNear, (l0 - lumaOf(wide * 0.25)) * 0.5,
                         clamp((radius - 1.0) / 2.0, 0.0, 0.75));
        }
        // 「细节」只做门控，不放大总量：值越高越压掉平坦区的微弱噪声。
        // 默认 0 时 gate 恒为 1，与旧版逐像素一致。
        detail *= 1.0 - sd * (1.0 - smoothstep(0.003, 0.05, abs(detail)));
        // 「蒙版」高时只在强边缘锐化，平坦区域不把噪声一起放大。
        float edge = smoothstep(0.008, 0.075, abs(detailNear));
        detail *= mix(1.0, edge, sm);
        c += detail * shAmt * 1.8;
    }
    if (spatial > 0.5) {
        c = mix(c, nearAvg, (uNoiseReduction / 100.0) * 0.65);
        vec3 chroma = c - vec3(lumaOf(c));
        vec3 nearChroma = nearAvg - vec3(lumaOf(nearAvg));
        float cn = uColorNoise / 100.0;
        // 降噪细节：色差大的地方当成真实颜色细节保留下来，别一并糊掉。
        float cd = clamp(uColorNoiseDetail / 100.0, 0.0, 1.0);
        float keep = cd * smoothstep(0.02, 0.18, length(chroma - nearChroma));
        // 平滑度：提高邻域色度的占比。
        float cs = clamp(uColorNoiseSmooth / 100.0, 0.0, 1.0);
        float blend = cn * 0.8 * (1.0 - keep) * (1.0 + cs * 0.35);
        chroma = mix(chroma, nearChroma, clamp(blend, 0.0, 1.0));
        c = vec3(lumaOf(c)) + chroma;
    }

    // 1.5 相机原色校准（Lightroom 的「校准」面板），放在白平衡之前：
    // 它改的是输入色彩空间的三原色定义，不是给成品叠一层色。
    float calSum = abs(uCalRedHue) + abs(uCalRedSat)
                 + abs(uCalGreenHue) + abs(uCalGreenSat)
                 + abs(uCalBlueHue) + abs(uCalBlueSat);
    if (calSum > 0.001) c = applyCalibration(c);
    if (abs(uCalShadowTint) > 0.001) {
        // 阴影范围按原图亮度取，正值偏洋红、负值偏绿。
        // 方向与 Lightroom 对齐：Adobe 官方「色调」滑杆负值加绿、正值加洋红，
        // 「校准」面板的阴影色调是同一条绿↔洋红轴（旧版写反过，导入带
        // ShadowTint 的预设会渲染成相反的颜色）。
        float sw = 1.0 - smoothstep(0.05, 0.55, clamp(l0, 0.0, 1.0));
        float st = uCalShadowTint / 100.0 * 0.12 * sw;
        c += vec3(1.0, -0.55, 1.0) * st;
    }

    // 2. 白平衡
    float temp = uTemperature / 100.0;
    c.r += temp * 0.16;
    c.b -= temp * 0.16;
    float tint = uTint / 100.0;
    c.r += tint * 0.10;
    c.g -= tint * 0.10;
    c.b += tint * 0.04;

    // 3. 曝光 / 对比度
    c *= pow(2.0, uExposure);
    c = (c - 0.5) * (1.0 + uContrast / 100.0) + 0.5;

    // 4. 高光 / 阴影 / 白色色阶 / 黑色色阶
    float lum = clamp(lumaOf(c), 0.0, 1.0);
    float highlightMask = smoothstep(0.35, 0.90, lum);
    float shadowMask = 1.0 - smoothstep(0.05, 0.52, lum);
    float whiteMask = smoothstep(0.62, 1.0, lum);
    float blackMask = 1.0 - smoothstep(0.0, 0.38, lum);
    c *= 1.0 - (uHighlights / 100.0) * highlightMask * 0.95;
    c += (uShadows / 100.0) * shadowMask * 0.55;
    c += (uWhites / 100.0) * whiteMask * 0.35;
    c += (uBlacks / 100.0) * blackMask * 0.28;

    // 5. 去朦胧
    float dehaze = uDehaze / 100.0;
    if (abs(dehaze) > 0.001) {
        c = (c - 0.5) * (1.0 + dehaze * 0.28) + 0.5 - dehaze * 0.02;
        c = mix(vec3(lumaOf(c)), c, 1.0 + dehaze * 0.28);
    }
    c = clamp(c, 0.0, 1.0);

    // 6. 曲线查找表：第 0 行 RGB 总曲线，1/2/3 行 R/G/B 通道
    vec3 t = vec3(
        texture(uCurveLut, vec2(clamp(c.r, 0.002, 0.998), 0.125)).r,
        texture(uCurveLut, vec2(clamp(c.g, 0.002, 0.998), 0.125)).r,
        texture(uCurveLut, vec2(clamp(c.b, 0.002, 0.998), 0.125)).r
    );
    t.r = texture(uCurveLut, vec2(clamp(t.r, 0.002, 0.998), 0.375)).r;
    t.g = texture(uCurveLut, vec2(clamp(t.g, 0.002, 0.998), 0.625)).r;
    t.b = texture(uCurveLut, vec2(clamp(t.b, 0.002, 0.998), 0.875)).r;
    c = t;

    // 7. 自然饱和度 / 饱和度
    float mx = max(max(c.r, c.g), c.b);
    float mn = min(min(c.r, c.g), c.b);
    float sat0 = mx - mn;
    float gray = lumaOf(c);
    c = mix(vec3(gray), c, 1.0 + (uVibrance / 100.0) * (1.0 - sat0) * 0.95);
    c = mix(vec3(gray), c, 1.0 + uSaturation / 100.0);
    c = clamp(c, 0.0, 1.0);

    // 8. 混色（8 个色相带）
    c = applyBand(c, uHslRedH,     uHslRedS,     uHslRedL,       0.0);
    c = applyBand(c, uHslOrangeH,  uHslOrangeS,  uHslOrangeL,   30.0);
    c = applyBand(c, uHslYellowH,  uHslYellowS,  uHslYellowL,   60.0);
    c = applyBand(c, uHslGreenH,   uHslGreenS,   uHslGreenL,   120.0);
    c = applyBand(c, uHslAquaH,    uHslAquaS,    uHslAquaL,    180.0);
    c = applyBand(c, uHslBlueH,    uHslBlueS,    uHslBlueL,    225.0);
    c = applyBand(c, uHslPurpleH,  uHslPurpleS,  uHslPurpleL,  270.0);
    c = applyBand(c, uHslMagentaH, uHslMagentaS, uHslMagentaL, 315.0);

    // 9. 颜色分级（高光 / 阴影着色 + 平衡）
    float lum2 = clamp(lumaOf(c), 0.0, 1.0);
    vec3 hi = hsl2rgb(vec3(uGradeHueH / 360.0, 0.55, 0.55));
    vec3 sh = hsl2rgb(vec3(uGradeHueS / 360.0, 0.55, 0.45));
    float bal = uGradeBalance / 100.0;
    float hl = smoothstep(0.45, 0.95, lum2);
    float sl = 1.0 - smoothstep(0.05, 0.55, lum2);
    c = mix(c, mix(c, sh, 0.55),
            sl * (uGradeSatS / 100.0) * 0.7 * clamp(1.0 - bal * 0.6, 0.0, 1.0));
    c = mix(c, mix(c, hi, 0.55),
            hl * (uGradeSatH / 100.0) * 0.7 * clamp(1.0 + bal * 0.6, 0.0, 1.0));

    // 9b. 新版颜色分级：中间调着色 + 高光 / 阴影亮度。
    // 四个新量默认为 0，上面的旧版分级结果一字不变。
    if (uGradeSatM > 0.001) {
        float mw = 1.0 - smoothstep(0.0, 0.5, abs(lum2 - 0.5));
        vec3 md = hsl2rgb(vec3(uGradeHueM / 360.0, 0.55, 0.5));
        c = mix(c, mix(c, md, 0.5), mw * (uGradeSatM / 100.0) * 0.6);
    }
    c += vec3(uGradeLumH / 100.0 * 0.12 * hl);
    c += vec3(uGradeLumS / 100.0 * 0.12 * sl);

    // 10. 晕影 / 镜头暗角
    float r = length((uv - 0.5) * 2.0);
    float edge = mix(0.55, 1.25, uVignetteFeather / 100.0);
    float mask = smoothstep(edge * 0.30, edge, r);
    c *= 1.0 + (uVignette / 100.0) * mask * 0.85;
    c *= 1.0 + (uLensVignette / 100.0) * mask * 0.60;

    // 11. 颗粒
    if (uGrain > 0.5) {
        float gs = mix(0.7, 3.2, uGrainSize / 100.0);
        // 频率 50 是原有密度（系数恰好 1）；往 100 更细、往 0 更粗。
        gs *= pow(2.0, (50.0 - uGrainFrequency) / 50.0);
        float nz = hash(floor(FlutterFragCoord().xy / gs));
        c += (nz - 0.5) * (uGrain / 100.0) * 0.30;
    }

    // 12. 3D LUT（.cube 导入的滤镜），强度可与预设强度联动
    c = clamp(c, 0.0, 1.0);
    c = applyCubeLut(c);

    // 13. 局部蒙版：先算四个原始权重 → 按组合方式归组 → 再依次混色。
    //     「相加」是默认行为，与原来逐层叠加完全一致；「相减 / 相交」只修正
    //     前面那一组的权重，自己不调色。权重必须先全部算完再组合，否则
    //     后面那组会读到已被改过的颜色、布尔运算就不再是纯集合运算。
    //     画笔蒙版的权重来自 sampler 3；没有画笔时绑的是 1×1 全透明占位图，
    //     取样恒为 0，等价于「这个蒙版不存在」。
    vec2 buv = uBrushFlipY > 0.5 ? vec2(uv.x, 1.0 - uv.y) : uv;
    float brushW = texture(uBrush, buv).r;

    // 亮度范围判定用的是**原图**这一点的亮度（第 1 步的 l0），不是调过之后的颜色，
    // 这样推曝光 / 拉曲线都不会让蒙版的覆盖范围跟着漂。
    float maskLuma = clamp(l0, 0.0, 1.0);

    float w0 = maskWeight(uv, uMask0Mode, uMask0Invert, uMask0Strength,
                          uMask0Angle, uMask0Center, uMask0Size,
                          uMask0Feather, uMask0Aspect, brushW, srcRgb, maskLuma,
                          uMask0LumMin, uMask0LumMax, uMask0LumFeather,
                          uMask0HueLo, uMask0HueHi, uMask0HueFeather,
                          uMask0SatMin);
    float w1 = maskWeight(uv, uMask1Mode, uMask1Invert, uMask1Strength,
                          uMask1Angle, uMask1Center, uMask1Size,
                          uMask1Feather, uMask1Aspect, brushW, srcRgb, maskLuma,
                          uMask1LumMin, uMask1LumMax, uMask1LumFeather,
                          uMask1HueLo, uMask1HueHi, uMask1HueFeather,
                          uMask1SatMin);
    float w2 = maskWeight(uv, uMask2Mode, uMask2Invert, uMask2Strength,
                          uMask2Angle, uMask2Center, uMask2Size,
                          uMask2Feather, uMask2Aspect, brushW, srcRgb, maskLuma,
                          uMask2LumMin, uMask2LumMax, uMask2LumFeather,
                          uMask2HueLo, uMask2HueHi, uMask2HueFeather,
                          uMask2SatMin);
    float w3 = maskWeight(uv, uMask3Mode, uMask3Invert, uMask3Strength,
                          uMask3Angle, uMask3Center, uMask3Size,
                          uMask3Feather, uMask3Aspect, brushW, srcRgb, maskLuma,
                          uMask3LumMin, uMask3LumMax, uMask3LumFeather,
                          uMask3HueLo, uMask3HueHi, uMask3HueFeather,
                          uMask3SatMin);
    // 组合前的原始权重留一份：蒙版叠加预览要显示「这个蒙版本身盖住哪里」，
    // 而不是「组合运算之后还剩多少」——相减型蒙版被扣光后会显示成全空，
    // 看着像「点了没反应」。
    float p0 = w0;
    float p1 = w1;
    float p2 = w2;
    float p3 = w3;
    combineMaskWeights(w0, w1, w2, w3,
                       uMask1Combine, uMask2Combine, uMask3Combine);

    c = applyMask(c, w0, uMask0Temperature, uMask0Tint, uMask0Exposure,
                  uMask0Contrast, uMask0Highlights, uMask0Shadows,
                  uMask0Saturation, uMask0Clarity, detailFar);
    c = applyMask(c, w1, uMask1Temperature, uMask1Tint, uMask1Exposure,
                  uMask1Contrast, uMask1Highlights, uMask1Shadows,
                  uMask1Saturation, uMask1Clarity, detailFar);
    c = applyMask(c, w2, uMask2Temperature, uMask2Tint, uMask2Exposure,
                  uMask2Contrast, uMask2Highlights, uMask2Shadows,
                  uMask2Saturation, uMask2Clarity, detailFar);
    c = applyMask(c, w3, uMask3Temperature, uMask3Tint, uMask3Exposure,
                  uMask3Contrast, uMask3Highlights, uMask3Shadows,
                  uMask3Saturation, uMask3Clarity, detailFar);

    // 14. 蒙版叠加预览：把选中蒙版的覆盖范围染一层半透明色。
    //     用组合前的原始权重，并且**在局部调整之后**混色——这样染色不会
    //     冲淡用户刚推出来的效果，关掉叠加就原样恢复。
    if (uMaskPeek > 0.5) {
        float pw = 0.0;
        if (uMaskPeek < 1.5)      pw = p0;
        else if (uMaskPeek < 2.5) pw = p1;
        else if (uMaskPeek < 3.5) pw = p2;
        else                      pw = p3;
        c = mix(c, vec3(uMaskPeekR, uMaskPeekG, uMaskPeekB),
                clamp(pw, 0.0, 1.0) * 0.55);
    }

    fragColor = vec4(clamp(c, 0.0, 1.0), 1.0);
}
