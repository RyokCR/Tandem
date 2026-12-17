// Spec 005 plan D1 to D4: a stroke's line, its cut marks and its erased
// parts as runs of cut marks. Pure functions; lengths are logical pixels.
import 'dart:math' show max, min, sqrt;
import 'dart:ui';

/// Cut marks 0 … 1000 divide a line into 1000 equal stretches (spec
/// Definitions: cut marks). Also in `server/src/logic.ts` (P7 flag).
const maxMarks = 1000;

/// A stroke's line is at most this long (FR-30, FR-31).
const maxLineLength = 10000.0;

/// Spans this short or shorter are isolated points: they erase nothing
/// (FR-4). Only absorbs float noise in tangent cases (plan D4, R4).
const isolatedPx = 1e-9;

/// A stretch of a line by length along it from its start.
typedef Span = ({double from, double to});

/// A line's length: from 0, segment by segment in point order, each
/// `sqrt(dx * dx + dy * dy)`, never a library hypot, as `addLength` in
/// `server/src/logic.ts` (plan D3; `protocol/cases.json`). [points] is
/// `[x0, y0, x1, y1, …]`. FR-30, FR-31.
double lineLength(List<double> points) {
  var total = 0.0;
  for (var i = 2; i + 1 < points.length; i += 2) {
    final dx = points[i] - points[i - 2], dy = points[i + 1] - points[i - 1];
    total += sqrt(dx * dx + dy * dy);
  }
  return total;
}

/// The length along the line at each point, summed as [lineLength] does,
/// so its last value is [lineLength].
List<double> cumulative(List<double> points) {
  final out = <double>[if (points.length >= 2) 0];
  var total = 0.0;
  for (var i = 2; i + 1 < points.length; i += 2) {
    final dx = points[i] - points[i - 2], dy = points[i + 1] - points[i - 1];
    total += sqrt(dx * dx + dy * dy);
    out.add(total);
  }
  return out;
}

/// The spans of the line through [points] within [c] (inclusive) of the
/// eraser segment [a]–[b] (a point when equal): per line segment one
/// interval, since the area within [c] of [a]–[b] is convex; merged where
/// they overlap or meet; spans of [isolatedPx] or less dropped (FR-4).
/// Plan Algorithm: withinReach. FR-1, FR-4.
List<Span> withinReach(Offset a, Offset b, double c, List<double> points) {
  final out = <Span>[];
  final ab = b - a;
  final l2 = ab.dx * ab.dx + ab.dy * ab.dy;
  final reach = c * sqrt(l2); // the rectangle's half-width, scaled by |ab|
  final left = min(a.dx, b.dx) - c, right = max(a.dx, b.dx) + c;
  final top = min(a.dy, b.dy) - c, bottom = max(a.dy, b.dy) + c;
  var at = 0.0;
  for (var i = 2; i + 1 < points.length; i += 2) {
    final px = points[i - 2], py = points[i - 1];
    final qx = points[i], qy = points[i + 1];
    final dx = qx - px, dy = qy - py;
    final len = sqrt(dx * dx + dy * dy);
    final start = at;
    at += len;
    if (len == 0 ||
        px < left && qx < left ||
        px > right && qx > right ||
        py < top && qy < top ||
        py > bottom && qy > bottom) {
      continue;
    }
    // Offsets o along the segment, 0 <= o <= len; [lo, hi] is the hull.
    var lo = double.infinity, hi = double.negativeInfinity;
    void add(double l, double h) {
      l = max(l, 0);
      h = min(h, len);
      if (l > h) return;
      lo = min(lo, l);
      hi = max(hi, h);
    }

    // Discs around a and b: |p + (o/len)d - e| <= c.
    void disc(Offset e) {
      final wx = e.dx - px, wy = e.dy - py;
      final along = wx * dx + wy * dy;
      final cross = dx * wy - dy * wx;
      final k = c * c * (len * len) - cross * cross;
      if (k < 0) return;
      final s = sqrt(k);
      add((along - s) / len, (along + s) / len);
    }

    disc(a);
    if (l2 > 0) {
      disc(b);
      // The rectangle around a–b (Liang–Barsky in a–b's frame, unscaled):
      // u = (x - a)·ab in [0, l2], v = ab × (x - a) in [-reach, reach].
      var rl = 0.0, rh = len;
      bool clipTo(double f0, double f1, double mn, double mx) {
        if (f1 == 0) return f0 >= mn && f0 <= mx;
        var t1 = (mn - f0) * len / f1, t2 = (mx - f0) * len / f1;
        if (t1 > t2) (t1, t2) = (t2, t1);
        rl = max(rl, t1);
        rh = min(rh, t2);
        return rl <= rh;
      }

      final rx = px - a.dx, ry = py - a.dy;
      if (clipTo(rx * ab.dx + ry * ab.dy, dx * ab.dx + dy * ab.dy, 0, l2) &&
          clipTo(
            ab.dx * ry - ab.dy * rx,
            ab.dx * dy - ab.dy * dx,
            -reach,
            reach,
          )) {
        add(rl, rh);
      }
    }
    if (lo > hi) continue;
    final s = (from: start + lo, to: start + hi);
    if (out.isNotEmpty && s.from <= out.last.to) {
      out.last = (from: out.last.from, to: max(out.last.to, s.to));
    } else {
      out.add(s);
    }
  }
  return [
    for (final s in out)
      if (s.to - s.from > isolatedPx) s,
  ];
}

/// Each span to the run from the nearest cut mark at or before it to the
/// nearest at or after it (at least one stretch), then their union.
/// FR-1, FR-23.
List<int> roundOut(List<Span> spans, double length) {
  if (length <= 0) return const [];
  var out = <int>[];
  for (final s in spans) {
    var i = (maxMarks * s.from / length).floor().clamp(0, maxMarks);
    var j = (maxMarks * s.to / length).ceil().clamp(0, maxMarks);
    if (j <= i) {
      if (i < maxMarks) {
        j = i + 1;
      } else {
        i = maxMarks - 1;
      }
    }
    out = unionRuns(out, [i, j]);
  }
  return out;
}

/// The spans that [runs] erase on a line of [length].
List<Span> spansOf(List<int> runs, double length) => [
  for (var k = 0; k + 1 < runs.length; k += 2)
    (from: runs[k] * length / maxMarks, to: runs[k + 1] * length / maxMarks),
];

/// The overlaps of [spans] with [within] longer than [isolatedPx], in
/// order. FR-4: an overlap of zero length (a touch at a piece's end mark)
/// is no overlap.
List<Span> clip(List<Span> spans, List<Span> within) {
  final out = <Span>[];
  for (final s in spans) {
    for (final w in within) {
      final f = max(s.from, w.from), t = min(s.to, w.to);
      if (t - f > isolatedPx) out.add((from: f, to: t));
    }
  }
  out.sort((x, y) => x.from.compareTo(y.from));
  return out;
}

/// The line of [length] not erased by [runs] or [exact]: the remaining
/// pieces, closed spans longer than [isolatedPx], in order (none for a line
/// of length 0, which has no pieces: callers handle it whole). FR-2, FR-4.
List<Span> remaining(List<int> runs, List<Span> exact, double length) {
  if (length <= 0) return const [];
  final cuts = [...spansOf(runs, length), ...exact]
    ..sort((x, y) => x.from.compareTo(y.from));
  final out = <Span>[];
  var at = 0.0;
  for (final s in cuts) {
    if (s.from - at > isolatedPx) out.add((from: at, to: min(s.from, length)));
    at = max(at, s.to);
  }
  if (length - at > isolatedPx) out.add((from: at, to: length));
  return out;
}

/// Runs sorted `[i0, j0, i1, j1, …]` of [a] and [b] together; runs that
/// overlap or meet become one. The same in any order and when repeated
/// (P3). As `unionRuns` in `server/src/logic.ts`. FR-9, FR-23.
List<int> unionRuns(List<int> a, List<int> b) {
  final pairs = <(int, int)>[
    for (final r in [a, b])
      for (var k = 0; k + 1 < r.length; k += 2) (r[k], r[k + 1]),
  ]..sort((x, y) => x.$1.compareTo(y.$1));
  final out = <int>[];
  for (final (i, j) in pairs) {
    if (out.isNotEmpty && i <= out.last) {
      out.last = max(out.last, j);
    } else {
      out.addAll([i, j]);
    }
  }
  return out;
}

/// What [a] erases that [b] does not, as runs. FR-9, FR-13.
List<int> minusRuns(List<int> a, List<int> b) {
  final out = <int>[];
  for (var k = 0; k + 1 < a.length; k += 2) {
    var i = a[k];
    final j = a[k + 1];
    for (var m = 0; m + 1 < b.length && i < j; m += 2) {
      if (b[m + 1] <= i || b[m] >= j) continue;
      if (b[m] > i) out.addAll([i, b[m]]);
      i = max(i, b[m + 1]);
    }
    if (i < j) out.addAll([i, j]);
  }
  return out;
}

/// Plan Protocol: one entry of an erase message's `parts`.
final _entry = RegExp(r'^(|(0|[1-9][0-9]{0,2}):[A-Za-z0-9_-]{1,167})$');
const _base64url =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

/// The canonical entry for non-empty [runs]: `s` the first erased stretch,
/// the last character holding the last one. Never for no runs (`""` means
/// the whole stroke). As `encodeRuns` in `server/src/logic.ts`. FR-10.
String encodeRuns(List<int> runs) {
  if (runs.isEmpty) throw ArgumentError.value(runs, 'runs', 'no runs');
  final s = runs.first;
  final chars = List.filled((runs.last - 1 - s) ~/ 6 + 1, 0);
  for (var k = 0; k + 1 < runs.length; k += 2) {
    for (var stretch = runs[k]; stretch < runs[k + 1]; stretch++) {
      final o = stretch - s;
      chars[o ~/ 6] |= 32 >> o % 6;
    }
  }
  return '$s:${chars.map((c) => _base64url[c]).join()}';
}

/// An entry of `parts`: `""` → whole; `"<s>:<d>"` → its runs (maybe none,
/// maybe past mark 1000: [partsFit] decides, FR-12); null if not
/// well-formed (FR-22). As `parseParts` in `server/src/logic.ts`.
({bool whole, List<int> runs})? decodeParts(String entry) {
  if (!_entry.hasMatch(entry)) return null;
  if (entry.isEmpty) return (whole: true, runs: const <int>[]);
  final colon = entry.indexOf(':');
  final s = int.parse(entry.substring(0, colon));
  final d = entry.substring(colon + 1);
  final runs = <int>[];
  for (var k = 0; k < d.length; k++) {
    final bits = _base64url.indexOf(d[k]);
    for (var b = 0; b < 6; b++) {
      if (bits & (32 >> b) == 0) continue;
      final stretch = s + 6 * k + b;
      if (runs.isNotEmpty && runs.last == stretch) {
        runs.last = stretch + 1;
      } else {
        runs.addAll([stretch, stretch + 1]);
      }
    }
  }
  return (whole: false, runs: runs);
}

/// [runs] can be a part of a stroke of line [length]: at least one stretch,
/// none past the last cut mark, and a line to erase. FR-12.
bool partsFit(List<int> runs, double length) =>
    runs.isNotEmpty && runs.last <= maxMarks && length > 0;

/// The line through [points] ([cum] its [cumulative]) from [s]'s start to
/// its end: the interpolated start, the vertices strictly between, the
/// interpolated end, as `[x0, y0, …]`. FR-2.
List<double> polyline(List<double> points, List<double> cum, Span s) {
  final out = <double>[..._pointAt(points, cum, s.from)];
  for (var k = 0; k < cum.length; k++) {
    if (cum[k] > s.from && cum[k] < s.to) {
      out.addAll([points[2 * k], points[2 * k + 1]]);
    }
  }
  return out..addAll(_pointAt(points, cum, s.to));
}

List<double> _pointAt(List<double> points, List<double> cum, double x) {
  for (var k = 1; k < cum.length; k++) {
    final len = cum[k] - cum[k - 1];
    if (cum[k] < x || len <= 0) continue;
    final t = ((x - cum[k - 1]) / len).clamp(0.0, 1.0);
    final px = points[2 * k - 2], py = points[2 * k - 1];
    return [px + (points[2 * k] - px) * t, py + (points[2 * k + 1] - py) * t];
  }
  final k = x <= 0 ? 0 : cum.length - 1;
  return [points[2 * k], points[2 * k + 1]];
}

/// What a stroke shows erased ([runs] in its own marks, and [exact] spans)
/// re-expressed for the two parts the server cut it into at point [a]
/// (counted from 1: part 1 is points 1…a, part 2 points a…k, as `cutCount`
/// in `readmit`): the spans, clipped at the cut place, shifted to each
/// part, rounded outward to each part's own marks (measured alone, as the
/// server measures it). A part of line length 0 has no runs and is whole if
/// an erased span covers its point; a part of positive length is whole when
/// its runs are `[0, 1000]`. FR-18, FR-23 (Q23, Q26).
({List<int> first, List<int> second, bool firstWhole, bool secondWhole})
splitErased(List<int> runs, List<Span> exact, List<double> points, int a) {
  final length = lineLength(points);
  final place = cumulative(points)[a - 1];
  final l2 = lineLength(points.sublist(2 * (a - 1)));
  final erased = [...spansOf(runs, length), ...exact];
  (List<int>, bool) part(double from, double partLength) {
    if (partLength <= 0) {
      return (
        const <int>[],
        erased.any(
          (s) => s.from <= from + isolatedPx && s.to >= from - isolatedPx,
        ),
      );
    }
    final spans = [
      for (final s in clip(erased, [(from: from, to: from + partLength)]))
        (from: s.from - from, to: s.to - from),
    ];
    final r = roundOut(spans, partLength);
    return (r, r.length == 2 && r[0] == 0 && r[1] == maxMarks);
  }

  final (first, firstWhole) = part(0, place);
  final (second, secondWhole) = part(place, l2);
  return (
    first: first,
    second: second,
    firstWhole: firstWhole,
    secondWhole: secondWhole,
  );
}
