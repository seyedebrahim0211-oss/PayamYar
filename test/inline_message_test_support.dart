import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/screens/message_interactions.dart';

Offset inlineMessagePosition(WidgetTester tester, String token) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(
      of: find.byType(InteractiveMessageText),
      matching: find.byType(RichText),
    ),
  );
  final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final start = text.indexOf(token);
  expect(start, isNonNegative);
  final box = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + token.length),
      )
      .first;
  return paragraph.localToGlobal(box.toRect().center);
}
