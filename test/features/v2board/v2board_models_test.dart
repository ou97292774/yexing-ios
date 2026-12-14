import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/model/app_info_entity.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/model/environment.dart';
import 'package:hiddify/features/v2board/v2board_models.dart';

void main() {
  group('Yexing iOS V2Board models', () {
    test('parses guest config and whitelist suffixes', () {
      final disabled = V2BoardGuestConfig.fromJson(const {
        'is_email_verify': 0,
        'is_invite_force': 0,
        'email_whitelist_suffix': 0,
        'app_description': '夜行',
      });
      expect(disabled.isEmailVerify, isFalse);
      expect(disabled.emailWhitelistSuffix, isEmpty);
      expect(disabled.appDescription, '夜行');

      final enabled = V2BoardGuestConfig.fromJson(const {
        'is_email_verify': 1,
        'is_invite_force': 1,
        'email_whitelist_suffix': ['gmail.com', 'qq.com'],
      });
      expect(enabled.isEmailVerify, isTrue);
      expect(enabled.isInviteForce, isTrue);
      expect(enabled.emailWhitelistSuffix, ['gmail.com', 'qq.com']);
    });

    test('parses plan prices and strips HTML tags', () {
      final plan = V2BoardPlan.fromJson(const {
        'id': 5,
        'name': '月付套餐',
        'transfer_enable': 100,
        'speed_limit': 300,
        'month_price': 1500,
        'year_price': 15000,
        'content': '<p>高速线路<br>全平台支持</p>',
      });
      expect(plan.availablePrices.map((e) => e.label).toList(), ['月付', '年付']);
      expect(formatCnyCents(plan.availablePrices.first.priceCents), '¥15.00');
      expect(plan.plainContent, '高速线路\n全平台支持');
    });

    test('resolves relative quick login URLs against ss.yexing.cfd', () {
      expect(
        resolvePanelUrl('/#/login?verify=tok&redirect=plan%2F5'),
        'https://ss.yexing.cfd/#/login?verify=tok&redirect=plan%2F5',
      );
    });

    test('keeps ASCII User-Agent while appName is 夜行', () {
      expect(Constants.appName, '夜行');
      const info = AppInfoEntity(
        name: Constants.appName,
        version: '6.0.0',
        buildNumber: '60000',
        release: Release.general,
        operatingSystem: 'ios',
        operatingSystemVersion: '18.0',
        environment: Environment.prod,
      );
      expect(info.userAgent.codeUnits.every((c) => c < 128), isTrue);
      expect(info.userAgent.toLowerCase(), contains('clash'));
    });
  });
}
