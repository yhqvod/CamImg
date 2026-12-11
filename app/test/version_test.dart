import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/app_version.dart';

/// 版本号只有 `lib/app_version.dart` 一处来源，`pubspec.yaml` 是打包时真正
/// 生效的那份。两边不同步的后果很实际：装到手机上的包是 44，界面上写着
/// `v1.3.31 (43)`，用户报 bug 时报的是错的号，照着那个号回滚会回错版本。
///
/// 这条测试直接读 `pubspec.yaml` 比对，改漏一处立刻红。
void main() {
  test('app_version.dart 与 pubspec.yaml 的 version 一致', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(r'^version:\s*(\S+)$', multiLine: true).firstMatch(pubspec);
    expect(m, isNotNull, reason: 'pubspec.yaml 里找不到 version 行');

    final raw = m!.group(1)!; // 形如 1.3.32+44
    final parts = raw.split('+');
    expect(parts.length, 2,
        reason: 'pubspec 的 version 必须写成 `主.次.修订+打包号`，实际是 `$raw`');

    expect(parts[0], kAppVersion,
        reason: 'pubspec 是 ${parts[0]}，app_version.dart 是 $kAppVersion —— '
            '发版时两处要一起改');
    expect(int.parse(parts[1]), kAppBuild,
        reason: 'pubspec 打包号是 ${parts[1]}，app_version.dart 是 $kAppBuild');
  });

  test('README 标注的当前版本与代码一致', () {
    final readme = File('../README.md').readAsStringSync();
    final m = RegExp(r'当前版本：`(\d+\.\d+\.\d+)`').firstMatch(readme);
    expect(m, isNotNull, reason: 'README.md 里找不到「当前版本：`x.y.z`」这一行');
    expect(m!.group(1), kAppVersion,
        reason: 'README 写 ${m.group(1)}、代码是 $kAppVersion，发版时两处要一起改');
  });

  test('版本号末段恒两位、不进位（项目约定）', () {
    final seg = kAppVersion.split('.');
    expect(seg.length, 3, reason: '版本号必须是三段：$kAppVersion');
    expect(seg[2].length, 2,
        reason: '末段必须两位（1.3.09 而不是 1.3.9）：$kAppVersion');
    expect(int.parse(seg[2]), lessThanOrEqualTo(99),
        reason: '末段不进位到三位，99 之后另开次版本号');
  });

  test('展示串带版本与打包号', () {
    expect(kAppVersionLabel, 'v$kAppVersion ($kAppBuild)');
  });
}
