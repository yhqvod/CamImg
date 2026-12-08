import 'package:camimg/frame/frame_export.dart';
import 'package:camimg/frame/frame_renderer.dart';
import 'package:camimg/models/export_options.dart';
import 'package:camimg/widgets/export_form.dart';
import 'package:flutter_test/flutter_test.dart';

/// 导出清晰度的三条硬约束（第 68 轮：真机反馈「存到相册很糊」）。
///
/// 糊不是编码质量一个原因，而是两件事叠在一起：
/// 1. 「相框工作室 → 存到图库」当时用的是 820px 的**预览底图**，
///    成品短边只剩 800 上下——这条最容易复发，因为预览本身看着很清楚；
/// 2. JPEG 质量默认 92、「分享」预设还是 85，文字边缘能看出振铃。
///
/// 这里只钉常量与预设（渲染尺寸由 `frame_test` 的几何断言覆盖），
/// 目的是任何一处被改回「省体积」的旧值都会立刻红。
void main() {
  test('JPEG 质量默认 100，别偷偷降回 92', () {
    expect(ExportOptions.defaults.quality, 100);
    expect(const ExportOptions().quality, 100);
    // copyWith 不传质量时必须保留原值（别在某个分支里被重置成默认）。
    expect(ExportOptions.defaults.copyWith(format: 'png').quality, 100);
  });

  test('三个用途都不降质量：分享只缩尺寸', () {
    final share = applyPreset(ExportOptions.defaults, ExportPreset.share);
    expect(share.format, 'jpeg');
    expect(share.maxDim, 2048, reason: '分享仍然缩到 2048，但不该再叠一层量化损失');
    expect(share.quality, 100);

    final original = applyPreset(ExportOptions.defaults, ExportPreset.original);
    expect(original.maxDim, 0);
    expect(original.quality, 100);
  });

  test('「分享」预设的文案要跟真实参数一致', () {
    // 文案里写着质量 85、实际给 100，是最容易漏的一类不一致。
    expect(ExportPreset.share.spec, contains('100'));
    expect(ExportPreset.share.spec, isNot(contains('85')));
    expect(ExportPreset.original.spec, contains('100'));
  });

  test('存到相册的源图上限 = 合成上限，两条路不许漂开', () {
    // 工作室存图库、批量导出、编辑页裁剪都引用这一个常量。
    // 它必须与 FrameCompositor 的成品上限一致：比它小，就是「导出比预览还软」。
    expect(FrameExport.exportSourceMaxDim, FrameCompositor.maxOutputEdge);
    expect(FrameExport.exportSourceMaxDim, greaterThanOrEqualTo(4096),
        reason: '低于 4096 时手机相册里放大就发毛');
  });

  test('体积估算跟着质量走（100 比 92 大，但仍是有界值）', () {
    final at92 = approxBytes(const ExportOptions(maxDim: 2048, quality: 92));
    final at100 = approxBytes(const ExportOptions(maxDim: 2048, quality: 100));
    expect(at100, isNotNull);
    expect(at92, isNotNull);
    expect(at100!, greaterThan(at92!));
  });
}
