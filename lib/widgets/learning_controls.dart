import 'package:flutter/material.dart';

import 'learning_glyph.dart';

/// Local interaction styles shared by the library, notes, and their overlays.
/// Leave the window metrics, text scaling and keyboard insets untouched.
class LearningTheme extends StatelessWidget {
  const LearningTheme({super.key, required this.child});
  final Widget child;

  static final _pressed = WidgetStateProperty.resolveWith<Color?>(
    (states) =>
        states.contains(WidgetState.pressed) ? Colors.transparent : null,
  );

  static ButtonStyle _quiet(ButtonStyle? base) => (base ?? const ButtonStyle())
      .copyWith(splashFactory: NoSplash.splashFactory, overlayColor: _pressed);

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final menuText = base.textTheme.bodyMedium!.copyWith(
      fontSize: isLearningTablet(context) ? 16 : 14,
      fontWeight: FontWeight.w500,
      color: Color(0xff202020),
    );
    return Theme(
      data: base.copyWith(
        splashFactory: NoSplash.splashFactory,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        iconButtonTheme: IconButtonThemeData(
          style: _quiet(base.iconButtonTheme.style).copyWith(
            minimumSize: isLearningTablet(context)
                ? const WidgetStatePropertyAll(Size.square(48))
                : null,
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: _quiet(base.textButtonTheme.style),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: _quiet(base.filledButtonTheme.style),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: _quiet(base.outlinedButtonTheme.style),
        ),
        checkboxTheme: base.checkboxTheme.copyWith(overlayColor: _pressed),
        listTileTheme: base.listTileTheme.copyWith(
          minTileHeight: 48,
          horizontalTitleGap: 12,
        ),
        dividerTheme: base.dividerTheme.copyWith(
          color: const Color(0xffe6e6e6),
          thickness: .7,
        ),
        popupMenuTheme: PopupMenuThemeData(
          position: PopupMenuPosition.under,
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
            side: BorderSide(color: Color(0xffdedede)),
          ),
          menuPadding: const EdgeInsets.symmetric(vertical: 5),
          labelTextStyle: WidgetStatePropertyAll(menuText),
          textStyle: menuText,
        ),
      ),
      child: child,
    );
  }
}

const learningMenuBounds = BoxConstraints(minWidth: 168, maxWidth: 280);

bool isLearningTablet(BuildContext context) =>
    MediaQuery.sizeOf(context).shortestSide >= 600;

/// Additional page inset, on top of each control's existing 18–21 dp gutter.
double learningInset(BuildContext context) => isLearningTablet(context)
    ? (MediaQuery.sizeOf(context).width * .05 - 20).clamp(12.0, 36.0)
    : 0;

class LearningInset extends StatelessWidget {
  const LearningInset({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: learningInset(context)),
    child: child,
  );
}

class LearningSearch extends StatelessWidget {
  const LearningSearch({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focusNode,
    onTapOutside: (_) => focusNode.unfocus(),
    onChanged: onChanged,
    style: TextStyle(
      fontSize: isLearningTablet(context) ? 18 : 14,
      color: const Color(0xff191919),
    ),
    decoration: InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: TextStyle(
        fontSize: isLearningTablet(context) ? 18 : 14,
        color: const Color(0xff707070),
      ),
      contentPadding: const EdgeInsets.fromLTRB(0, 10, 12, 10),
      prefixIconConstraints: isLearningTablet(context)
          ? const BoxConstraints(minWidth: 52, minHeight: 48)
          : const BoxConstraints(minWidth: 40, minHeight: 40),
      prefixIcon: const Center(
        widthFactor: 1,
        heightFactor: 1,
        child: LearningGlyph(Mark.search, color: Color(0xff595959)),
      ),
      filled: true,
      fillColor: const Color(0xfff4f4f4),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

Future<T?> showLearningSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
}) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  isScrollControlled: isScrollControlled,
  backgroundColor: Colors.white,
  elevation: 0,
  barrierColor: const Color(0x53000000),
  constraints: BoxConstraints(maxWidth: isScrollControlled ? 720 : 480),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
  ),
  clipBehavior: Clip.antiAlias,
  builder: (_) => LearningTheme(
    child: ListTileTheme.merge(
      minTileHeight: isLearningTablet(context) ? 54 : 48,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      titleTextStyle: Theme.of(context).textTheme.bodyLarge?.copyWith(
        fontSize: isLearningTablet(context) ? 17 : 15,
        color: const Color(0xff202020),
      ),
      child: Builder(builder: builder),
    ),
  ),
);

Future<T?> showLearningDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showDialog<T>(
  context: context,
  barrierColor: const Color(0x53000000),
  builder: (_) => LearningTheme(child: Builder(builder: builder)),
);

PopupMenuItem<T> learningMenuChoice<T>({
  required T? value,
  required bool checked,
  required Widget child,
}) => PopupMenuItem<T>(
  value: value,
  child: Semantics(
    checked: checked,
    child: Row(
      children: [
        Expanded(child: child),
        if (checked) const LearningGlyph(Mark.check, size: 18),
      ],
    ),
  ),
);
