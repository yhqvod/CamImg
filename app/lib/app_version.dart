/// App 版本号：**唯一来源**。
///
/// 之前版本号在 `profile_page.dart` 里手写了一份，`pubspec.yaml` 里另有一份，
/// 每次发版要改两处；漏改一处的后果是「我的」页面上写着旧版本，用户报 bug
/// 时报的是错的号。这里集中成常量，并且加了一条测试
/// （`test/version_test.dart`）直接解析 `pubspec.yaml` 比对——改漏了就会红。
///
/// 版本规则沿用项目约定：`1.3.NN`，末段恒两位、每轮 +1、不进位；
/// `build` 每打包一次 +1（对应 Android versionCode）。
const String kAppVersion = '1.3.71';

/// 打包序号，对应 `pubspec.yaml` 里 `version: 1.3.71+101` 加号后面那个数。
const int kAppBuild = 101;

/// 展示用：`v1.3.41 (57)`。
String get kAppVersionLabel => 'v$kAppVersion ($kAppBuild)';
