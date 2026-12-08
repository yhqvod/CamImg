import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../film/spektra_engine.dart';
import '../theme/app_theme.dart';

/// 胶片引擎的诊断页：它只做一件事——证明「打开引擎 → 打开一帧 → 显影 →
/// 拿回像素」这条链路在真机/模拟器上真的跑通，并报出每一步的耗时。
///
/// 用一张现场生成的测试卡（肤色、天空、叶绿、朱红、中性灰、高光）作为输入，
/// 不依赖照片库，所以第一次装包就能验。
class FilmLabPage extends StatefulWidget {
  const FilmLabPage({super.key});

  @override
  State<FilmLabPage> createState() => _FilmLabPageState();
}

class _FilmLabPageState extends State<FilmLabPage> {
  final List<String> _log = [];
  ui.Image? _source;
  ui.Image? _developed;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _source?.dispose();
    _developed?.dispose();
    super.dispose();
  }

  void _note(String line) {
    if (!mounted) return;
    setState(() => _log.add(line));
  }

  Future<void> _run() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _log.clear();
    });
    final watch = Stopwatch()..start();
    try {
      final source = await _testCard();
      _source?.dispose();
      _source = source;
      _note('测试卡 ${source.width}×${source.height}  ${watch.elapsedMilliseconds} ms');

      final engineWatch = Stopwatch();
      final engine = await SpektraEngine.instance();
      _note('引擎创建（含资源解包）  ${watch.elapsedMilliseconds} ms');
      engineWatch.start();

      final caps = engine.capabilities;
      _note('capabilities ${caps.length} 字符');

      final rgba = await source.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (rgba == null) throw StateError('测试卡取不到像素');
      final pixels = rgba.buffer.asUint8List(
        rgba.offsetInBytes,
        rgba.lengthInBytes,
      );

      final session = engine.open(pixels, source.width, source.height);
      _note('spk_open（首帧含 setup）  ${engineWatch.elapsedMilliseconds} ms');

      final renderWatch = Stopwatch()..start();
      final live = await session.render('live');
      _note('spk_render live  ${renderWatch.elapsedMilliseconds} ms  '
          '${live.width}×${live.height}');

      renderWatch.reset();
      final preview = await session.render('preview');
      _note('spk_render preview  ${renderWatch.elapsedMilliseconds} ms  '
          '${preview.width}×${preview.height}');
      preview.dispose();

      _developed?.dispose();
      _developed = live;
      session.dispose();
    } catch (e, st) {
      _error = '$e';
      _note('失败：$e');
      debugPrint('$st');
    } finally {
      setState(() => _busy = false);
    }
  }

  /// 现场画一张测试卡：左半肤色渐变（模拟人像），右半六格色块。
  Future<ui.Image> _testCard() async {
    const w = 512;
    const h = 512;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    // 肤色：从浅到深，胶片最容易在这里露怯。
    final skin = Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, 0),
        Offset(w * 0.42, h.toDouble()),
        const [Color(0xFFF3D6C0), Color(0xFFC08A67), Color(0xFF6E4632)],
        const [0.0, 0.55, 1.0],
      );
    canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.42, h.toDouble()), skin);

    const cells = [
      Color(0xFF6EA8D8), // 天空蓝
      Color(0xFF4F7A3A), // 叶绿
      Color(0xFFC8352A), // 朱红
      Color(0xFF808080), // 中性灰
      Color(0xFFF2F2F2), // 高光
      Color(0xFF141414), // 暗部
    ];
    final cw = (w - w * 0.42) / 2;
    for (var i = 0; i < cells.length; i++) {
      final col = i % 2;
      final row = i ~/ 2;
      canvas.drawRect(
        Rect.fromLTWH(w * 0.42 + col * cw, row * h / 3, cw, h / 3),
        Paint()..color = cells[i],
      );
    }
    // 底部灰阶：看密度曲线有没有压死两端。
    for (var i = 0; i < 8; i++) {
      final v = (i * 36).clamp(0, 255);
      canvas.drawRect(
        Rect.fromLTWH(0, h - 40, w / 8, 40),
        Paint()..color = Color.fromARGB(255, v, v, v),
      );
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    picture.dispose();
    return image;
  }

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        backgroundColor: t.bg,
        title: Text('胶片引擎诊断', style: TextStyle(color: t.text)),
        iconTheme: IconThemeData(color: t.text),
        actions: [
          IconButton(
            onPressed: _busy ? null : _run,
            icon: Icon(Icons.refresh, color: t.text),
            tooltip: '重新跑一遍',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          if (_error != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: t.danger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(_error!, style: TextStyle(color: t.danger, fontSize: 12)),
            ),
          if (_source != null) ...[
            Text('输入', style: TextStyle(color: t.subtext, fontSize: 12)),
            const SizedBox(height: 6),
            _preview(_source!),
            const SizedBox(height: 14),
          ],
          if (_developed != null) ...[
            Text('显影结果（Kodak Portra 400 · Portra Endura）',
                style: TextStyle(color: t.subtext, fontSize: 12)),
            const SizedBox(height: 6),
            _preview(_developed!),
            const SizedBox(height: 14),
          ],
          if (_busy)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: t.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text('正在显影…', style: TextStyle(color: t.subtext, fontSize: 12)),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Text('耗时', style: TextStyle(color: t.subtext, fontSize: 12)),
          const SizedBox(height: 6),
          for (final line in _log)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                line,
                style: TextStyle(
                  color: t.text,
                  fontSize: 12,
                  fontFamily: AppTheme.kMonoFamily,
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _preview(ui.Image image) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: AspectRatio(
        aspectRatio: image.width / image.height,
        child: RawImage(image: image, fit: BoxFit.cover),
      ),
    );
  }
}
