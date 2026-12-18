import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/widgets/home_composer_menu.dart';

void main() {
  final panel = find.byKey(const ValueKey('home-composer-capability-panel'));
  final search = find.byKey(const ValueKey('composer-menu-search'));
  const editor = Key('editor');
  final list = find.descendant(of: panel, matching: find.byType(ListView));

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(480, 1000),
    double scale = 1,
    bool dark = false,
    String title = '资料',
    String detail = '日常周报与项目复盘',
    ComposerMenuStyle style = ComposerMenuStyle.standard,
    ValueChanged<String>? select,
    ValueChanged<bool>? focus,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final portal = OverlayPortalController()..show();
    int? expanded;
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: Scaffold(
              resizeToAvoidBottomInset: false,
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: size.width - 32,
                  child: OverlayPortal.overlayChildLayoutBuilder(
                    controller: portal,
                    overlayChildBuilder: (context, layout) => StatefulBuilder(
                      builder: (context, rebuild) {
                        void pick(String name) {
                          select?.call(name);
                          portal.hide();
                        }

                        List<ComposerMenuItem> children(int i) => List.generate(
                          7,
                          (j) => ComposerMenuItem(
                            id: 'child-$i-$j',
                            title: '第$i本的第$j篇',
                            art: const Icon(Icons.article),
                            select: () => pick('child-$i-$j'),
                          ),
                        );
                        return ComposerMenuPanel(
                          host: ComposerMenuHost(
                            layout: layout,
                            style: style,
                            close: portal.hide,
                            onSearchFocus: focus,
                          ),
                          title: title,
                          groups: [
                            ComposerMenuGroup('笔记本', [
                              for (var i = 0; i < 8; i++)
                                ComposerMenuItem(
                                  id: 'book-$i',
                                  title: '笔记本$i',
                                  detail: detail,
                                  art: const Icon(Icons.menu_book),
                                  select: () => pick('book-$i'),
                                  expand: title != '资料'
                                      ? null
                                      : () => rebuild(
                                          () => expanded = expanded == i
                                              ? null
                                              : i,
                                        ),
                                  children: expanded == i ? children(i) : null,
                                ),
                            ]),
                            ComposerMenuGroup('知识库', [
                              for (var i = 0; i < 5; i++)
                                ComposerMenuItem(
                                  id: 'base-$i',
                                  title: '知识库$i',
                                  art: const Icon(Icons.book),
                                  select: () => pick('base-$i'),
                                ),
                            ]),
                          ],
                          searchGroups: [
                            ComposerMenuGroup('笔记', [
                              for (var i = 0; i < 8; i++) ...children(i),
                            ], parent: '笔记本'),
                          ],
                        );
                      },
                    ),
                    child: const SizedBox(key: editor, height: 112),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final handle = find.byKey(const ValueKey('composer-menu-handle'));
  for (final phone in [true, false]) {
    for (final menu in ['学习任务', '快捷操作', '资料']) {
      testWidgets('${phone ? '手机' : '平板'} $menu 仅拉手调高、说明横滑、列表竖滑', (
        tester,
      ) async {
        String? selected;
        final style = !phone
            ? ComposerMenuStyle.standard
            : switch (menu) {
                '学习任务' => ComposerMenuStyle.phoneTasks,
                '快捷操作' => ComposerMenuStyle.phoneTools,
                _ => ComposerMenuStyle.standard,
              };
        await open(
          tester,
          size: phone ? const Size(360, 804) : const Size(800, 1280),
          style: style,
          title: menu,
          select: (id) => selected = id,
          detail: '这是需要在一行内左右滑动才能读完的说明。' * 5,
        );
        final initial = tester.getRect(panel);
        final row = find.byKey(const ValueKey('book-0'));
        final detail = find.descendant(
          of: row,
          matching: find.byType(SingleChildScrollView),
        );
        final name = tester.getRect(find.text('笔记本0'));
        final second = tester.getRect(find.text('笔记本1'));
        final other = find.descendant(
          of: find.byKey(const ValueKey('book-1')),
          matching: find.textContaining('这是'),
        );
        final content = find.descendant(
          of: row,
          matching: find.textContaining('这是'),
        );
        final original = tester.getRect(content);
        final neighbor = tester.getRect(other);
        final v = tester.widget<ListView>(list).controller!;
        expect(
          second.center.dy - name.center.dy,
          phone && menu == '快捷操作' ? 40 : 48,
        );
        expect(tester.widget<Text>(content).maxLines, 1);
        expect(original.center.dy, closeTo(name.center.dy, .1));
        await tester.drag(detail, const Offset(-96, 2));
        await tester.pumpAndSettle();
        expect(tester.getRect(content).left, lessThan(original.left));
        expect(tester.getRect(other), neighbor);
        expect(tester.getRect(find.text('笔记本0')), name);
        expect(v.offset, 0);
        expect(selected, isNull);
        await tester.drag(detail, const Offset(180, 0));
        await tester.pumpAndSettle();
        expect(tester.getRect(content), original);
        await tester.drag(detail, const Offset(2, -95));
        await tester.pumpAndSettle();
        expect(v.offset, greaterThan(0));
        expect(tester.getRect(panel), initial);
        await tester.drag(list, const Offset(0, -1800));
        await tester.pumpAndSettle();
        expect(v.offset, closeTo(v.position.maxScrollExtent, .01));
        await tester.drag(list, const Offset(0, -150));
        await tester.pumpAndSettle();
        expect(tester.getRect(panel), initial);
        v.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.drag(handle, const Offset(0, -130));
        await tester.pumpAndSettle();
        final expanded = tester.getRect(panel);
        expect(expanded.height, greaterThan(initial.height + 80));
        expect(expanded.bottom, initial.bottom);
        expect(v.offset, 0);
        await tester.drag(list, const Offset(0, 190));
        await tester.pumpAndSettle();
        expect(tester.getRect(panel), expanded);
        await tester.drag(handle, const Offset(0, 320));
        await tester.pumpAndSettle();
        expect(tester.getRect(panel), initial);
        expect(selected, isNull);
        await tester.tap(detail);
        await tester.pumpAndSettle();
        expect(selected, 'book-0');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('首屏最多五个，查看全部保留展开、返回位置、单点插入和半屏上限', (tester) async {
    String? selected;
    await open(tester, select: (id) => selected = id);
    final bounds = tester.getRect(panel);
    expect(bounds.height, closeTo(350, 1));
    expect(bounds.top, greaterThanOrEqualTo(500));
    expect(bounds.width, tester.getSize(find.byKey(editor)).width);
    expect(bounds.bottom, tester.getTopLeft(find.byKey(editor)).dy - 8);
    expect(find.text('查看全部'), findsOneWidget);
    expect(find.text('笔记本5'), findsNothing);
    await tester.tap(find.byTooltip('展开笔记本0'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(find.byTooltip('收起笔记本0'), findsOneWidget);
    expect(find.text('第0本的第0篇'), findsOneWidget);
    expect(tester.getRect(panel), bounds);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('全部笔记本'), findsOneWidget);
    expect(find.byTooltip('收起笔记本0'), findsOneWidget);
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    expect(find.text('资料'), findsOneWidget);
    await tester.drag(list, const Offset(0, -191));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('查看全部 7 项'));
    await tester.pumpAndSettle();
    expect(find.text('第0本的第6篇'), findsOneWidget);
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    expect(find.text('资料'), findsOneWidget);
    await tester.drag(list, const Offset(0, 380));
    await tester.pumpAndSettle();
    await tester.tap(find.text('笔记本0'));
    await tester.pumpAndSettle();
    expect(selected, 'book-0');
    expect(panel, findsNothing);
  });

  testWidgets('全部页能直接选子项，搜索定位未展示的笔记，收键盘保留非空输入', (tester) async {
    String? selected;
    await open(tester, select: (id) => selected = id);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索笔记本'));
    await tester.pumpAndSettle();
    expect(search, findsOneWidget);
    expect(panel, findsNothing);
    tester.view.viewInsets = const FakeViewPadding(bottom: 318);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(search).dy, closeTo(670, .1));
    await tester.enterText(find.byType(TextField), '第7本的第6篇');
    await tester.pumpAndSettle();
    expect(find.text('知识库'), findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('第7本的第6篇'), findsNWidgets(2));
    await tester.tap(
      find.descendant(of: panel, matching: find.text('第7本的第6篇')),
    );
    await tester.pumpAndSettle();
    expect(selected, 'child-7-6');
    expect(search, findsNothing);
  });

  testWidgets('空搜索收键盘时失焦，后续布局不重新聚焦，点空白退出', (tester) async {
    final events = <bool>[];
    await open(tester, focus: events.add);
    await tester.tap(find.byTooltip('搜索资料'));
    await tester.pumpAndSettle();
    expect(events.last, true);
    tester.view.viewInsets = const FakeViewPadding(bottom: 270);
    await tester.pumpAndSettle();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    expect(events, [true, false]);
    tester.view.physicalSize = const Size(390, 790);
    await tester.pumpAndSettle();
    expect(events, [true, false]);
    await tester.tapAt(const Offset(10, 42));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
  });

  testWidgets('横屏、大字和深色模式仍能滚动并选择，五项时隐藏查看全部', (tester) async {
    String? selected;
    await open(
      tester,
      size: const Size(690, 330),
      scale: 1.7,
      dark: true,
      select: (id) => selected = id,
    );
    await tester.drag(list, const Offset(0, -1410));
    await tester.pumpAndSettle();
    expect(find.text('知识库4').hitTestable(), findsOneWidget);
    expect(find.text('查看全部').hitTestable(), findsNothing);
    await tester.tap(find.text('知识库4'));
    await tester.pumpAndSettle();
    expect(selected, 'base-4');
    expect(tester.takeException(), isNull);
  });

  test('常用顺序按次数和最近一次选择排序，未用项目保持原顺序', () {
    final entries = List.generate(
      7,
      (i) => ComposerMenuItem(
        id: '$i',
        title: '$i',
        art: const SizedBox(),
        select: () {},
      ),
    );
    expect(
      frequentMenuItems(entries, ['5', '4', '1', '4', '9']).map((i) => i.id),
      ['4', '5', '1', '0', '2', '3', '6'],
    );
  });
}
