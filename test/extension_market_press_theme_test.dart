import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_ui.dart';
import 'package:xiaoqi_app/widgets/pi_press_theme.dart';

void main() {
  test(
    'press feedback is suppressed without overriding selected or keyboard states',
    () {
      const selected = Color(0xFF102344);
      const disabled = Color(0xFFEEDDCC);
      const focus = Color(0x33776655);
      final original = ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabled
              : states.contains(WidgetState.selected)
              ? selected
              : null,
        ),
        overlayColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused) ? focus : Colors.red,
        ),
        elevation: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered) ? 8 : 2,
        ),
      );
      final base = ThemeData(
        textButtonTheme: TextButtonThemeData(style: original),
      );
      final theme = PiPressTheme.data(base);
      expect(theme.highlightColor, Colors.transparent);
      expect(theme.hoverColor, Colors.transparent);
      expect(theme.splashFactory, NoSplash.splashFactory);
      expect(
        theme.textButtonTheme.style!.backgroundColor!.resolve({
          WidgetState.selected,
        }),
        selected,
      );
      expect(
        theme.textButtonTheme.style!.backgroundColor!.resolve({
          WidgetState.disabled,
        }),
        disabled,
      );
      expect(
        theme.textButtonTheme.style!.overlayColor!.resolve({
          WidgetState.focused,
        }),
        focus,
      );
      for (final effect in [WidgetState.pressed, WidgetState.hovered]) {
        expect(theme.textButtonTheme.style!.elevation!.resolve({effect}), 2);
        expect(theme.filledButtonTheme.style!.elevation!.resolve({effect}), 0);
        for (final overlay in [
          theme.textButtonTheme.style!.overlayColor,
          theme.iconButtonTheme.style!.overlayColor,
          theme.filledButtonTheme.style!.overlayColor,
          theme.outlinedButtonTheme.style!.overlayColor,
          theme.elevatedButtonTheme.style!.overlayColor,
          theme.segmentedButtonTheme.style!.overlayColor,
          theme.tabBarTheme.overlayColor,
          theme.switchTheme.overlayColor,
          theme.checkboxTheme.overlayColor,
          theme.radioTheme.overlayColor,
          theme.datePickerTheme.dayOverlayColor,
          theme.datePickerTheme.yearOverlayColor,
          theme.datePickerTheme.confirmButtonStyle!.overlayColor,
          theme.timePickerTheme.cancelButtonStyle!.overlayColor,
        ]) {
          expect(
            overlay!.resolve({effect, WidgetState.selected}),
            Colors.transparent,
          );
          expect(overlay.resolve({WidgetState.focused})?.a, greaterThan(0));
        }
        expect(original.overlayColor!.resolve({effect}), Colors.red);
      }
    },
  );

  testWidgets(
    'shared market controls honor the local press theme and keep normal behavior outside',
    (tester) async {
      var calls = 0;
      void tap() => calls++;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                marketDialogButton('原界面', tap, primary: true),
                PiPressTheme(
                  child: Column(
                    children: [
                      marketDialogButton('确认', tap, primary: true),
                      marketRowButton('重试', tap),
                      FilledButton(onPressed: tap, child: const Text('保存')),
                      marketButton('不可用', null),
                    ],
                  ),
                ),
                Builder(
                  builder: (context) => Theme(
                    data: PiPressTheme.data(marketTheme(context)),
                    child: marketDialogButton('选择', tap, selected: true),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      InkWell ink(String label) => tester.widget<InkWell>(
        find
            .ancestor(of: find.text(label), matching: find.byType(InkWell))
            .first,
      );
      final outside = ink('原界面');
      expect(
        outside.overlayColor!.resolve({WidgetState.pressed})?.a,
        greaterThan(0),
      );
      for (final label in ['确认', '重试', '保存', '选择']) {
        final inside = ink(label);
        expect(inside.splashFactory, NoSplash.splashFactory);
        expect(
          inside.overlayColor!.resolve({WidgetState.pressed}),
          Colors.transparent,
        );
        expect(
          inside.overlayColor!.resolve({WidgetState.hovered}),
          Colors.transparent,
        );
        expect(
          inside.overlayColor!.resolve({WidgetState.focused})?.a,
          greaterThan(0),
        );
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(ink('不可用').onTap, isNull);
      expect(calls, 4);
    },
  );
}
