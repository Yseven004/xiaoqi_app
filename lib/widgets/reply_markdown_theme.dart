import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

TextStyle replyBodyStyle(BuildContext context) => TextStyle(
  color: Theme.of(context).brightness == Brightness.dark
      ? Theme.of(context).colorScheme.onSurface
      : const Color(0xFF303134),
  fontFamily: 'NotoSerifCJKSC',
  fontSize: 16,
  height: 1.65,
);

const replyMarkdownStyle = GptMarkdownStyleSheet(
  heading: HeadingStyle(
    padding: EdgeInsets.only(top: 12, bottom: 4),
    showDivider: false,
  ),
  link: LinkStyle(decoration: TextDecoration.none, fontWeight: FontWeight.w500),
  inlineCode: InlineCodeStyle(
    color: Color(0xFF303134),
    backgroundColor: Color(0xFFF2F2F2),
    borderColor: Colors.transparent,
    borderWidth: 0,
    borderRadius: Radius.circular(4),
    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
  ),
  list: ListStyle(indent: 20, gapAfterMarker: 8),
  blockQuote: BlockQuoteStyle(
    barWidth: 3,
    barColor: Color(0xFFD5D8DE),
    backgroundColor: Color(0xFFF7F7F8),
    padding: EdgeInsetsDirectional.only(start: 12, end: 10, top: 7, bottom: 7),
    margin: EdgeInsets.symmetric(vertical: 6),
    textStyle: TextStyle(color: Color(0xFF555B62), height: 1.5),
  ),
  codeBlock: CodeBlockStyle(
    backgroundColor: Color(0xFFF2F2F2),
    borderColor: Color(0xFFE5E6E8),
    borderWidth: 1,
    borderRadius: Radius.circular(8),
    padding: EdgeInsets.all(12),
    fontSize: 14,
    textColor: Color(0xFF303134),
    showLanguageLabel: false,
    showCopyButton: false,
    highlightWhileStreaming: false,
  ),
  latex: LatexStyle(
    padding: EdgeInsets.symmetric(vertical: 4),
    scrollBlockHorizontally: true,
  ),
  hr: HrStyle(
    thickness: 1,
    color: Color(0x1F303134),
    padding: EdgeInsets.symmetric(vertical: 8),
  ),
);

ThemeData replyMarkdownTheme(ThemeData parentTheme) {
  final ink = parentTheme.brightness == Brightness.dark
      ? parentTheme.colorScheme.onSurface
      : const Color(0xFF303134);
  return parentTheme.copyWith(
    extensions: [
      GptMarkdownThemeData(
        brightness: parentTheme.brightness,
        h1: TextStyle(
          color: ink,
          fontSize: 21,
          fontWeight: FontWeight.w600,
          height: 1.35,
        ),
        h2: TextStyle(
          color: ink,
          fontSize: 19,
          fontWeight: FontWeight.w600,
          height: 1.35,
        ),
        h3: TextStyle(
          color: ink,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
        h4: TextStyle(
          color: ink,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
        h5: TextStyle(
          color: ink,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
        h6: TextStyle(
          color: ink,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
        linkColor: parentTheme.colorScheme.primary,
        autoAddDividerLineAfterH1: false,
      ),
    ],
  );
}
