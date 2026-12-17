import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/stretches.dart';

const eps = 1e-9;

List<double> pts(List<num> xs) => [for (final x in xs) x.toDouble()];
List<int> ints(Object? xs) => [for (final x in xs as List) x as int];
List<Span> sp(List<List<num>> xs) => [
  for (final x in xs) (from: x[0].toDouble(), to: x[1].toDouble()),
];

/// A horizontal straight stroke at [y] from x = 0 to [length], a point
/// every 50 px.
List<double> straight(double length, [double y = 300]) => [
  for (var x = 0.0; x <= length; x += 50) ...[x, y],
];

double segDist(Offset p, Offset a, Offset b) {
  final d = b - a;
  final len2 = d.dx * d.dx + d.dy * d.dy;
  var t = len2 == 0 ? 0.0 : ((p - a).dx * d.dx + (p - a).dy * d.dy) / len2;
  t = t.clamp(0.0, 1.0);
  return (p - (a + d * t)).distance;
}

/// Least distance from [p] to the polyline [flat] (`[x0, y0, …]`).
double polyDist(Offset p, List<double> flat) {
  if (flat.length == 2) return (Offset(flat[0], flat[1]) - p).distance;
  var best = double.infinity;
  for (var i = 2; i + 1 < flat.length; i += 2) {
    best = min(
      best,
      segDist(
        p,
        Offset(flat[i - 2], flat[i - 1]),
        Offset(flat[i], flat[i + 1]),
      ),
    );
  }
  return best;
}

/// The remaining pieces of [runs] as cut marks `[p0, q0, p1, q1, …]`.
List<int> complement(List<int> runs) {
  final out = <int>[];
  var at = 0;
  for (var k = 0; k + 1 < runs.length; k += 2) {
    if (runs[k] > at) out.addAll([at, runs[k]]);
    at = runs[k + 1];
  }
  if (at < maxMarks) out.addAll([at, maxMarks]);
  return out;
}

/// One Eraser step on a stroke with erased [parts] (plan Algorithm: Erase
/// step, rounded branch): the newly erased runs.
List<int> cut(
  List<double> points,
  List<int> parts,
  Offset a,
  Offset b,
  double c,
) {
  final l = lineLength(points);
  return roundOut(
    clip(withinReach(a, b, c, points), remaining(parts, const [], l)),
    l,
  );
}

/// Merged union of [spans], each widened by [by] at both ends.
List<Span> widened(List<Span> spans, double by) {
  final s = [for (final x in spans) (from: x.from - by, to: x.to + by)]
    ..sort((x, y) => x.from.compareTo(y.from));
  final out = <Span>[];
  for (final x in s) {
    if (out.isNotEmpty && x.from <= out.last.to) {
      out.last = (from: out.last.from, to: max(out.last.to, x.to));
    } else {
      out.add(x);
    }
  }
  return out;
}

/// FR-18, FR-23 (Q26) for [splitErased] of a stroke whose board shows
/// [runs] and [exact] erased, cut at point [a]: each part loses at least
/// what the board showed erased of it, and nothing farther than [bound]
/// (whole-stroke length, part length) from [origin], the line within
/// cutting distance of the eraser paths (measured along the whole line).
void checkSplit(
  List<double> points,
  int a,
  List<int> runs,
  List<Span> exact,
  List<Span> origin,
  double Function(double whole, double part) bound,
) {
  final l = lineLength(points);
  final cum = cumulative(points);
  final l1 = cum[a - 1];
  final p1 = points.sublist(0, 2 * a);
  final p2 = points.sublist(2 * (a - 1));
  expect(lineLength(p1), l1);
  final l2 = lineLength(p2);
  final r = splitErased(runs, exact, points, a);
  final shown = [...spansOf(runs, l), ...exact];
  for (final (part, lp, offset, got, whole) in [
    (0, l1, 0.0, r.first, r.firstWhole),
    (1, l2, l1, r.second, r.secondWhole),
  ]) {
    final reason = 'part ${part + 1}';
    if (lp == 0) {
      expect(got, isEmpty, reason: reason);
      final at = offset;
      expect(
        whole,
        shown.any((s) => s.from <= at + eps && s.to >= at - eps),
        reason: reason,
      );
      continue;
    }
    expect(whole, sameInts(got, [0, maxMarks]), reason: reason);
    // Runs well-formed: sorted, positive, not meeting, within the marks.
    for (var k = 0; k + 1 < got.length; k += 2) {
      expect(got[k] < got[k + 1], isTrue, reason: reason);
      if (k > 0) expect(got[k] > got[k - 1], isTrue, reason: reason);
    }
    if (got.isNotEmpty) {
      expect(got.first >= 0 && got.last <= maxMarks, isTrue, reason: reason);
    }
    final erased = [
      for (final s in spansOf(got, lp))
        (from: s.from + offset, to: s.to + offset),
    ];
    // Gaps only widen: what the board showed erased of the part stays erased.
    for (final s in shown) {
      final f = max(s.from, offset), t = min(s.to, offset + lp);
      if (t - f <= 1e-6) continue;
      expect(
        erased.any((e) => e.from <= f + 1e-6 && e.to >= t - 1e-6),
        isTrue,
        reason: '$reason keeps $s erased, got $erased',
      );
    }
    // Nothing farther than the bound from the line the eraser reached.
    final b = bound(l, lp);
    expect(b <= 20 + eps, isTrue);
    final allowed = widened(origin, b + 1e-6);
    for (final e in erased) {
      expect(
        allowed.any((u) => u.from <= e.from && u.to >= e.to),
        isTrue,
        reason: '$reason erased $e beyond $origin by more than $b',
      );
    }
  }
}

bool sameInts(List<int> a, List<int> b) =>
    a.length == b.length &&
    [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

/// A random walk of up to 300 points rounded to 0.1 px like a drawn stroke,
/// some steps of length 0; under 10,000 px.
List<double> randomStroke(Random rnd) {
  double r(double v) => (v * 10).round() / 10;
  var x = 500.0, y = 500.0;
  final out = [x, y];
  final n = 2 + rnd.nextInt(299);
  for (var i = 1; i < n; i++) {
    if (rnd.nextInt(10) > 0) {
      final angle = rnd.nextDouble() * 2 * pi;
      final step = rnd.nextDouble() * 30;
      x = r(x + step * cos(angle));
      y = r(y + step * sin(angle));
    }
    out.addAll([x, y]);
  }
  return out;
}

void main() {
  final cases =
      jsonDecode(File('protocol/cases.json').readAsStringSync())
          as Map<String, dynamic>;

  group('shared cases (protocol/cases.json)', () {
    for (final c
        in (cases['lineLength'] as List).cast<Map<String, dynamic>>()) {
      final points = pts((c['points'] as List).cast<num>());
      final expected = (c['length'] as num).toDouble();
      test('lineLength of ${points.length ~/ 2} points is $expected', () {
        expect(lineLength(points), expected);
        final cum = cumulative(points);
        expect(cum.length, points.length ~/ 2);
        expect(cum.first, 0);
        expect(cum.last, expected);
      });
    }

    final parts = cases['parts'] as Map<String, dynamic>;
    for (final c
        in (parts['wellFormed'] as List).cast<Map<String, dynamic>>()) {
      final entry = c['entry'] as String;
      test('well-formed ${jsonEncode(entry)}', () {
        final d = decodeParts(entry);
        expect(d, isNotNull);
        if (c['whole'] == true) {
          expect(d!.whole, isTrue);
          expect(d.runs, isEmpty);
        } else {
          expect(d!.whole, isFalse);
          expect(d.runs, ints(c['runs']));
          expect(partsFit(d.runs, 1), c['fits']);
          expect(partsFit(d.runs, 0), isFalse); // a line of length 0
        }
      });
    }
    for (final entry in (parts['malformed'] as List).cast<String>()) {
      test('malformed ${jsonEncode(entry)}', () {
        expect(decodeParts(entry), isNull);
      });
    }
    for (final c in (cases['encode'] as List).cast<Map<String, dynamic>>()) {
      final runs = ints(c['runs']);
      test('encode $runs', () {
        expect(encodeRuns(runs), c['entry']);
        final d = decodeParts(c['entry'] as String)!;
        expect(d.whole, isFalse);
        expect(d.runs, runs);
      });
    }
    for (final c in (cases['union'] as List).cast<Map<String, dynamic>>()) {
      final a = ints(c['a']), b = ints(c['b']), u = ints(c['union']);
      test('union $a $b', () {
        expect(unionRuns(a, b), u);
        expect(unionRuns(b, a), u);
        expect(unionRuns(unionRuns(a, b), b), u);
        expect(unionRuns(u, a), u);
      });
    }
    for (final c in (cases['minus'] as List).cast<Map<String, dynamic>>()) {
      final a = ints(c['a']), b = ints(c['b']);
      test('minus $a $b', () => expect(minusRuns(a, b), ints(c['minus'])));
    }
  });

  group('runs', () {
    test('arguments are not changed', () {
      final a = [0, 2, 10, 12], b = [1, 3];
      unionRuns(a, b);
      minusRuns(a, b);
      expect(a, [0, 2, 10, 12]);
      expect(b, [1, 3]);
    });
    test('partsFit needs a run, marks within 1000, a line', () {
      expect(partsFit(const [], 10), isFalse);
      expect(partsFit(const [0, 1000], 10), isTrue);
      expect(partsFit(const [999, 1001], 10), isFalse);
      expect(partsFit(const [0, 1], 0), isFalse);
    });
    test('encodeRuns of no runs is refused ("" means the whole stroke)', () {
      expect(() => encodeRuns(const []), throwsArgumentError);
    });
  });

  group('withinReach', () {
    final line = pts([0, 0, 100, 0]);
    test('press on a straight section, d = 0', () {
      expect(
        withinReach(const Offset(50, 0), const Offset(50, 0), 5, line),
        sp([
          [45, 55],
        ]),
      );
    });
    test('press on a straight section, 0 < d < c', () {
      expect(
        withinReach(const Offset(50, 3), const Offset(50, 3), 5, line),
        sp([
          [46, 54],
        ]),
      );
    });
    test('press at d = c reaches one point: nothing (FR-4)', () {
      expect(
        withinReach(const Offset(50, 5), const Offset(50, 5), 5, line),
        isEmpty,
      );
      expect(
        withinReach(const Offset(50, -5), const Offset(50, -5), 5, line),
        isEmpty,
      );
    });
    test('press farther than c: nothing', () {
      expect(
        withinReach(const Offset(50, 6), const Offset(50, 6), 5, line),
        isEmpty,
      );
    });
    test('press beyond an end', () {
      expect(
        withinReach(const Offset(-3, 0), const Offset(-3, 0), 5, line),
        sp([
          [0, 2],
        ]),
      );
      expect(
        withinReach(const Offset(104, 3), const Offset(104, 3), 5, line),
        isEmpty,
      ); // only the end point, at exactly c
    });
    test('press at a vertex', () {
      final l = pts([0, 0, 100, 0, 100, 100]);
      expect(
        withinReach(const Offset(100, 0), const Offset(100, 0), 5, l),
        sp([
          [95, 105],
        ]),
      );
    });
    test('press across a turn', () {
      final l = pts([0, 0, 100, 0, 100, 100]);
      expect(
        withinReach(const Offset(97, 3), const Offset(97, 3), 5, l),
        sp([
          [93, 107],
        ]),
      );
    });
    test('a coil cut in several places', () {
      final coil = pts([0, 0, 100, 0, 100, 5, 0, 5, 0, 10, 100, 10]);
      expect(
        withinReach(const Offset(50, 5), const Offset(50, 5), 13, coil),
        sp([
          [38, 62],
          [142, 168],
          [248, 272],
        ]),
      );
    });
    test('a zero-length segment adds nothing', () {
      final l = pts([0, 0, 50, 0, 50, 0, 100, 0]);
      expect(
        withinReach(const Offset(50, 0), const Offset(50, 0), 5, l),
        sp([
          [45, 55],
        ]),
      );
      expect(cumulative(l), [0, 50, 50, 100]);
    });
    test('a stroke of one point has no line', () {
      expect(
        withinReach(const Offset(5, 5), const Offset(5, 5), 5, pts([5, 5])),
        isEmpty,
      );
      expect(
        withinReach(
          const Offset(5, 5),
          const Offset(5, 5),
          5,
          pts([5, 5, 5, 5]),
        ),
        isEmpty,
      );
    });
    test('a drag along the line', () {
      expect(
        withinReach(const Offset(20, 3), const Offset(60, 3), 5, line),
        sp([
          [16, 64],
        ]),
      );
    });
    test('a drag across the line', () {
      expect(
        withinReach(const Offset(50, -20), const Offset(50, 20), 5, line),
        sp([
          [45, 55],
        ]),
      );
    });
    test('a drag parallel at exactly c erases its length (inclusive)', () {
      expect(
        withinReach(const Offset(20, 5), const Offset(60, 5), 5, line),
        sp([
          [20, 60],
        ]),
      );
    });
    test('a drag ending exactly at c: nothing', () {
      expect(
        withinReach(const Offset(50, 5), const Offset(50, 40), 5, line),
        isEmpty,
      );
    });
  });

  group('rounding, spans, pieces', () {
    test('roundOut moves each end outward to a mark, then unions', () {
      expect(
        roundOut(
          sp([
            [45, 55],
          ]),
          100,
        ),
        [450, 550],
      );
      expect(
        roundOut(
          sp([
            [5, 7],
          ]),
          1000,
        ),
        [5, 7],
      ); // on marks: not moved
      expect(
        roundOut(
          sp([
            [5.2, 6.8],
          ]),
          1000,
        ),
        [5, 7],
      );
      expect(
        roundOut(
          sp([
            [1.05, 1.06],
            [1.07, 1.08],
          ]),
          1000,
        ),
        [1, 2],
      );
      expect(
        roundOut(
          sp([
            [1.5, 2],
            [2, 2.5],
          ]),
          1000,
        ),
        [1, 3],
      );
      expect(
        roundOut(
          sp([
            [0, 0.5],
            [999.5, 1000],
          ]),
          1000,
        ),
        [0, 1, 999, 1000],
      );
      expect(roundOut(const [], 1000), isEmpty);
    });
    test('roundOut always covers at least one stretch', () {
      expect(
        roundOut(
          sp([
            [3, 3 + 2e-9],
          ]),
          1000,
        ),
        [3, 4],
      );
      expect(
        roundOut(
          sp([
            [1000 - 2e-9, 1000],
          ]),
          1000,
        ),
        [999, 1000],
      );
      // Degenerate spans still erase one stretch, within the marks.
      for (final (s, runs) in [
        ((from: 3.0, to: 3.0), [3, 4]),
        ((from: 1000.0, to: 1000.0), [999, 1000]),
        ((from: 999.5, to: 1000.5), [999, 1000]),
        ((from: -0.5, to: 0.5), [0, 1]),
      ]) {
        expect(roundOut([s], 1000), runs, reason: '$s');
      }
    });
    test('spansOf', () {
      expect(
        spansOf(const [10, 20, 30, 40], 500),
        sp([
          [5, 10],
          [15, 20],
        ]),
      );
      expect(spansOf(const [], 500), isEmpty);
    });
    test('clip keeps overlaps of positive length only', () {
      expect(
        clip(
          sp([
            [0, 10],
          ]),
          sp([
            [10, 20],
          ]),
        ),
        isEmpty,
      );
      expect(
        clip(
          sp([
            [5, 15],
          ]),
          sp([
            [0, 10],
            [12, 20],
          ]),
        ),
        sp([
          [5, 10],
          [12, 15],
        ]),
      );
      expect(
        clip(
          sp([
            [0, 10],
            [20, 30],
          ]),
          sp([
            [5, 25],
          ]),
        ),
        sp([
          [5, 10],
          [20, 25],
        ]),
      );
      expect(
        clip(
          sp([
            [0, 10],
          ]),
          sp([
            [10 - 1e-12, 20],
          ]),
        ),
        isEmpty,
      );
    });
    test('remaining: the line not erased, closed spans', () {
      expect(
        remaining(const [], const [], 1000),
        sp([
          [0, 1000],
        ]),
      );
      expect(
        remaining(
          const [100, 200],
          sp([
            [600, 700],
          ]),
          1000,
        ),
        sp([
          [0, 100],
          [200, 600],
          [700, 1000],
        ]),
      );
      expect(
        remaining(const [0, 100, 900, 1000], const [], 1000),
        sp([
          [100, 900],
        ]),
      );
      expect(remaining(const [0, 1000], const [], 1000), isEmpty);
      expect(
        remaining(
          const [],
          sp([
            [0, 1000],
          ]),
          1000,
        ),
        isEmpty,
      );
      expect(
        remaining(
          const [],
          sp([
            [-5, 40],
            [30, 60],
          ]),
          100,
        ),
        sp([
          [60, 100],
        ]),
      );
    });
    test('polyline: interpolated ends and the vertices between', () {
      final l = pts([0, 0, 100, 0, 100, 100]);
      final cum = cumulative(l);
      expect(cum, [0, 100, 200]);
      expect(polyline(l, cum, (from: 50, to: 150)), [50, 0, 100, 0, 100, 50]);
      expect(polyline(l, cum, (from: 10, to: 20)), [10, 0, 20, 0]);
      expect(polyline(l, cum, (from: 0, to: 200)), [0, 0, 100, 0, 100, 100]);
      final z = pts([0, 0, 50, 0, 50, 0, 100, 0]);
      final zp = polyline(z, cumulative(z), (from: 25, to: 75));
      expect(zp.first, 25);
      expect(zp.sublist(zp.length - 2), [75, 0]);
    });
  });

  group('FR-4: isolated points erase nothing', () {
    final line = straight(1000, 100);
    test('exactly at cutting distance at a piece\'s end mark', () {
      expect(lineLength(line), 1000);
      // Reaches [500, 510] and [590, 600]: only the end mark of a piece.
      expect(
        cut(
          line,
          const [500, 600],
          const Offset(505, 112),
          const Offset(505, 112),
          13,
        ),
        isEmpty,
      );
      expect(
        cut(
          line,
          const [500, 600],
          const Offset(595, 112),
          const Offset(595, 112),
          13,
        ),
        isEmpty,
      );
    });
    test('exactly at cutting distance at a mark inside a piece', () {
      expect(
        cut(line, const [], const Offset(300, 113), const Offset(300, 113), 13),
        isEmpty,
      );
    });
    test('exactly at cutting distance between marks on a straight section', () {
      expect(
        cut(
          line,
          const [],
          const Offset(300.5, 113),
          const Offset(300.5, 113),
          13,
        ),
        isEmpty,
      );
      expect(
        cut(
          line,
          const [],
          const Offset(300.5, 113),
          const Offset(300.5, 160),
          13,
        ),
        isEmpty,
      );
      expect(
        cut(
          line,
          const [],
          const Offset(300.5, 87),
          const Offset(300.5, 40),
          13,
        ),
        isEmpty,
      );
    });
    test('touching only erased parts', () {
      expect(
        cut(
          line,
          const [400, 600],
          const Offset(500, 100),
          const Offset(500, 100),
          13,
        ),
        isEmpty,
      );
      expect(
        cut(
          line,
          const [400, 600],
          const Offset(420, 104),
          const Offset(580, 96),
          13,
        ),
        isEmpty,
      );
    });
    test('at cutting distance at one point, closer elsewhere: only there', () {
      // A U: bottom leg exactly c below the press, top leg 7 above.
      final u = pts([0, 0, 1000, 0, 1000, 20, 0, 20]);
      final spans = withinReach(
        const Offset(500, 13),
        const Offset(500, 13),
        13,
        u,
      );
      expect(spans.length, 1);
      final half = sqrt(169 - 49);
      expect(spans.single.from, closeTo(1520 - half, 1e-9));
      expect(spans.single.to, closeTo(1520 + half, 1e-9));
      final runs = cut(
        u,
        const [],
        const Offset(500, 13),
        const Offset(500, 13),
        13,
      );
      expect(runs.length, 2);
      expect(runs[0] * 2020 / 1000 > 1020, isTrue);
    });
  });

  group('FR-7 matrix (Eraser press on a straight section)', () {
    for (final h in [4.0, 12.0, 24.0]) {
      for (final w in [2.0, 4.0, 8.0]) {
        test('hit $h, width $w', () {
          final c = h + w / 2;
          var nicks = 0;
          for (final length in [500 * w, 1000 * w, 10000.0]) {
            final points = straight(length);
            final l = lineLength(points);
            expect(l, length);
            final cum = cumulative(points);
            final stretch = l / maxMarks;
            for (final x0 in [
              length * 0.37 + 0.25,
              length * 0.5 + 0.1,
              length * 0.71,
            ]) {
              for (final d in [
                0.0,
                c / 4,
                c / 2,
                3 * c / 4,
                c - 0.5,
                c - 0.01,
                c,
              ]) {
                final p = Offset(x0, 300 + d);
                final why = 'L $length x $x0 d $d';
                final spans = withinReach(p, p, c, points);
                if (d == c) {
                  expect(spans, isEmpty, reason: why); // FR-4
                  expect(roundOut(spans, l), isEmpty, reason: why);
                  continue;
                }
                final a = 2 * sqrt(c * c - d * d);
                expect(spans.length, 1, reason: why);
                final f = spans.single.from, t = spans.single.to;
                expect(t - f, closeTo(a, 1e-9), reason: why);
                final runs = roundOut(spans, l);
                expect(runs.length, 2, reason: why);
                final i = runs[0], j = runs[1];
                // The nearest mark at or before, and at or after.
                expect(i * stretch <= f + eps, isTrue, reason: why);
                expect(f - i * stretch < stretch, isTrue, reason: why);
                expect(j * stretch >= t - eps, isTrue, reason: why);
                expect(j * stretch - t < stretch, isTrue, reason: why);
                final r = (j - i) * stretch;
                expect(r >= a - eps, isTrue, reason: why);
                expect(r >= stretch - eps, isTrue, reason: why);
                expect(r <= a + 2 * stretch + eps, isTrue, reason: why);
                if (r > w) {
                  final gap = r - w;
                  expect(gap >= a - w - eps, isTrue, reason: why);
                  expect(gap <= a - w + 2 * stretch + eps, isTrue, reason: why);
                } else {
                  nicks++;
                  expect(l <= 1000 * w, isTrue, reason: '$why: nick');
                }
                if (l > 1000 * w) {
                  expect(r - w >= stretch - w - eps, isTrue, reason: why);
                  expect(r > w, isTrue, reason: why);
                }
                // No ink inside the dot: every piece's line at least c away.
                final pieces = remaining(runs, const [], l);
                expect(pieces.length, 2, reason: why);
                for (final s in pieces) {
                  expect(
                    polyDist(p, polyline(points, cum, s)) >= c - eps,
                    isTrue,
                    reason: '$why: piece $s',
                  );
                }
              }
            }
          }
          expect(nicks, greaterThan(0)); // the nick case is exercised
        });
      }
    }
  });

  test('FR-23 properties over 300 random strokes and erasures', () {
    final rnd = Random(23);
    const widths = [5.0, 6.0, 8.0, 13.0, 14.0, 16.0, 25.0, 26.0, 28.0];
    var strokes = 0;
    while (strokes < 300) {
      final points = randomStroke(rnd);
      final l = lineLength(points);
      if (l == 0) continue;
      strokes++;
      expect(l <= maxLineLength, isTrue);
      final stretch = l / maxMarks;
      expect(stretch <= 10, isTrue);
      var parts = <int>[];
      final cuts = <List<int>>[];
      final erasures = 1 + rnd.nextInt(60);
      for (var e = 0; e < erasures; e++) {
        // Many tiny ones (c under 1 px), the rest of real sizes.
        final c = rnd.nextBool()
            ? 0.01 + rnd.nextDouble()
            : widths[rnd.nextInt(widths.length)];
        final k = rnd.nextInt(points.length ~/ 2);
        final a = Offset(
          points[2 * k] + (rnd.nextDouble() * 2 - 1) * c,
          points[2 * k + 1] + (rnd.nextDouble() * 2 - 1) * c,
        );
        final b = rnd.nextBool()
            ? a
            : a +
                  Offset(
                    rnd.nextDouble() * 80 - 40,
                    rnd.nextDouble() * 80 - 40,
                  );
        final spans = clip(
          withinReach(a, b, c, points),
          remaining(parts, const [], l),
        );
        final runs = roundOut(spans, l);
        expect(runs.isEmpty, spans.isEmpty);
        // Each end moved outward by less than one stretch (at most 10 px).
        for (var r = 0; r + 1 < runs.length; r += 2) {
          final lo = runs[r] * stretch, hi = runs[r + 1] * stretch;
          final inside = [
            for (final s in spans)
              if (s.from >= lo - 1e-6 && s.to <= hi + 1e-6) s,
          ];
          expect(inside, isNotEmpty);
          final f = inside.map((s) => s.from).reduce(min);
          final t = inside.map((s) => s.to).reduce(max);
          expect(f - lo >= -1e-6 && f - lo < stretch + 1e-9, isTrue);
          expect(hi - t >= -1e-6 && hi - t < stretch + 1e-9, isTrue);
        }
        final next = unionRuns(parts, runs);
        // Nothing taken from a piece not cut into.
        final before = complement(parts), after = complement(next);
        for (var q = 0; q + 1 < before.length; q += 2) {
          final p0 = before[q], p1 = before[q + 1];
          var touched = false;
          for (var r = 0; r + 1 < runs.length; r += 2) {
            if (runs[r] < p1 && runs[r + 1] > p0) touched = true;
          }
          if (touched) continue;
          var kept = false;
          for (var z = 0; z + 1 < after.length; z += 2) {
            if (after[z] == p0 && after[z + 1] == p1) kept = true;
          }
          expect(kept, isTrue, reason: 'piece [$p0, $p1] kept');
        }
        parts = next;
        cuts.add(runs);
        // At most 500 pieces; every piece and erased part a whole stretch.
        expect(after.length ~/ 2 <= 500, isTrue);
        for (var z = 0; z + 1 < after.length; z += 2) {
          expect(after[z + 1] - after[z] >= 1, isTrue);
        }
        for (var z = 0; z + 1 < parts.length; z += 2) {
          expect(parts[z + 1] - parts[z] >= 1, isTrue);
          if (z > 0) expect(parts[z] > parts[z - 1], isTrue);
        }
        final pieces = remaining(parts, const [], l);
        expect(pieces.length, after.length ~/ 2);
        for (final s in pieces) {
          expect(s.to - s.from >= stretch - 1e-6, isTrue);
        }
      }
      // The same runs whatever order the cuts are unioned in.
      for (var o = 0; o < 3; o++) {
        final shuffled = [...cuts]..shuffle(rnd);
        expect(shuffled.fold(<int>[], unionRuns), parts);
      }
    }
  });

  group('splitErased (FR-18, FR-23, Q26)', () {
    // Cut place at point 3, 500.3 px along a ~1000 px line; part 2 ~499.7.
    final points = pts([0, 0, 250, 0, 500.3, 0, 750, 0, 1000, 0]);
    const a = 3;
    double twice(double whole, double part) => whole / 1000 + part / 1000;
    double once(double whole, double part) => part / 1000;

    test('an erasure away from the cut place', () {
      final e0 = sp([
        [100.5, 200.5],
      ]);
      final runs = roundOut(e0, lineLength(points));
      expect(runs, [100, 201]);
      final r = splitErased(runs, const [], points, a);
      expect(r.first, [199, 402]);
      expect(r.second, isEmpty);
      expect(r.firstWhole || r.secondWhole, isFalse);
      checkSplit(points, a, runs, const [], e0, twice);
    });
    test('ending less than one stretch short of it, from part 1', () {
      final e0 = sp([
        [495.5, 499.8],
      ]);
      final runs = roundOut(e0, lineLength(points));
      expect(runs, [495, 500]);
      final r = splitErased(runs, const [], points, a);
      expect(r.first, [989, 1000]); // the sliver to the cut place goes too
      expect(r.second, isEmpty);
      checkSplit(points, a, runs, const [], e0, twice);
    });
    test('ending less than one stretch short of it, from part 2', () {
      final e0 = sp([
        [500.6, 505.5],
      ]);
      final runs = roundOut(e0, lineLength(points));
      expect(runs, [500, 506]);
      final r = splitErased(runs, const [], points, a);
      expect(r.first, [999, 1000]); // rounding moved the end across
      expect(r.second, [0, 12]);
      checkSplit(points, a, runs, const [], e0, twice);
    });
    test('crossing it', () {
      final e0 = sp([
        [490.5, 510.5],
      ]);
      final runs = roundOut(e0, lineLength(points));
      expect(runs, [490, 511]);
      final r = splitErased(runs, const [], points, a);
      expect(r.first, [979, 1000]);
      expect(r.second, [0, 22]);
      checkSplit(points, a, runs, const [], e0, twice);
    });
    test('unrounded erasures (made while Reconnecting) round once', () {
      final exact = sp([
        [500.6, 505.5],
      ]);
      final r = splitErased(const [], exact, points, a);
      expect(r.first, isEmpty);
      expect(r.second, [0, 11]);
      checkSplit(points, a, const [], exact, exact, once);
    });
    test('a part erased completely is whole', () {
      final e0 = sp([
        [0, 501],
      ]);
      final runs = roundOut(e0, lineLength(points));
      final r = splitErased(runs, const [], points, a);
      expect(r.first, [0, 1000]);
      expect(r.firstWhole, isTrue);
      expect(r.second, [0, 2]);
      expect(r.secondWhole, isFalse);
      checkSplit(points, a, runs, const [], e0, twice);
    });
    test('a second part of length 0', () {
      final p = pts([0, 0, 500, 0, 500, 0, 500, 0]);
      final covered = splitErased(const [990, 1000], const [], p, 2);
      expect(covered.secondWhole, isTrue);
      expect(covered.second, isEmpty);
      expect(covered.first, [990, 1000]);
      final not = splitErased(const [0, 10], const [], p, 2);
      expect(not.secondWhole, isFalse);
      expect(not.second, isEmpty);
      expect(not.first, [0, 10]);
      expect(
        splitErased(
          const [],
          sp([
            [499, 500],
          ]),
          p,
          2,
        ).secondWhole,
        isTrue,
      );
    });
    test('a first part of length 0', () {
      final p = pts([0, 0, 0, 0, 100, 0]);
      final covered = splitErased(const [0, 100], const [], p, 2);
      expect(covered.firstWhole, isTrue);
      expect(covered.first, isEmpty);
      expect(covered.second, [0, 100]);
      final not = splitErased(const [500, 600], const [], p, 2);
      expect(not.firstWhole, isFalse);
      expect(not.second, [500, 600]);
    });
    test('random strokes, cuts and erasures stay within FR-23\'s bounds', () {
      final rnd = Random(26);
      var done = 0;
      while (done < 200) {
        final p = randomStroke(rnd);
        final k = p.length ~/ 2;
        if (k < 3) continue;
        final l = lineLength(p);
        if (l == 0) continue;
        done++;
        final cutAt = 1 + rnd.nextInt(k - 1); // 1 <= a < k
        final e0 = <Span>[];
        for (var n = rnd.nextInt(6); n >= 0; n--) {
          final f = rnd.nextDouble() * l;
          e0.add((from: f, to: min(l, f + 0.01 + rnd.nextDouble() * 40)));
        }
        final rounded = rnd.nextBool();
        checkSplit(
          p,
          cutAt,
          rounded ? roundOut(e0, l) : const [],
          rounded ? const [] : e0,
          e0,
          rounded ? twice : once,
        );
      }
    });
  });
}
