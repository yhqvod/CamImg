import '../raw/exif_reader.dart';

/// 模板文字里的变量替换。
///
/// 变量写成 `{make}` `{aperture}` 这样，渲染前一次性替换。这里只做纯字符串
/// 处理，不碰 Canvas，方便单测。
///
/// 两个容易做糙、但一眼能看出来的点：
/// 1. **缺失变量要整段塌缩分隔符**——`SONY ·  · f/2.8` 必须变成
///    `SONY · f/2.8`，不能留一串 `· ·`；
/// 2. 快门要按摄影习惯格式化（`1/250s` / `2s`），不能直接打印 0.004。
class FrameVars {
  final Map<String, String> values;

  const FrameVars(this.values);

  static const empty = FrameVars({});

  String operator [](String key) => values[key] ?? '';

  /// 摘掉若干变量后的新表。
  ///
  /// 弹层里「机身 / 镜头 / 参数 / 日期」这些勾选项关掉时走这里：值变空串，
  /// 排版层的 `collapseSeparators` 会把多出来的 `·` 一起吃掉，画面上就是
  /// 干净地少一段，而不是留一个空档。
  FrameVars without(Iterable<String> keys) {
    if (keys.isEmpty) return this;
    final next = Map<String, String>.from(values);
    for (final key in keys) {
      next[key] = '';
    }
    return FrameVars(next);
  }

  /// 模板里能用的全部变量名（编辑器插入按钮用）。
  static const List<String> keys = [
    'make',
    'model',
    'brandMark',
    'lens',
    'focal',
    'aperture',
    'shutter',
    'iso',
    'date',
    'time',
    'filename',
    'author',
    'copyright',
    'custom',
  ];

  /// 从 EXIF 与导出面板的信息拼出变量表。
  ///
  /// [exif] 可能为 null（截图、社交平台存下来的图，根本没有 EXIF），
  /// 这时只有文件名与作者/版权可用，文字会塌缩成只剩下的那几段。
  factory FrameVars.fromExif(
    ExifData? exif, {
    String fileName = '',
    String author = '',
    String copyright = '',
    String custom = '',
  }) {
    final dateTime = _parseDate(exif?.dateTimeOriginal);
    final focal = exif?.focal35 ?? exif?.focalLength?.round();
    return FrameVars({
      'make': (exif?.make ?? '').trim(),
      'model': (exif?.model ?? '').trim(),
      'brandMark': brandMarkFor(exif?.make, model: exif?.model),
      'lens': (exif?.lens ?? '').trim(),
      'focal': focal == null || focal <= 0 ? '' : '${focal}mm',
      'aperture': _aperture(exif?.fNumber),
      'shutter': _shutter(exif?.exposureTime),
      'iso': exif?.iso == null ? '' : 'ISO ${exif!.iso}',
      'date': dateTime == null ? '' : _dateLabel(dateTime),
      'time': dateTime == null ? '' : _timeLabel(dateTime),
      'filename': _stem(fileName),
      'author': author.trim(),
      'copyright': copyright.trim(),
      'custom': custom.trim(),
    });
  }

  /// 把模板文字里的 `{变量}` 换成实际值。
  ///
  /// 未知的 `{xxx}` 原样保留：用户手写的花括号不该被静默吃掉，
  /// 显示出来才知道自己拼错了。
  String resolve(String template) {
    if (template.isEmpty) return '';
    final out = StringBuffer();
    var i = 0;
    while (i < template.length) {
      final open = template.indexOf('{', i);
      if (open < 0) {
        out.write(template.substring(i));
        break;
      }
      final close = template.indexOf('}', open + 1);
      if (close < 0) {
        out.write(template.substring(i));
        break;
      }
      out.write(template.substring(i, open));
      final key = template.substring(open + 1, close).trim();
      if (values.containsKey(key)) {
        out.write(values[key]);
      } else {
        out.write(template.substring(open, close + 1));
      }
      i = close + 1;
    }
    return collapseSeparators(out.toString());
  }

  static final _sep = RegExp(r'\s*[·•|｜]\s*|\s{2,}');

  /// 塌缩多余分隔符与空白。
  ///
  /// `'SONY ·  · f/2.8'` → `'SONY · f/2.8'`；`' ·  '` → `''`。
  static String collapseSeparators(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (!_sep.hasMatch(trimmed)) return trimmed;
    final parts = trimmed.split(_sep).map((s) => s.trim()).toList();
    // 全是分隔符（例如只有 '·'）时返回空串，别留下一行噪声。
    if (parts.every((s) => s.isEmpty)) return '';
    return parts.where((s) => s.isNotEmpty).join(' · ');
  }

  static String _aperture(double? f) {
    if (f == null || f <= 0) return '';
    final s = f == f.roundToDouble()
        ? f.toStringAsFixed(0)
        : f.toStringAsFixed(1);
    return 'f/$s';
  }

  /// 快门按摄影习惯写：>=1s 用 `2s`，更短用 `1/250s`。
  static String _shutter(double? t) {
    if (t == null || t <= 0) return '';
    if (t >= 1) {
      final s = t == t.roundToDouble()
          ? t.toStringAsFixed(0)
          : t.toStringAsFixed(1);
      return '${s}s';
    }
    final denom = (1 / t).round();
    return '1/${denom}s';
  }

  static DateTime? _parseDate(String? raw) {
    final s = raw?.trim();
    if (s == null || s.isEmpty) return null;
    final m = RegExp(r'^(\d{4})[:\-](\d{2})[:\-](\d{2})[ T](\d{2}):(\d{2}):(\d{2})')
        .firstMatch(s);
    if (m != null) {
      return DateTime(
        int.parse(m.group(1)!),
        int.parse(m.group(2)!),
        int.parse(m.group(3)!),
        int.parse(m.group(4)!),
        int.parse(m.group(5)!),
        int.parse(m.group(6)!),
      );
    }
    return DateTime.tryParse(s);
  }

  static String _dateLabel(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}.${two(t.month)}.${two(t.day)}';
  }

  static String _timeLabel(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}';
  }

  static String _stem(String fileName) {
    final name = fileName.split(RegExp(r'[/\\]')).last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }
}

/// 相机 / 手机品牌 → 规范字标。
///
/// 用字标而不是官方图形 logo：零依赖、任意缩放不糊、可着色，也不涉及
/// 商标随软件分发的问题（图形档见需求文档 §2.4）。
const Map<String, String> kBrandMarks = {
  'sony': 'SONY',
  'canon': 'Canon',
  'nikon': 'NIKON',
  'fujifilm': 'FUJIFILM',
  'fuji': 'FUJIFILM',
  'leica': 'LEICA',
  'panasonic': 'LUMIX',
  'lumix': 'LUMIX',
  'olympus': 'OM SYSTEM',
  'om digital': 'OM SYSTEM',
  'hasselblad': 'HASSELBLAD',
  'apple': 'Apple',
  'huawei': 'HUAWEI',
  'xiaomi': 'XIAOMI',
  'redmi': 'Redmi',
  'vivo': 'vivo',
  'oppo': 'OPPO',
  'oneplus': 'OnePlus',
  'samsung': 'SAMSUNG',
  'google': 'Google',
  'dji': 'DJI',
  'ricoh': 'RICOH',
  'pentax': 'PENTAX',
  'sigma': 'SIGMA',
  'gopro': 'GoPro',
  'insta360': 'Insta360',
};

/// 型号前缀 → 品牌（Make 缺失时兜底，例如只写了 `iPhone 15 Pro`）。
const Map<String, String> kModelPrefixMarks = {
  'iphone': 'Apple',
  'ipad': 'Apple',
  'pixel': 'Google',
  'redmi': 'Redmi',
  'mi ': 'XIAOMI',
  'sm-': 'SAMSUNG',
  'v2': 'vivo',
};

/// 按 EXIF Make 找规范字标。找不到就把 Make 压成大写短名。
///
/// [model] 只在没有品牌映射时用来兜底（有些图 Make 是空的，型号却写着
/// `iPhone 15 Pro`）。
String brandMarkFor(String? make, {String? model}) {
  final m = (make ?? '').trim().toLowerCase();
  if (m.isNotEmpty) {
    // 先精确匹配，再按包含关系匹配（`SONY ILCE-7M4` 这种写法的 Make 也有）。
    final exact = kBrandMarks[m];
    if (exact != null) return exact;
    for (final e in kBrandMarks.entries) {
      if (m.contains(e.key)) return e.value;
    }
    // 未知品牌：取第一个词大写，别整段糊上去。
    final first = m.split(RegExp(r'[\s/]+')).first;
    if (first.isNotEmpty) return first.toUpperCase();
  }
  final mod = (model ?? '').trim();
  if (mod.isNotEmpty) {
    final lower = mod.toLowerCase();
    for (final e in kBrandMarks.entries) {
      if (lower.startsWith(e.key)) return e.value;
    }
    // 型号看起来跟品牌名没关系的情况（Make 缺失时全靠这一列兜底）。
    for (final e in kModelPrefixMarks.entries) {
      if (lower.startsWith(e.key)) return e.value;
    }
  }
  return '';
}
