/// 一次显影的全部参数值，以及「怎么把它们变成引擎能吃的 delta」。
///
/// 这里刻意保留了两条上游的接线规则，因为少了它们画面就不对：
/// 1. 每支胶片有自己的颗粒系数，`grain_amount = 用户强度 × 该系数`；
/// 2. 黑白从胶片到相纸要一路特殊化——分色层颗粒关掉、HDR 关掉、相纸的内
///    性补偿 c/m/y 顶上去，否则黑白会印出偏色。
library;

import 'film_catalog.dart';
import 'film_params.dart';

/// 不可变的参数快照：改一个值产生一个新对象，便于 undo 与比对。
class FilmSettings {
  FilmSettings({
    required this.values,
    this.filmStock = 'kodak_portra_400',
    this.printStock = 'kodak_portra_endura',
  });

  /// 字段名 → 值。
  final Map<String, Object?> values;

  final String filmStock;
  final String printStock;

  /// 从 schema 的默认值建一份。引擎的 schema 里 `default` 就是它自己的默认
  /// 值，所以这里不是"我猜的默认值"。
  factory FilmSettings.fromSchema(List<FilmParamField> schema) {
    final map = <String, Object?>{};
    for (final f in schema) {
      if (f.defaultValue != null) map[f.name] = f.defaultValue;
    }
    return FilmSettings(
      values: map,
      filmStock: '${map['film_stock'] ?? 'kodak_portra_400'}',
      printStock: '${map['print_stock'] ?? 'kodak_portra_endura'}',
    );
  }

  Object? operator [](String name) => values[name];

  double number(String name, [double fallback = 0]) {
    final v = values[name];
    if (v is num) return v.toDouble();
    return fallback;
  }

  bool flag(String name, [bool fallback = false]) {
    final v = values[name];
    return v is bool ? v : fallback;
  }

  String text(String name, [String fallback = '']) {
    final v = values[name];
    return v is String ? v : fallback;
  }

  FilmSettings withValue(String name, Object? value) => FilmSettings(
    values: {...values, name: value},
    filmStock: name == 'film_stock' ? '$value' : filmStock,
    printStock: name == 'print_stock' ? '$value' : printStock,
  );

  FilmSettings withValues(Map<String, Object?> delta) {
    final next = {...values, ...delta};
    return FilmSettings(
      values: next,
      filmStock: '${next['film_stock'] ?? filmStock}',
      printStock: '${next['print_stock'] ?? printStock}',
    );
  }

  /// 换一支胶片：同时把相纸调整到能印它的那种。
  ///
  /// 反转片不需要相纸，`print_stock` 保持原样（引擎在 `scan_film`/正片时
  /// 不读它），这样切回复负片时用户上次选的相纸还在。
  FilmSettings withFilm(String film, FilmCatalog catalog) {
    final next = {...values, 'film_stock': film};
    if (!catalog.isSlide(film)) {
      next['print_stock'] = catalog.paperFor(
        film,
        kept: '${values['print_stock'] ?? printStock}',
      );
    }
    return FilmSettings(
      values: next,
      filmStock: film,
      printStock: '${next['print_stock'] ?? printStock}',
    );
  }

  FilmSettings withPrint(String print, FilmCatalog catalog) {
    final next = {...values, 'print_stock': print};
    // 选了黑白相纸就必须配黑白胶片，反过来也一样：不能印的组合不该被记下来。
    if (!catalog.canPrint(filmStock, print)) {
      final mono = catalog.stock(print)?.monochrome == true;
      final replacement = catalog.films.firstWhere(
        (f) => f.monochrome == mono,
        orElse: () => catalog.films.first,
      );
      next['film_stock'] = replacement.id;
    }
    return FilmSettings(
      values: next,
      filmStock: '${next['film_stock'] ?? filmStock}',
      printStock: print,
    );
  }

  /// 下发给引擎的 delta。
  ///
  /// 灰度系数与黑白补偿都是**推导出来的**，不写进 [values]，这样用户拖颗粒
  /// 滑杆拖的是 0..2 的"强度"，而不是每支胶片各不相同的一个绝对值。
  Map<String, Object?> wire(FilmCatalog catalog) {
    final out = <String, Object?>{...values};
    out['film_stock'] = filmStock;
    out['print_stock'] = printStock;

    final film = catalog.stock(filmStock);
    if (film != null && film.monochrome) {
      out['grain_sublayers_active'] = false;
    }
    final own = film?.grain;
    if (own != null) {
      final strength = number('grain_amount', 1);
      out['grain_amount'] = (strength * own).clamp(0.0, 2.0);
    }

    final paper = catalog.stock(printStock);
    if (paper != null && paper.monochrome) {
      out['extended_dynamic_range'] = false;
      final pack = paper.neutralPack;
      if (film != null && film.monochrome && pack != null && pack.length == 3) {
        out['c_filter_neutral'] = pack[0];
        out['m_filter_neutral'] = pack[1];
        out['y_filter_neutral'] = pack[2];
      }
    }
    return out;
  }
}
