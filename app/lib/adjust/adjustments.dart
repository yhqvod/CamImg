import 'adjust_schema.dart';

/// 非破坏性调整参数集合。
///
/// 内部只保存「偏离默认值」的键值，因此序列化体积小、比较快、一键还原可靠。
/// 所有参数由 [AdjustSchema] 统一定义，新增参数无需改本类。
class Adjustments {
  final Map<String, double> _values;

  const Adjustments([this._values = const {}]);

  static const zero = Adjustments();

  double get(String key) =>
      _values[key] ?? AdjustSchema.byKey[key]?.def ?? 0;

  double operator [](String key) => get(key);

  /// 全部「偏离默认值」的键值，**含 schema 之外的分侧键**。
  ///
  /// 面板上「左眼 / 右眼」写的是 `bigEyes.L` / `bigEyes.R`，它们不在
  /// [AdjustSchema] 里；凡是「遍历 schema 再搬运」的地方（[manualFrom]、
  /// [fromJson]）都会把它们静默扔掉。要拿全量必须走这个出口。
  Map<String, double> get raw => Map.unmodifiable(_values);

  /// schema 之外的键（分侧键）排序后的「键=值」摘要。
  ///
  /// [==] 与 [hashCode] 要把它算进去，否则只改单侧时两份调整判等为相同，
  /// `AdjustPainter.shouldRepaint` 直接跳过重绘——滑杆在动、画面不动。
  List<String> get _extraKeys {
    final keys = _values.keys
        .where((k) => !AdjustSchema.byKey.containsKey(k))
        .toList()
      ..sort();
    return [for (final k in keys) '$k=${_values[k]}'];
  }

  /// `bigEyes.L` 这种「已知参数 + 侧别后缀」的键。
  static bool isSideKey(String key) {
    if (key.length < 3) return false;
    if (!key.endsWith('.L') && !key.endsWith('.R')) return false;
    return AdjustSchema.byKey.containsKey(key.substring(0, key.length - 2));
  }

  bool get isDefault =>
      AdjustSchema.params.every((p) => get(p.key) == p.def) &&
      !_values.keys.any((k) => !AdjustSchema.byKey.containsKey(k));

  /// 返回设置了单个参数的新实例（写入默认值时自动移除该键）。
  Adjustments withValue(String key, double value) {
    final next = Map<String, double>.from(_values);
    final def = AdjustSchema.byKey[key]?.def ?? 0;
    if ((value - def).abs() < 0.0001) {
      next.remove(key);
    } else {
      next[key] = value;
    }
    return Adjustments(next);
  }

  Adjustments withValues(Map<String, double> values) {
    var result = this;
    values.forEach((k, v) => result = result.withValue(k, v));
    return result;
  }

  /// 重置某个分组。
  Adjustments resetGroup(AdjustGroup group) {
    final next = Map<String, double>.from(_values);
    for (final p in AdjustSchema.of(group)) {
      // 分侧覆盖必须一起清：只删 `bigEyes` 时 `bigEyes.R` 还留着，
      // 「重置」按下去画面还是歪的，用户只会以为按钮坏了。
      next.remove(p.key);
      next.remove('${p.key}.L');
      next.remove('${p.key}.R');
    }
    return Adjustments(next);
  }

  /// 把预设按强度叠加到当前调整上（预设只贡献相对默认值的增量）。
  Adjustments blend(Adjustments preset, double strength) {
    if (strength <= 0 || preset.isDefault) return this;
    var result = this;
    for (final p in AdjustSchema.params) {
      final delta = preset.get(p.key) - p.def;
      if (delta.abs() < 0.0001) continue;
      result = result.withValue(p.key, result.get(p.key) + delta * strength);
    }
    return result;
  }

  /// [blend] 的逆运算：面板显示与拖动都在「有效值」空间，用户拖到的
  /// 有效值要换算回手动值写进文档，叠加后才恰好落在拖到的位置上
  /// （Lightroom 套用预设后滑杆停在预设值、拖动即从该位置继续）。
  ///
  /// 手动值 = 有效值 - 预设增量 × 强度。强度 ≤ 0 时叠加层不生效，
  /// 有效值就是手动值，原样返回。
  ///
  /// **每个参数都要写**，不能只写预装有贡献的：用户拖一个预设没碰过的
  /// 滑杆（比如自然饱和度）时，增量是 0，跳过就等于把这次拖动丢了。
  Adjustments manualFrom(
      Adjustments effective, Adjustments preset, double strength) {
    if (strength <= 0) return effective;
    var result = this;
    // 分侧键**以 effective 为准**，两个方向都要处理：
    //
    // - effective 里有、`this` 里没有 → 搬过来（拖单侧滑杆）；
    // - `this` 里有、effective 里没有 → 删掉（重置 / 清零）。
    //
    // 只做前者的话「重置」清不掉已经存在的 `.R`：flattenKeys 明明删了它，
    // 但 `result` 是从 `this` 出发的，那颗单侧值原地不动，画面还是歪的。
    for (final k in _values.keys.toList()) {
      if (AdjustSchema.byKey.containsKey(k)) continue;
      if (!effective._values.containsKey(k)) result = result.withValue(k, 0);
    }
    for (final e in effective.raw.entries) {
      if (!AdjustSchema.byKey.containsKey(e.key)) {
        result = result.withValue(e.key, e.value);
      }
    }
    for (final p in AdjustSchema.params) {
      final delta = preset.get(p.key) - p.def;
      result = result.withValue(p.key, effective.get(p.key) - delta * strength);
    }
    return result;
  }

  /// 把某个分组的「有效值」抹回默认：重置本模块、眼睛关掉该面板时用。
  /// 只改分组内的参数，手动值 = 默认 - 预设增量 × 强度，叠加后恰好
  /// 回到默认——否则套着预设按「重置」会把预设的贡献留下。
  Adjustments flattenGroup(
      Adjustments preset, double strength, AdjustGroup group) {
    var result = this;
    for (final p in AdjustSchema.of(group)) {
      final delta = preset.get(p.key) - p.def;
      result = result.withValue(p.key, p.def - delta * strength);
      result = result.withValue('${p.key}.L', 0);
      result = result.withValue('${p.key}.R', 0);
    }
    return result;
  }

  /// [flattenGroup] 的按参数版：只清指定的几个 key。
  ///
  /// 面板标题实时写着「面部 · 眼睛 · 4 项」，重置就该只清这 4 项。
  /// 用整组去清会把同一组里别的二级分类（刚调好的鼻唇）一起清掉——
  /// 「重置过头」比「按了没反应」更难被发现。
  Adjustments flattenKeys(
      Adjustments preset, double strength, Iterable<String> keys) {
    var result = this;
    for (final key in keys) {
      final def = AdjustSchema.byKey[key]?.def;
      if (def == null) continue;
      final delta = preset.get(key) - def;
      result = result.withValue(key, def - delta * strength);
      // 同上：单侧的覆盖不清掉，「重置本项」就只是把基础值抹了。
      result = result.withValue('$key.L', 0);
      result = result.withValue('$key.R', 0);
    }
    return result;
  }

  /// 统计有改动的参数，用于历史记录摘要。
  List<String> changedLabels() => AdjustSchema.params
      .where((p) => (get(p.key) - p.def).abs() >= 0.0001)
      .map((p) => p.label)
      .toList();

  Map<String, double> toJson() => Map<String, double>.from(_values);

  factory Adjustments.fromJson(dynamic json) {
    if (json is! Map) return zero;
    final values = <String, double>{};
    json.forEach((key, value) {
      if (value is! num) return;
      final k = key as String;
      // 分侧键要一起读回来。只认 schema 键的话，存盘再打开时「右眼单独
      // 放大」就没了——而 JSON 里明明写着它。
      if (AdjustSchema.byKey.containsKey(k) || isSideKey(k)) {
        values[k] = value.toDouble();
      }
    });
    return Adjustments(values);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! Adjustments) return false;
    for (final p in AdjustSchema.params) {
      if (get(p.key) != other.get(p.key)) return false;
    }
    final a = _extraKeys;
    final b = other._extraKeys;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAll(AdjustSchema.params.map((p) => get(p.key))),
        Object.hashAll(_extraKeys),
      );

  @override
  String toString() => 'Adjustments(${changedLabels().join(", ")})';
}
