import 'package:flutter_test/flutter_test.dart';

import 'package:suki/services/active_maid_service.dart';
import 'package:suki/services/maid_catalog_cache_service.dart';

void main() {
  group('ActiveMaidService.parseActiveIds', () {
    test('解析字符串数组并去除空白与重复', () {
      final ids = ActiveMaidService.parseActiveIds([
        'maid_a',
        ' maid_b ',
        'maid_a',
        '',
        '   ',
      ]);
      expect(ids, {'maid_a', 'maid_b'});
    });

    test('非数组输入抛出异常', () {
      expect(
        () => ActiveMaidService.parseActiveIds({'a': 'b'}),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('MaidCatalogCacheService.shouldHideVrcid', () {
    final regular = {'name': '小女仆', 'tags': <String>[]};
    final frontDesk = {
      'name': '接待',
      'tags': ['前台接待'],
    };
    final yuqi = {'name': '鱼七', 'tags': <String>[]};

    test('前台与鱼七无条件隐藏，不受开关和列表影响', () {
      for (final maid in [frontDesk, yuqi]) {
        expect(
          MaidCatalogCacheService.shouldHideVrcid(maid, 'm1', const {
            'm1',
          }, false),
          isTrue,
        );
        expect(
          MaidCatalogCacheService.shouldHideVrcid(maid, 'm1', const {
            'm1',
          }, true),
          isTrue,
        );
        expect(
          MaidCatalogCacheService.shouldHideVrcid(maid, 'm1', null, true),
          isTrue,
        );
      }
    });

    test('开关关闭时普通女仆始终显示', () {
      expect(
        MaidCatalogCacheService.shouldHideVrcid(regular, 'm1', const {
          'm2',
        }, false),
        isFalse,
      );
    });

    test('开关开启时只显示活跃列表内的女仆', () {
      expect(
        MaidCatalogCacheService.shouldHideVrcid(regular, 'm1', const {
          'm1',
          'm2',
        }, true),
        isFalse,
      );
      expect(
        MaidCatalogCacheService.shouldHideVrcid(regular, 'm3', const {
          'm1',
          'm2',
        }, true),
        isTrue,
      );
    });

    test('列表未加载成功时不额外隐藏', () {
      expect(
        MaidCatalogCacheService.shouldHideVrcid(regular, 'm1', null, true),
        isFalse,
      );
    });

    test('空 vrcid 不参与过滤', () {
      expect(
        MaidCatalogCacheService.shouldHideVrcid(regular, '', null, true),
        isFalse,
      );
    });
  });
}
