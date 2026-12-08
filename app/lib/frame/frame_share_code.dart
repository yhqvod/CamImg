import 'dart:convert';
import 'dart:io';

import 'frame_codec.dart';
import 'frame_template.dart';

/// 模板分享码：一套模板压成一段可以直接发微信的文本。
///
/// 为什么不做二维码：生成端可以自己画（QR 编码是纯算法），但**扫回来**必须
/// 有相机与识别库，而本项目到现在零第三方依赖（全是 `flutter` + 自定义
/// shader）。只做「能生成、扫不回来」的二维码等于半件功能，不如把数据层
/// 先做扎实——分享码就是二维码将来要装的那段文本，接扫码时不用改格式。
///
/// 格式：`CF1:` + base64url(gzip(.camframe 的 JSON))。
/// - 压缩：模板 JSON 是重复度极高的结构，gzip 后通常只剩三到四成；
/// - base64url：不带 `+` `/`，聊天软件与链接里都不会被转义；
/// - 版本号 `CF1`：以后换编码方式能认出老码，而不是解一半炸掉。
class FrameShareCode {
  const FrameShareCode._();

  static const String prefix = 'CF1:';

  /// 长度上限。模板再复杂也就一两千字符，贴进来几十万字符的一定不是分享码，
  /// 提前挡掉，免得先 base64 解码再解压白烧一次 CPU。
  static const int maxLength = 8000;

  static String encode(FrameTemplate template, {String? author}) {
    final raw = utf8.encode(FrameCodec.encode(template, author: author));
    final packed = GZipCodec().encode(raw);
    return '$prefix${base64Url.encode(packed)}';
  }

  /// 解析。认三种输入：带前缀的分享码、不带前缀的裸 base64、直接贴的
  /// `.camframe` JSON（用户更可能复制文件内容而不是文件本身）。
  static FrameTemplate decode(String raw) {
    final text = raw.trim();
    if (text.isEmpty) throw const FormatException('分享码是空的');
    if (text.length > maxLength) {
      throw const FormatException('这段内容太长，不像是模板分享码');
    }
    if (text.startsWith('{')) return FrameCodec.decode(text);

    final body = text.startsWith(prefix)
        ? text.substring(prefix.length)
        : text;
    // 微信转发常常会在中间插换行，先全部去掉再解。
    final compact = body.replaceAll(RegExp(r'\s'), '');
    if (compact.isEmpty) throw const FormatException('分享码是空的');

    final List<int> packed;
    try {
      packed = base64Url.decode(base64Url.normalize(compact));
    } on FormatException {
      throw const FormatException('分享码里有非法字符，可能没复制全');
    }

    final String jsonText;
    try {
      jsonText = utf8.decode(GZipCodec().decode(packed));
    } catch (_) {
      // 截断、混淆、换了编码版本都会落到这里；对用户只有一句话有用：
      // 没复制全，重来一次。
      throw const FormatException('分享码解不开，可能没复制全');
    }

    // gzip 对「末尾缺一截」的流很宽容：它能吐出前半段明文，不报错。那种
    // 半截 JSON 交给 FrameCodec 会得到「不是有效的 JSON」——技术上没错，
    // 但对用户是黑话。这里先自己解一次 JSON，专门把这种情形认出来。
    try {
      jsonDecode(jsonText);
    } on FormatException {
      throw const FormatException('分享码没复制全（内容不完整）');
    }

    // 模板本身的问题（不是模板、空壳模板）由 FrameCodec 报，别在这里吞成
    // 「解不开」——用户需要知道到底是哪一步不对。
    return FrameCodec.decode(jsonText);
  }

  /// 分享码里能不能看出是模板码（用来决定要不要预填到输入框）。
  static bool looksLikeCode(String text) =>
      text.trim().startsWith(prefix) || text.trim().startsWith('{');
}
