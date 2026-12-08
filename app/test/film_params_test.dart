import 'dart:convert';
import 'dart:io';

import 'package:camimg/film/film_catalog.dart';
import 'package:camimg/film/film_params.dart';
import 'package:camimg/film/film_settings.dart';
import 'package:flutter_test/flutter_test.dart';

/// 参数层与目录层的守门测试。
///
/// 判据刻意"能变红"：摘掉任何一条中文名、把某个参数分错栏、把黑白接线规则
/// 删掉，这里都必须失败。夹具 `test/fixtures/spk_params_schema.json` 是从
/// 引擎 `core/params.cpp` 的 `kFields` 表导出的 139 项，和运行时
/// `spk_params_schema` 同源。
void main() {
  late List<Map<String, Object?>> fixture;
  late List<FilmParamField> schema;

  setUpAll(() {
    final raw = jsonDecode(
      File('test/fixtures/spk_params_schema.json').readAsStringSync(),
    );
    fixture = [
      for (final e in (raw as Map)['fields'] as List)
        (e as Map).cast<String, Object?>(),
    ];
    schema = [
      for (final e in fixture) FilmParamField.fromJson(e),
    ];
  });

  group('schema 解析', () {
    test('字段数与类型分布与引擎一致', () {
      expect(schema.length, 139);
      expect(schema.where((f) => f.type == FilmFieldType.text).length, 29);
      expect(schema.where((f) => f.type == FilmFieldType.boolean).length, 27);
      expect(schema.where((f) => f.type == FilmFieldType.integer).length, 9);
      expect(schema.where((f) => f.layer == 'shoot').length, 107);
    });

    test('数值字段的范围被读进来，且 lo < hi', () {
      final range = schema.where((f) => f.lo != null).toList();
      expect(range.length, greaterThan(60));
      for (final f in range) {
        expect(f.hi! > f.lo!, isTrue, reason: '${f.name} 范围反了');
      }
    });

    test('极端宽的整数范围不做滑杆（种子、行数）', () {
      final seed = schema.firstWhere((f) => f.name == 'overscan_camera_seed');
      expect(seed.isSlider, isFalse, reason: '0..2^31 拖不出来，应改用输入框');
      final exposure = schema.firstWhere(
        (f) => f.name == 'exposure_compensation_ev',
      );
      expect(exposure.isSlider, isTrue);
    });

    test('空 schema 不抛异常', () {
      expect(parseSchema('{}'), isEmpty);
      expect(parseSchema('not json'), isEmpty);
    });
  });

  group('中文名与分组', () {
    test('139 个参数一个不漏都有中文名（不能回落到英文代号）', () {
      final missing = missingLabels(schema.map((f) => f.name));
      expect(missing, isEmpty, reason: '这些参数界面上会露出英文代号：$missing');
    });

    test('中文名两两不同，避免两个滑杆同名', () {
      final seen = <String, String>{};
      for (final f in schema) {
        final label = labelOf(f.name);
        expect(
          seen.containsKey(label),
          isFalse,
          reason: '「$label」同时出现在 ${seen[label]} 与 ${f.name}',
        );
        seen[label] = f.name;
      }
    });

    test('六栏都有内容，且没有哪一栏吞掉一半参数', () {
      for (final panel in FilmPanel.values) {
        final count = schema.where((f) => f.panel == panel).length;
        expect(count, greaterThan(0), reason: '${panel.label} 栏是空的');
        expect(count, lessThan(80), reason: '${panel.label} 栏吞了 $count 项');
      }
    });

    test('关键参数落在该落的那一栏', () {
      const expected = {
        'exposure_compensation_ev': FilmPanel.film,
        'grain_amount': FilmPanel.film,
        'halation_amount': FilmPanel.film,
        'diffusion_filter_strength': FilmPanel.film,
        'geometry_crop_x': FilmPanel.frame,
        'film_format_mm': FilmPanel.frame,
        'print_exposure': FilmPanel.print,
        'm_filter_shift': FilmPanel.print,
        'contrast_mask_core': FilmPanel.print,
        'scene_latitude_highlight_room': FilmPanel.scene,
        'scene_curve': FilmPanel.scene,
        'overscan_format': FilmPanel.effects,
        'date_imprint_size': FilmPanel.effects,
        'output_color_space': FilmPanel.image,
        'preview_long_edge': FilmPanel.image,
      };
      expected.forEach((name, panel) {
        final field = schema.firstWhere(
          (f) => f.name == name,
          orElse: () => throw StateError('夹具里没有 $name'),
        );
        expect(field.panel, panel, reason: '$name 分到了 ${field.panel.label}');
      });
    });

    test('子参数依赖的父参数都是真实字段，且父能表达「关」', () {
      final byName = {for (final f in schema) f.name: f};
      for (final parent in dependencyParents) {
        final field = byName[parent];
        expect(field, isNotNull, reason: '依赖表里的父参数 $parent 不存在');
        // 开关是常态；`leak_kind` 这类"空串 = 不指定"的文本枚举也算能表达关。
        expect(
          field!.type == FilmFieldType.boolean ||
              field.type == FilmFieldType.text,
          isTrue,
          reason: '$parent 是数值字段，撑不起「置灰」这层语义',
        );
      }
      for (final child in dependencyChildren) {
        expect(byName.containsKey(child), isTrue, reason: '依赖表里的 $child 不存在');
      }
    });

    test('封闭取值表里的选项值都不是空壳', () {
      for (final name in schema.map((f) => f.name)) {
        for (final option in optionsOf(name)) {
          expect(option.label.trim(), isNotEmpty, reason: '$name 有一个空标签');
        }
      }
    });
  });

  group('片门裁切', () {
    test('画幅比画面更宽时收上下，且居中', () {
      // 方形画面裁到 3:2 的 135 片门。
      final crop = cropToAspect(1.0, gateAspect('135')!);
      expect(crop.w, 1.0);
      expect(crop.h, closeTo(1 / 1.4918, 0.001));
      expect(crop.y, closeTo((1 - crop.h) / 2, 1e-9));
      expect(crop.x, 0.0);
      // 裁完的比例必须真的等于片门比例（这才是引擎校验的那一条）。
      expect((crop.w * 1.0) / (crop.h * 1.0), closeTo(gateAspect('135')!, 1e-6));
    });

    test('画面比画幅更宽时收两侧', () {
      // 2.39:1 的宽画幅裁到 6×6 的正方片门。
      final crop = cropToAspect(2.39, gateAspect('120_6x6')!);
      expect(crop.h, 1.0);
      expect(crop.w, closeTo(1 / 2.39, 1e-6));
      expect(crop.x, closeTo((1 - crop.w) / 2, 1e-9));
      expect(crop.y, 0.0);
    });

    test('已经符合片门比例时裁切框是整幅', () {
      final crop = cropToAspect(1.5, 1.5);
      expect(crop.w, 1.0);
      expect(crop.h, 1.0);
      expect(crop.x, 0.0);
      expect(crop.y, 0.0);
    });

    test('退化输入不产出越界裁切框', () {
      for (final pair in [(0.0, 1.5), (1.5, 0.0), (double.nan, 1.5)]) {
        final crop = cropToAspect(pair.$1, pair.$2);
        expect(crop.w, 1.0);
        expect(crop.h, 1.0);
      }
    });

    test('16 个画幅都有片门尺寸，比例都是长边比短边（≥1）', () {
      for (final f in kOverscanFormats) {
        final gate = kFormatGates[f.value];
        expect(gate, isNotNull, reason: '${f.value} 缺片门尺寸，开片边会直接报错');
        final aspect = gateAspect(f.value)!;
        expect(aspect, greaterThanOrEqualTo(1.0), reason: '${f.value} 比例 < 1');
      }
    });

    test('每个画幅的比例与引擎 kFormats 的跨片/沿片尺寸对得上', () {
      // 抄自引擎 main/engine/src/pipeline/overscan.cpp: kFormats，
      // 三项依次是 film_w / across（跨片）/ along（沿片），单位 mm。
      //
      // 为什么要抄一遍：只断言「比例 ≥ 1」的话，把 6×7 的沿片 69.5 抄成 56、
      // 或者把 135 的 24.3 与 36.25 写反，测试照样全绿——而画面会静默按
      // 错误比例裁切，片边画出来是错的画幅。上一轮就是靠肉眼看截图，
      // 把「已经对了」误判成「没生效」。
      const engine = <String, (double, double, double)>{
        '135': (35.0, 24.3, 36.25),
        '135_half': (35.0, 24.0, 18.0),
        '120_645': (61.0, 56.0, 41.5),
        '120_6x6': (61.0, 56.0, 56.0),
        '120_6x7': (61.0, 56.0, 69.5),
        '120_6x8': (61.0, 56.0, 76.0),
        '120_6x9': (61.0, 56.0, 84.0),
        '135_xpan': (35.0, 24.0, 65.0),
        '120_6x12': (61.0, 56.0, 112.0),
        '120_6x17': (61.0, 56.0, 168.0),
        '135_sprocket': (35.0, 36.0, 72.0),
        '8_super': (7.976, 5.79, 4.01),
        '16_super': (15.95, 12.35, 7.50),
        '35_4perf': (35.0, 24.89, 18.67),
        '65_5perf': (64.97, 52.63, 23.01),
        '65_15perf': (64.97, 52.63, 70.41),
      };
      expect(engine.length, kOverscanFormats.length, reason: '画幅数量对不上');
      for (final entry in engine.entries) {
        final (_, across, along) = entry.value;
        final expected = across > along ? across / along : along / across;
        expect(
          gateAspect(entry.key),
          closeTo(expected, 1e-9),
          reason: '${entry.key} 的片门比例与引擎不符',
        );
        final gate = kFormatGates[entry.key]!;
        final long = across > along ? across : along;
        final short = across > along ? along : across;
        expect(gate.long, closeTo(long, 1e-9), reason: '${entry.key} 长边抄错');
        expect(gate.short, closeTo(short, 1e-9), reason: '${entry.key} 短边抄错');
      }
    });
  });

  group('日期后背在各画幅上的落法', () {
    test('135 与 135 半格由「日期位置」决定', () {
      expect(dateImprintSupport('135'), DateImprintSupport.placement);
      expect(dateImprintSupport('135_half'), DateImprintSupport.placement);
    });

    test('120 的 645 到 6x9 只印在画面旁', () {
      for (final f in ['120_645', '120_6x6', '120_6x7', '120_6x8', '120_6x9']) {
        expect(
          dateImprintSupport(f),
          DateImprintSupport.marginOnly,
          reason: '$f 应当走中画幅后背的帧旁印法',
        );
      }
    });

    test('全景与其他片型没有日期后背：开了也不会变', () {
      // 引擎 `if (!is135 && !is120) return;`，其中 is120 不含 6x12 / 6x17。
      // 这条要是漏了，用户在这两个画幅上打开日期后背会看不到任何反应。
      for (final f in [
        '120_6x12',
        '120_6x17',
        '135_xpan',
        '135_sprocket',
        '8_super',
        '16_super',
        '35_4perf',
        '65_5perf',
        '65_15perf',
      ]) {
        expect(
          dateImprintSupport(f),
          DateImprintSupport.none,
          reason: '$f 不该有日期后背',
        );
      }
    });

    test('16 个画幅都被归了类，没有漏网的', () {
      for (final f in kOverscanFormats) {
        expect(
          () => dateImprintSupport(f.value),
          returnsNormally,
          reason: '${f.value} 未归类',
        );
      }
    });
  });

  group('片边画幅表', () {
    test('16 个画幅，代号唯一', () {
      expect(kOverscanFormats.length, 16);
      final ids = kOverscanFormats.map((o) => o.value).toSet();
      expect(ids.length, 16);
    });

    test('画幅代号与引擎的 kFormats 一致', () {
      // 引擎 overscan.cpp: kFormatNames
      const fromEngine = [
        '135',
        '135_half',
        '120_645',
        '120_6x6',
        '120_6x7',
        '120_6x8',
        '120_6x9',
        '135_xpan',
        '120_6x12',
        '120_6x17',
        '135_sprocket',
        '8_super',
        '16_super',
        '35_4perf',
        '65_5perf',
        '65_15perf',
      ];
      expect(kOverscanFormats.map((o) => o.value).toList(), fromEngine);
    });
  });

  group('目录与配对', () {
    late FilmCatalog catalog;

    setUpAll(() {
      final raw = jsonDecode(
        File('assets/spektra/StockCatalog.json').readAsStringSync(),
      );
      catalog = FilmCatalog([
        for (final e in (raw as Map)['stocks'] as List)
          FilmStock.fromJson((e as Map).cast<String, Object?>()),
      ]);
    });

    test('130 支胶片/相纸，胶片多于相纸', () {
      expect(catalog.stocks.length, 130);
      expect(catalog.films.length, 121);
      expect(catalog.papers.length, 9);
    });

    test('每支胶片都有自己的颗粒系数，1 附近为常态', () {
      for (final f in catalog.films) {
        expect(f.grain, isNotNull, reason: '${f.id} 没有颗粒系数');
        expect(f.grain!, greaterThan(0.3));
        expect(f.grain!, lessThan(3.0));
      }
      // 黑白片颗粒最粗，这条是上游数据的事实，防止以后被"统一成 1.0"。
      final triX = catalog.stock('kodak_tri_x_400')!;
      expect(triX.grain!, greaterThan(1.4));
    });

    test('反转片不印相纸，可印列表为空', () {
      final velvia = catalog.stock('fujifilm_velvia_100')!;
      expect(velvia.isSlide, isTrue);
      expect(velvia.kindZh, '彩色反转片', reason: '目录里写的是 slide (positive)，直接显示会露出英文');
      expect(catalog.papersFor(velvia.id), isEmpty);
    });

    test('分类胶囊覆盖全部胶片，四类各自有货', () {
      final counts = <String, int>{};
      for (final f in catalog.films) {
        counts.update(f.collectionZh, (v) => v + 1, ifAbsent: () => 1);
      }
      // 121 支 = 50 彩色负片 + 24 电影 + 29 反转 + 18 黑白。任何一类被
      // 归错（比如把反转片算进彩色负片），这个表就对不上，界面上会点出
      // 一张空的分类。
      expect(counts, {'彩色负片': 50, '电影胶片': 24, '反转片': 29, '黑白': 18});
      // 黑白里也有 type: negative 的，先判黑白再判正片，顺序反了会互相抢。
      expect(catalog.stock('kodak_tri_x_400')!.collectionZh, '黑白');
      expect(catalog.stock('kodak_vision3_500t')!.collectionZh, '电影胶片');
      expect(catalog.stock('fujifilm_velvia_100')!.collectionZh, '反转片');
      expect(catalog.stock('kodak_portra_400')!.collectionZh, '彩色负片');
    });

    test('彩色胶片只能在彩色相纸上印，黑白同理', () {
      final colour = catalog.papersFor('kodak_portra_400');
      expect(colour, isNotEmpty);
      expect(colour.every((p) => !p.monochrome), isTrue);

      final mono = catalog.papersFor('kodak_tri_x_400');
      expect(mono, isNotEmpty);
      expect(mono.every((p) => p.monochrome), isTrue);
      expect(catalog.canPrint('kodak_tri_x_400', 'kodak_portra_endura'), isFalse);
    });

    test('产品级推荐优先于 profile 的标定配对', () {
      expect(catalog.ownPaper('kodak_gold_200'), 'kodak_supra_endura');
      expect(catalog.ownPaper('kodak_ultramax_400'), 'kodak_ultra_endura');
      // 没有产品推荐的走 profile 自带的 target_print。
      expect(catalog.ownPaper('kodak_portra_400'), 'kodak_portra_endura');
      expect(
        catalog.isRecommendedPairing('kodak_gold_200', 'kodak_supra_endura'),
        isTrue,
      );
    });

    test('换胶片时相纸跟着换到能印它的那一种', () {
      final settings = FilmSettings.fromSchema(schema);
      final switched = settings.withFilm('kodak_tri_x_400', catalog);
      expect(switched.filmStock, 'kodak_tri_x_400');
      expect(
        catalog.stock(switched.printStock)!.monochrome,
        isTrue,
        reason: '黑白胶片被配了彩色相纸',
      );
    });

    test('切到反转片时相纸保留，切回来还能用', () {
      final settings = FilmSettings(
        values: const {},
        filmStock: 'kodak_portra_400',
        printStock: 'kodak_portra_endura',
      );
      final slide = settings.withFilm('fujifilm_velvia_100', catalog);
      expect(slide.printStock, 'kodak_portra_endura');
      final back = slide.withFilm('kodak_portra_400', catalog);
      expect(back.printStock, 'kodak_portra_endura');
    });
  });

  group('下发给引擎的接线', () {
    late FilmCatalog catalog;
    setUpAll(() {
      final raw = jsonDecode(
        File('assets/spektra/StockCatalog.json').readAsStringSync(),
      );
      catalog = FilmCatalog([
        for (final e in (raw as Map)['stocks'] as List)
          FilmStock.fromJson((e as Map).cast<String, Object?>()),
      ]);
    });

    test('彩色胶片的颗粒强度乘上它自己的系数', () {
      final settings = FilmSettings(
        values: const {'grain_amount': 1.0},
        filmStock: 'kodak_tri_x_400',
        printStock: 'ilford_multigrade_iv_rc',
      );
      final wire = settings.wire(catalog);
      final own = catalog.stock('kodak_tri_x_400')!.grain!;
      expect(wire['grain_amount'] as double, closeTo(own, 1e-9));
    });

    test('颗粒强度超出上限时被夹到 2.0，不会越界下发', () {
      final settings = FilmSettings(
        values: const {'grain_amount': 2.0},
        filmStock: 'kodak_tri_x_400',
        printStock: 'ilford_multigrade_iv_rc',
      );
      expect(settings.wire(catalog)['grain_amount'] as double, 2.0);
    });

    test('黑白胶片关掉分色层颗粒', () {
      final wire = FilmSettings(
        values: const {},
        filmStock: 'kodak_tri_x_400',
        printStock: 'ilford_multigrade_iv_rc',
      ).wire(catalog);
      expect(wire['grain_sublayers_active'], isFalse);
    });

    test('黑白相纸关掉高动态范围，并顶上纸的中性补偿', () {
      final wire = FilmSettings(
        values: const {},
        filmStock: 'kodak_tri_x_400',
        printStock: 'ilford_multigrade_iv_rc',
      ).wire(catalog);
      expect(wire['extended_dynamic_range'], isFalse);
      expect(wire['c_filter_neutral'], 0.0);
      expect(wire['m_filter_neutral'], 0.0);
      expect(wire['y_filter_neutral'], 68.0);
    });

    test('彩色链路不动黑白的三个补偿值', () {
      final wire = FilmSettings(
        values: const {},
        filmStock: 'kodak_portra_400',
        printStock: 'kodak_portra_endura',
      ).wire(catalog);
      expect(wire['c_filter_neutral'], isNull);
      expect(wire['m_filter_neutral'], isNull);
      expect(wire['y_filter_neutral'], isNull);
    });
  });
}
