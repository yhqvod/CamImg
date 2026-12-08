import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/filter.dart';

void main() {
  test('内置预设分组：固定栏与滚动栏不重叠且覆盖全部分组', () {
    final pinned = BuiltinFilters.pinnedGroups;
    final scroll = BuiltinFilters.scrollGroups;

    expect(pinned, containsAll(<String>['收藏', '我的', '导入']));
    expect(pinned.toSet().intersection(scroll.toSet()), isEmpty);
    expect(BuiltinFilters.groups.toSet(),
        pinned.toSet().union(scroll.toSet()));
    expect(BuiltinFilters.groups.length, pinned.length + scroll.length);
  });

  test('预设序列化后可往返，动态调整参数不丢失', () {
    final f = Filter(
      id: 'user_1',
      name: '测试预设',
      group: '我的',
      adjustments: Adjustments.zero.withValues({'exposure': 0.8, 'grain': 20}),
      lutId: 'lut_abc',
      builtin: false,
    );

    final back = Filter.fromJson(f.toJson());
    expect(back.id, f.id);
    expect(back.name, f.name);
    expect(back.group, f.group);
    expect(back.lutId, f.lutId);
    expect(back.builtin, isFalse);
    expect(back.adjustments.get('exposure'), closeTo(0.8, 1e-9));
    expect(back.adjustments.get('grain'), closeTo(20, 1e-9));
  });

  test('自定义预设解析后不产生内置标记', () {
    final back = Filter.fromJson(<String, dynamic>{
      'id': 'x',
      'name': 'n',
      'group': '导入',
      'adjustments': <String, dynamic>{},
    });
    expect(back.builtin, isFalse);
    expect(back.group, '导入');
  });
}
