import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/budgets/budget-bar-layout.dart';

const _style = TextStyle(fontSize: 12);

BarLabel _label(double x, String text) =>
    BarLabel(x: x, text: text, style: _style);

void main() {
  // The test font gives every glyph a square em, so a ten-character label is
  // 120 px wide and the numbers below can be read off directly.
  const scaler = TextScaler.noScaling;

  test('centres each count on its mark', () {
    final placed = layoutBarLabels(
      [_label(100, 'aaaa'), _label(400, 'bbbb'), _label(700, 'cccc')],
      800,
      scaler,
    );
    expect(placed, hasLength(3));
    for (final label in placed) {
      expect(label.left, closeTo(label.x - 24, 0.01));
    }
  });

  test('orders by place, not by the order it was given', () {
    // A saving budget can head under what it already has: the projection comes
    // before today's total and must be laid out first.
    final placed = layoutBarLabels(
      [_label(700, 'today'), _label(200, 'forecast')],
      800,
      scaler,
    );
    expect(placed.first.text, 'forecast');
    expect(placed.first.left, lessThan(placed.last.left));
  });

  test('pushes counts apart instead of letting them overlap', () {
    final placed = layoutBarLabels(
      [_label(300, 'aaaaaaaa'), _label(320, 'bbbbbbbb')],
      800,
      scaler,
    );
    expect(placed, hasLength(2));
    expect(placed[0].left + 96, lessThanOrEqualTo(placed[1].left));
  });

  test('keeps the first count and drops the rest when they do not fit', () {
    final placed = layoutBarLabels(
      [
        _label(100, 'aaaaaaaa'),
        _label(300, 'bbbbbbbb'),
        _label(500, 'cccccccc'),
      ],
      150,
      scaler,
    );
    expect(placed, hasLength(1), reason: 'two of 96 px plus a gap exceed 150');
    expect(placed.single.text, 'aaaaaaaa', reason: 'priority order is kept');
  });

  test('close counts never overlap, wherever they sit', () {
    // The case that broke: two figures a few pixels apart near the right edge.
    // A clamp to the bar's edge used to pull the second back on top of the first,
    // and nothing was readable.
    for (final near in [40.0, 120.0, 200.0, 290.0, 320.0, 340.0]) {
      for (final width in [300.0, 355.0, 400.0]) {
        final placed = layoutBarLabels(
          [_label(near, 'aaaaaaaa'), _label(near + 2, 'bbbbbbbb')],
          width,
          scaler,
        );
        expect(placed, hasLength(2), reason: 'both fit: $near on $width');
        final first = placed.firstWhere((l) => l.text == 'aaaaaaaa');
        final second = placed.firstWhere((l) => l.text == 'bbbbbbbb');
        final left = first.left <= second.left ? first : second;
        final right = identical(left, first) ? second : first;
        expect(left.left + 96, lessThanOrEqualTo(right.left + 0.01),
            reason: 'no overlap at $near on $width');
        expect(left.left, greaterThanOrEqualTo(-0.01));
        expect(right.left + 96, lessThanOrEqualTo(width + 0.01),
            reason: 'and still inside the bar');
      }
    }
  });

  test('three counts never overlap and never leave the bar', () {
    for (var width = 300.0; width <= 420; width += 20) {
      for (var a = 0.0; a <= width; a += 23) {
        for (var b = 0.0; b <= width; b += 31) {
          final placed = layoutBarLabels(
            [_label(a, 'aaaaaa'), _label(b, 'bbbbbb'), _label(width / 2, 'cccc')],
            width,
            scaler,
          );
          final rects = [
            for (final label in placed)
              [label.left, label.left + label.width(scaler)],
          ]..sort((x, y) => x[0].compareTo(y[0]));
          for (var i = 0; i < rects.length; i++) {
            expect(rects[i][0], greaterThanOrEqualTo(-0.01),
                reason: 'left edge, $a/$b on $width');
            expect(rects[i][1], lessThanOrEqualTo(width + 0.01),
                reason: 'right edge, $a/$b on $width');
            if (i > 0) {
              expect(rects[i][0], greaterThanOrEqualTo(rects[i - 1][1]),
                  reason: 'overlap, $a/$b on $width');
            }
          }
        }
      }
    }
  });

  test('never places a count outside the bar', () {
    for (final x in [0.0, 10.0, 390.0, 400.0]) {
      for (final width in [200.0, 400.0]) {
        final placed = layoutBarLabels([_label(x, 'aaaaaa')], width, scaler);
        expect(placed.single.left, greaterThanOrEqualTo(0));
        expect(
          placed.single.left + 72,
          lessThanOrEqualTo(width + 0.01),
          reason: 'left $x on a bar of $width',
        );
      }
    }
  });
}
