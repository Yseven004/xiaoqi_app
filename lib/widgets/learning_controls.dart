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

/// Phone sizes shared by the knowledge library and its management lists.
/// Keep the visual button size separate from the Material tap target.
abstract final class LearningPhone {
  static const gutter = 18.0;
  static const toolbar = 54.0;
  static const leading = 48.0;
  static const title = 18.0;
  static const section = 15.0;
  static const body = 14.0;
  static const label = 13.0;
  static const caption = 12.0;
  static const actionHeight = 26.0;
  static const actionRadius = 5.0;
  static const searchHeight = 40.0;
  static const rowHeight = 64.0;
  static const icon = 32.0;
  static const iconGap = 10.0;
}

class LearningAction extends StatelessWidget {
  const LearningAction(
    this.text,
    this.onPressed, {
    super.key,
    this.plus = false,
    this.large = false,
  });
  final String text;
  final VoidCallback? onPressed;
  final bool plus, large;
  @override
  Widget build(BuildContext context) {
    final tablet = isLearningTablet(context);
    return TextButton(
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 46),
      ),
      onPressed: onPressed,
      child: Container(
        constraints: BoxConstraints(
          minWidth: tablet ? 78 : 0,
          minHeight: tablet
              ? (large ? 48 : 40)
              : (large ? 36 : LearningPhone.actionHeight),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: large
              ? 22
              : plus
              ? 12
              : 14,
          vertical: 4,
        ),
        decoration: BoxDecoration(
          color: onPressed == null ? Colors.black38 : const Color(0xff252525),
          borderRadius: BorderRadius.circular(
            tablet ? 10 : (large ? 7 : LearningPhone.actionRadius),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (plus) ...[
              LearningGlyph(
                Mark.plus,
                size: tablet ? (large ? 16 : 14) : (large ? 13 : 10),
                color: Colors.white,
              ),
              SizedBox(width: large ? 9 : 6),
            ],
            Text(
              text,
              style: TextStyle(
                fontSize: tablet
                    ? (large ? 18 : 16)
                    : (large ? LearningPhone.body : LearningPhone.caption),
                color: Colors.white,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LearningSearch extends StatelessWidget {
  const LearningSearch({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    this.onChanged,
    this.outlined = false,
    this.onClear,
    this.expandClearTarget = false,
    this.textInputAction,
    this.fillColor,
  });

  final bool outlined;
  final VoidCallback? onClear;
  final bool expandClearTarget;
  final TextInputAction? textInputAction;
  final Color? fillColor;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final clear = onClear == null || controller.text.isEmpty
        ? null
        : IconButton(
            tooltip: '清除搜索',
            onPressed: onClear,
            style: expandClearTarget
                ? IconButton.styleFrom(
                    minimumSize: const Size.square(kMinInteractiveDimension),
                  )
                : null,
            icon: const LearningGlyph(Mark.close, size: 14),
          );
    final padding = outlined
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 7)
        : const EdgeInsets.fromLTRB(0, 10, 12, 10);
    if (!expandClearTarget) return _field(context, padding, clear);

    // Keep the border and the list below it stationary when the clear button
    // appears. Its touch target uses the space on either side of the field.
    const inset = (kMinInteractiveDimension - LearningPhone.searchHeight) / 2;
    return Stack(
      alignment: AlignmentDirectional.centerEnd,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: inset),
          child: _field(
            context,
            clear == null
                ? padding
                : padding.copyWith(right: kMinInteractiveDimension),
            null,
          ),
        ),
        ?clear,
      ],
    );
  }

  Widget _field(BuildContext context, EdgeInsets padding, Widget? suffix) =>
      TextField(
        textInputAction: textInputAction,
        controller: controller,
        focusNode: focusNode,
        onTapOutside: (_) => focusNode.unfocus(),
        onChanged: onChanged,
        style: TextStyle(
          fontSize: isLearningTablet(context) ? 18 : LearningPhone.body,
          color: const Color(0xff191919),
        ),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: TextStyle(
            fontSize: isLearningTablet(context) ? 18 : LearningPhone.body,
            color: const Color(0xff707070),
          ),
          contentPadding: padding,
          suffixIcon: suffix,
          prefixIconConstraints: isLearningTablet(context)
              ? const BoxConstraints(minWidth: 52, minHeight: 48)
              : BoxConstraints(
                  minWidth: outlined ? 36 : 40,
                  minHeight: LearningPhone.searchHeight,
                ),
          prefixIcon: const Center(
            widthFactor: 1,
            heightFactor: 1,
            child: LearningGlyph(Mark.search, color: Color(0xff595959)),
          ),
          filled: true,
          fillColor:
              fillColor ?? (outlined ? Colors.white : const Color(0xfff4f4f4)),
          enabledBorder: outlined
              ? OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xffdedee0)),
                )
              : null,
          focusedBorder: outlined
              ? OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xffa8a8ab)),
                )
              : null,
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
