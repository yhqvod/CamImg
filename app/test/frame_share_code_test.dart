import 'dart:convert';
import 'dart:io';

import 'package:camimg/frame/builtin_templates.dart';
import 'package:camimg/frame/frame_codec.dart';
import 'package:camimg/frame/frame_share_code.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第六十三轮：模板分享码。
///
/// 分享码要经过「聊天软件转发」这一道，真实的输入里会有换行、空格、被截断、
/// 被人手改一两个字符。这组测试盯的就是「哪一种输入必须失败、失败的理由
/// 是不是用户能看懂」。
void main() {
  final template = BuiltinFrames.ticketStub;

  group('往返', () {
    test('一套内置模板能原样回来', () {
      final code = FrameShareCode.encode(template);
      expect(code, startsWith(FrameShareCode.prefix));
      final back = FrameShareCode.decode(code);
      expect(back.name, template.name);
      expect(back.layers.length, template.layers.length);
      expect(back.canvas.top, template.canvas.top);
    });

    test('比原始 JSON 短：模板结构重复度高，压缩才有意义', () {
      final code = FrameShareCode.encode(template);
      final raw = FrameCodec.encode(template);
      expect(code.length, lessThan(raw.length));
    });

    test('作者名会一起带走', () {
      final code = FrameShareCode.encode(template, author: '杨弘');
      final back = FrameShareCode.decode(code);
      // 作者不进模板本体，但要有地方留给它；这里只验不炸、模板仍可用。
      expect(back.layers.length, template.layers.length);
    });
  });

  group('容错输入', () {
    test('带换行与空格也认（微信转发会插换行）', () {
      final code = FrameShareCode.encode(template);
      final broken = code.replaceAllMapped(
        RegExp(r'.{20}'),
        (m) => '${m[0]}\n  ',
      );
      expect(FrameShareCode.decode(broken).layers.length, template.layers.length);
    });

    test('不带前缀也认（有人只复制了后半段）', () {
      final code = FrameShareCode.encode(template);
      final body = code.substring(FrameShareCode.prefix.length);
      expect(FrameShareCode.decode(body).layers.length, template.layers.length);
    });

    test('直接贴 .camframe 的 JSON 也认', () {
      final json = FrameCodec.encode(template);
      expect(FrameShareCode.decode(json).name, template.name);
    });

    test('看着像分享码的东西能被认出来（用来决定要不要预填输入框）', () {
      expect(FrameShareCode.looksLikeCode(FrameShareCode.encode(template)),
          isTrue);
      expect(FrameShareCode.looksLikeCode('  随便一段话 '), isFalse);
    });
  });

  group('该失败的要失败，并且说人话', () {
    test('空串', () {
      expect(
        () => FrameShareCode.decode('   '),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('空'))),
      );
    });

    test('截断的码：报「没复制全」，不是「解不开」以外的黑话', () {
      final code = FrameShareCode.encode(template);
      final cut = code.substring(0, (code.length * 0.6).round());
      expect(
        () => FrameShareCode.decode(cut),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('复制'))),
      );
    });

    test('超长内容提前挡掉，别先解码再解压白烧 CPU', () {
      final huge = 'a' * (FrameShareCode.maxLength + 10);
      expect(
        () => FrameShareCode.decode(huge),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('太长'))),
      );
    });

    test('模板本身的问题要透传：结构不对', () {
      // 合法 gzip + base64 + 合法 JSON，但 template 不是一个对象。
      final bytes = GZipCodec().encode(
        utf8.encode('{"format":"camimg.frame","template":123}'),
      );
      final code = '${FrameShareCode.prefix}${base64Url.encode(bytes)}';
      expect(
        () => FrameShareCode.decode(code),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('template'))),
      );
    });
  });
}
