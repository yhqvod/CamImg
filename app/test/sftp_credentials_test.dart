import 'dart:convert';

import 'package:camimg/pages/receive_page.dart';
import 'package:camimg/services/sftp_credentials.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 接收账号的规则与持久化。
///
/// 规则不是随便定的：相机端的 FTP 客户端只认 ASCII 用户名 + 无空格密码，
/// 用户名里的中文/空格会被截断或转义，密码太短部分机型直接拒绝保存。
/// 所以校验放在 App 侧，启动前就拦住。
void main() {
  group('用户名规则', () {
    test('默认账号合法', () {
      expect(SftpCredentialRules.validateUsername('camimg'), isNull);
    });

    test('字母开头、字母/数字/点/下划线/连字符都允许', () {
      for (final ok in ['abc', 'a12', 'cam_img', 'cam-img', 'a.b.c', 'A9_z-1']) {
        expect(SftpCredentialRules.validateUsername(ok), isNull, reason: ok);
      }
    });

    test('空 / 太短 / 太长被拒', () {
      expect(SftpCredentialRules.validateUsername(''), isNotNull);
      expect(SftpCredentialRules.validateUsername('ab'), isNotNull);
      expect(SftpCredentialRules.validateUsername('a' * 21), isNotNull);
      expect(SftpCredentialRules.validateUsername('a' * 20), isNull);
    });

    test('数字开头、中文、空格、特殊符号被拒', () {
      for (final bad in ['1abc', '相机', 'cam img', 'cam@img', 'cam/img']) {
        expect(SftpCredentialRules.validateUsername(bad), isNotNull,
            reason: bad);
      }
    });

    test('两端空格会被忽略', () {
      expect(SftpCredentialRules.validateUsername('  camimg  '), isNull);
    });
  });

  group('密码规则', () {
    test('默认密码合法', () {
      expect(SftpCredentialRules.validatePassword('camimg123'), isNull);
    });

    test('太短 / 太长被拒', () {
      expect(SftpCredentialRules.validatePassword('a1b2c3'), isNotNull);
      expect(SftpCredentialRules.validatePassword('a' * 64 + '1'), isNotNull);
    });

    test('纯字母 / 纯数字被拒', () {
      expect(SftpCredentialRules.validatePassword('abcdefgh'), isNotNull);
      expect(SftpCredentialRules.validatePassword('12345678'), isNotNull);
    });

    test('含空格被拒', () {
      expect(SftpCredentialRules.validatePassword('cam img123'), isNotNull);
    });

    test('和用户名相同被拒（不区分大小写）', () {
      expect(
        SftpCredentialRules.validatePassword('Shutter2024',
            username: 'shutter2024'),
        isNotNull,
      );
      expect(
        SftpCredentialRules.validatePassword('shutter2024', username: 'shutter'),
        isNull,
      );
    });

    test('符号 + 字母 + 数字的组合合法', () {
      expect(SftpCredentialRules.validatePassword('Cam!mg#2026'), isNull);
    });
  });

  group('整体校验与持久化', () {
    test('isValid 同时看两项', () {
      expect(SftpCredentialRules.isValid(SftpCredentials.defaults), isTrue);
      expect(
        SftpCredentialRules.isValid(
            const SftpCredentials(username: 'camimg', password: 'camimg')),
        isFalse,
      );
    });

    test('JSON 往返', () {
      const c = SftpCredentials(username: 'shutter', password: 'Shutter2026');
      final back = SftpCredentials.fromJson(jsonDecode(jsonEncode(c.toJson())));
      expect(back, c);
      expect(SftpCredentials.fromJson({'username': 'x'}), isNull);
      expect(SftpCredentials.fromJson('nope'), isNull);
    });

    test('内存存储读写', () async {
      final store = MemorySftpCredentialStore();
      expect(await store.load(), isNull);
      const c = SftpCredentials(username: 'abc', password: 'abc12345');
      await store.save(c);
      expect(await store.load(), c);
      expect(store.writes, 1);
    });
  });

  group('接收页：账号输入与启动前校验', () {
    testWidgets('账号默认收起成一行，点「修改」才展开输入框', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: ReceivePage()));
      await tester.pump();

      // 首屏以接收为主：账号只占一行摘要，输入框不展开。
      expect(find.text('连接账号'), findsOneWidget);
      expect(find.text('用户名'), findsNothing);
      expect(find.byType(TextField), findsNothing);

      await tester.tap(find.text('修改'));
      await tester.pump();
      expect(find.text('用户名'), findsOneWidget);
      expect(find.text('密码'), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(2));
    });

    testWidgets('启动前能改用户名密码，规则不满足时报错并拦住启动',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(home: ReceivePage()));
      await tester.pump();
      await tester.tap(find.text('修改'));
      await tester.pump();

      // 把密码改成 3 位：即时红字提示。
      await tester.enterText(find.byType(TextField).at(1), 'abc');
      await tester.pump();
      expect(find.text('密码至少 8 位'), findsOneWidget);

      // 点启动：被拦住，不会去调原生的 start（否则单测里会抛
      // MissingPluginException 之外的东西），并给出总提示。
      await tester.tap(find.text('启动接收'));
      await tester.pump();
      expect(find.text('账号不符合规则，请按上方提示修改后再启动'), findsOneWidget);

      // 改成合法密码，红字消失。
      await tester.enterText(find.byType(TextField).at(1), 'shutter2026');
      await tester.pump();
      expect(find.text('密码至少 8 位'), findsNothing);
    });

    testWidgets('密码默认隐藏，可以切换显示', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: ReceivePage()));
      await tester.pump();
      await tester.tap(find.text('修改'));
      await tester.pump();
      TextField passField() =>
          tester.widget<TextField>(find.byType(TextField).at(1));
      expect(passField().obscureText, isTrue);
      await tester.tap(find.byTooltip('显示密码'));
      await tester.pump();
      expect(passField().obscureText, isFalse);
    });
  });
}
