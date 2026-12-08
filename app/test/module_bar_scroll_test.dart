import 'package:camimg/adjust/module_preview.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:camimg/widgets/module_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 底部模块栏的横向位置。
///
/// 用户报的问题：「点底部模块收起调整面板，再点展开，底部的功能块会移动；
/// 面板收着的状态下点模块也一样」——清一色是**靠后的模块**（蒙版、光学、
/// 校准、历史记录）才看得出来，因为它们得先滑过去。
///
/// 根因不是布局参数，是元素被顶替：页面是
/// `Column[顶栏, 预览(Expanded), 面板?, 模块栏]`，面板和模块栏原来**都是
/// Container**。面板一收起，多子节点更新按下标配对，下标 2 上那个面板元素
/// 被就地复用成模块栏，模块栏自己的元素被丢弃，里面的 `ListView` 连元素
/// 一起重建——滚动位置回到 0，整条栏「唰」地退回最左边。
///
/// 现在模块栏是独立类型 [ModuleBar]，并且列表上挂着 `PageStorageKey`。
/// 这里守两条：**位置不随任何状态变**（宽度只跟字号和标题长度有关），
/// 以及**元素真的被重建时（进出人像，底栏整条换掉）位置能找回来**。
void main() {
  setUp(() {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();
  });

  const titles = <EditModule, String>{
    EditModule.presets: '预设',
    EditModule.light: '光线',
    EditModule.color: '颜色',
    EditModule.effects: '效果',
    EditModule.detail: '细节',
    EditModule.heal: '修复画笔',
    EditModule.liquify: '液化',
    EditModule.curve: '曲线',
    EditModule.crop: '裁剪',
    EditModule.mask: '蒙版',
    EditModule.optics: '光学',
    EditModule.calibration: '校准',
    EditModule.history: '历史记录',
  };

  /// 和编辑页一样的结构：面板是 Container，模块栏在它下面；
  /// [portrait] 时底栏整条换成另一套控件（人像工作区就是这样）。
  Widget host({
    required bool expanded,
    required EditModule selected,
    required void Function(EditModule) onTap,
    required Set<EditModule> edited,
    bool portrait = false,
    // 手机宽度（360~430dp）：13 格 × 62 = 806，滑得开，位置一歪就看得出来。
    double width = 420,
    double height = 600,
  }) {
    return MaterialApp(
      theme: appTheme.material,
      home: Scaffold(
        body: SizedBox(
          width: width,
          height: height,
          child: Column(
            children: [
              const SizedBox(height: 50),
              const Expanded(child: SizedBox()),
              if (expanded)
                Container(
                  key: const ValueKey('camimg.adjustPanel'),
                  height: 200,
                  color: const Color(0xFF222222),
                ),
              // 页面里模块栏外面就是这样一层带 key 的 KeyedSubtree。
              KeyedSubtree(
                key: const ValueKey('camimg.moduleBar.slot'),
                child: portrait
                    ? Container(
                        key: const ValueKey('camimg.portraitBar'),
                        height: 72,
                        color: const Color(0xFF333333),
                      )
                    : ModuleBar(
                        items: moduleBarItems,
                        height: 72,
                        selected: selected,
                        expanded: expanded,
                        titleOf: (m) => titles[m]!,
                        iconOf: (_) => Icons.circle,
                        editedOf: edited.contains,
                        onTap: onTap,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 栏里每一格（文字）的横坐标。已经滑出屏幕的那几格不在里面。
  Map<String, double> xs(WidgetTester tester) => {
        for (final t in titles.values)
          if (find.text(t).evaluate().isNotEmpty)
            t: tester.getTopLeft(find.text(t)).dx,
      };

  double scrollOffset(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(
        of: find.byType(ModuleBar),
        matching: find.byType(Scrollable),
      ))
      .position
      .pixels;

  /// 把栏滑到最右，让靠后的模块露出来。
  Future<void> scrollToEnd(WidgetTester tester) async {
    await tester.drag(find.byType(ModuleBar), const Offset(-600, 0));
    await tester.pumpAndSettle();
  }

  group('位置不随状态变', () {
    testWidgets('面板收起再展开，靠后的模块一格都不动', (tester) async {
      var expanded = true;
      var selected = EditModule.presets;
      late StateSetter set;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, ss) {
            set = ss;
            return host(
              expanded: expanded,
              selected: selected,
              edited: const {},
              onTap: (m) => set(() {
                expanded = selected == m ? !expanded : true;
                selected = m;
              }),
            );
          },
        ),
      );
      await scrollToEnd(tester);
      final before = xs(tester);
      // 前提：确实滑走了——不然「位置不变」这条用例等于没测。
      expect(scrollOffset(tester), greaterThan(100));
      expect(before.containsKey('蒙版'), isTrue);

      // 第一下：面板收起。
      await tester.tap(find.text('蒙版'));
      await tester.pumpAndSettle();
      expect(xs(tester), before, reason: '收起面板时模块栏不许横移');

      // 第二下：面板展开。
      await tester.tap(find.text('蒙版'));
      await tester.pumpAndSettle();
      expect(xs(tester), before, reason: '展开面板时模块栏不许横移');
    });

    testWidgets('换选中项（面板一直开着）也不许横移', (tester) async {
      var selected = EditModule.presets;
      late StateSetter set;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, ss) {
            set = ss;
            return host(
              expanded: true,
              selected: selected,
              edited: const {},
              onTap: (m) => set(() => selected = m),
            );
          },
        ),
      );
      await scrollToEnd(tester);
      final before = xs(tester);
      await tester.tap(find.text('校准'));
      await tester.pumpAndSettle();
      expect(xs(tester), before, reason: '选中态只换颜色和字重，不许改宽度');
    });

    testWidgets('「已改动」小圆点出现时也不许横移', (tester) async {
      var edited = <EditModule>{};
      late StateSetter set;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, ss) {
            set = ss;
            return host(
              expanded: true,
              selected: EditModule.presets,
              edited: edited,
              onTap: (_) {},
            );
          },
        ),
      );
      await scrollToEnd(tester);
      final before = xs(tester);
      set(() => edited = {EditModule.history, EditModule.optics});
      await tester.pumpAndSettle();
      expect(xs(tester), before, reason: '标记点画在图标上方，不占横向空间');
    });
  });

  testWidgets('进出人像工作区（底栏整条换掉、元素必然重建）后回到原处', (tester) async {
    var portrait = false;
    late StateSetter set;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, ss) {
          set = ss;
          return host(
            expanded: true,
            selected: EditModule.presets,
            edited: const {},
            portrait: portrait,
            onTap: (_) {},
          );
        },
      ),
    );
    await scrollToEnd(tester);
    final before = xs(tester);
    final offsetBefore = scrollOffset(tester);

    // 进人像：模块栏被整条换掉，元素连滚动位置一起销毁。
    set(() => portrait = true);
    await tester.pumpAndSettle();
    expect(find.byType(ModuleBar), findsNothing);

    // 退出来：新的模块栏必须停在走之前那个位置，而不是退回最左边。
    set(() => portrait = false);
    await tester.pumpAndSettle();
    expect(scrollOffset(tester), closeTo(offsetBefore, 0.5));
    expect(xs(tester), before, reason: '回到编辑模块栏时不许回到开头');
  });

  testWidgets('窄屏 + 大字：列表照样滑得动、位置照样守得住', (tester) async {
    var expanded = true;
    var selected = EditModule.presets;
    late StateSetter set;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.35)),
        child: StatefulBuilder(
          builder: (context, ss) {
            set = ss;
            return host(
              expanded: expanded,
              selected: selected,
              edited: const {},
              width: 360,
              onTap: (m) => set(() {
                expanded = selected == m ? !expanded : true;
                selected = m;
              }),
            );
          },
        ),
      ),
    );
    await scrollToEnd(tester);
    final before = xs(tester);
    expect(before.containsKey('历史记录'), isTrue);
    await tester.tap(find.text('历史记录'));
    await tester.pumpAndSettle();
    expect(xs(tester), before);
    expect(tester.takeException(), isNull);
  });
}
