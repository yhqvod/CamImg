/// 胶片与相纸目录：130 张卡片，以及它们之间「谁能印谁」的关系。
///
/// 数据来自上游应用自己的 `StockCatalog.json`（胶片代号、短名、ISO、代表
/// 色、每支胶片自己的颗粒系数、黑白相纸的中性补偿值）。引擎端的 130 个
/// profile 与这张表一一对应。
library;

import 'dart:convert';

import 'package:flutter/services.dart';

/// 一支胶片或一种相纸。
class FilmStock {
  const FilmStock({
    required this.id,
    required this.name,
    required this.shortName,
    required this.kind,
    required this.stage,
    required this.type,
    required this.swatch,
    this.targetPrint,
    this.iso,
    this.monochrome = false,
    this.grain,
    this.neutralPack,
  });

  final String id;
  final String name;
  final String shortName;

  /// 上游的英文分类（`colour negative` / `b&w negative` / `colour paper` …），
  /// 界面上换成中文由 [kindZh] 给。
  final String kind;

  /// `filming` = 胶片，`printing` = 相纸或印片。
  final String stage;

  /// `negative` / `positive`。正片（反转片）不印相纸，直接扫描。
  final String type;

  /// 卡片底色，`#rrggbb`。
  final String swatch;

  /// profile 自带的标定配对（校准元数据，不改感光特性）。
  final String? targetPrint;

  final int? iso;

  final bool monochrome;

  /// 这支胶片自己的颗粒系数：`grain_amount = 用户强度 × 它`。
  final double? grain;

  /// 黑白相纸的中性补偿 c/m/y。
  final List<double>? neutralPack;

  bool get isFilm => stage == 'filming';
  bool get isPaper => stage == 'printing';
  bool get isSlide => type == 'positive';

  String get kindZh => switch (kind) {
    'colour negative' => '彩色负片',
    'cine negative' => '电影负片',
    'colour reversal' || 'slide (positive)' => '彩色反转片',
    'b&w negative' => '黑白负片',
    'colour paper' => '彩色相纸',
    'b&w paper' => '黑白相纸',
    'cine print film' => '电影印片',
    'colour print' => '彩色印片',
    _ => kind,
  };

  /// 胶片页上那一排分类胶囊里的归属（相纸不参与）。
  ///
  /// 判断顺序不能换：黑白里也有 `type: negative`，反转片的 `type` 才是
  /// `positive`；目录里的 `kind` 是上游原文（`slide (positive)` 这种），
  /// 直接拿来当标签会露出英文。
  String get collectionZh {
    if (monochrome || kind == 'b&w negative') return '黑白';
    if (isSlide) return '反转片';
    if (kind == 'cine negative' || kind == 'cine print film') return '电影胶片';
    return '彩色负片';
  }

  static FilmStock fromJson(Map<String, Object?> json) => FilmStock(
    id: '${json['id']}',
    name: '${json['name']}',
    shortName: '${json['shortName'] ?? json['name']}',
    kind: '${json['kind'] ?? ''}',
    stage: '${json['stage'] ?? 'filming'}',
    type: '${json['type'] ?? 'negative'}',
    swatch: '${json['swatch'] ?? '#888888'}',
    targetPrint: json['targetPrint'] as String?,
    iso: json['iso'] is num ? (json['iso'] as num).toInt() : null,
    monochrome: json['monochrome'] == true,
    grain: json['grain'] is num ? (json['grain'] as num).toDouble() : null,
    neutralPack: json['neutralPack'] is List
        ? [for (final v in json['neutralPack'] as List) (v as num).toDouble()]
        : null,
  );
}

/// 目录 + 配对规则。
class FilmCatalog {
  FilmCatalog(this.stocks);

  final List<FilmStock> stocks;

  late final Map<String, FilmStock> _byId = {for (final s in stocks) s.id: s};

  static FilmCatalog? _cached;

  /// 从 assets 读一次。解析不了时给空表（界面会显示"没有胶片"而不是崩）。
  static Future<FilmCatalog> load() async {
    final ready = _cached;
    if (ready != null) return ready;
    final text = await rootBundle.loadString('assets/spektra/StockCatalog.json');
    final root = jsonDecode(text);
    final list = root is Map ? root['stocks'] : null;
    final stocks = [
      if (list is List)
        for (final e in list)
          if (e is Map) FilmStock.fromJson(e.cast<String, Object?>()),
    ];
    return _cached = FilmCatalog(stocks);
  }

  /// 测试注入用。
  static void overrideForTest(FilmCatalog? catalog) => _cached = catalog;

  FilmStock? stock(String id) => _byId[id];

  List<FilmStock> get films => [for (final s in stocks) if (s.isFilm) s];

  List<FilmStock> get papers => [for (final s in stocks) if (s.isPaper) s];

  bool isSlide(String film) => stock(film)?.isSlide ?? false;

  /// 银盐配银盐、彩色配彩色。目录里没有的代号不做限制（后来的版本加的
  /// 胶片不该被这一版挡掉）。
  bool canPrint(String film, String paper) {
    final f = stock(film);
    final p = stock(paper);
    if (f == null || p == null) return true;
    return f.monochrome == p.monochrome;
  }

  /// 新选一支胶片时推荐的相纸。两支 Kodak 有产品级推荐，其余用 profile 的
  /// `target_print`（标定配对）。
  String? ownPaper(String film) {
    final f = stock(film);
    if (f == null) return null;
    return switch (film) {
      'kodak_gold_200' || 'kodak_ektar_100' => 'kodak_supra_endura',
      'kodak_ultramax_400' => 'kodak_ultra_endura',
      _ => f.targetPrint,
    };
  }

  bool isRecommendedPairing(String film, String paper) =>
      !isSlide(film) && ownPaper(film) == paper;

  /// [paper] 能印 [film] 就用它，否则回落到这支胶片自己的相纸。
  String paperFor(String film, {required String kept}) =>
      canPrint(film, kept) ? kept : (ownPaper(film) ?? kept);

  /// 反转片，或用户把它当扫描件处理：不经过相纸。
  bool isScanned({required String film, required bool scanFilm}) =>
      scanFilm || isSlide(film);

  /// 这支胶片能用的相纸列表（反转片为空）。
  List<FilmStock> papersFor(String film) {
    if (isSlide(film)) return const [];
    return [for (final p in papers) if (canPrint(film, p.id)) p];
  }
}
