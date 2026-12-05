import 'dart:ui';

// Checked by server/test/repo.test.ts (culori): each cursor color >= 3:1
// against boardBackground, every pair >= 15 apart in CIEDE2000, and
// statusForeground on statusBackground >= 4.5:1. Keep the
// `const name = Color(0xFF......);` form, which that test reads.

const boardBackground = Color(0xFFFFFFFF);
const statusForeground = Color(0xFF202124);
const statusBackground = Color(0xFFF1F3F4);

/// Index = the participant's color index 0..9 from the server (FR-10, FR-23).
const cursorColors = [
  Color(0xFFD32F2F), // red
  Color(0xFFC75B00), // orange
  Color(0xFF8A6D00), // olive
  Color(0xFF2E7D32), // green
  Color(0xFF00796B), // teal
  Color(0xFF1565C0), // blue
  Color(0xFF6A1B9A), // purple
  Color(0xFFC2185B), // magenta
  Color(0xFF212121), // near-black
  Color(0xFF757575), // gray
];

/// The stroke colors' names, index = color (spec 002 Definitions, FR-7,
/// NFR-3).
const strokeColorNames = [
  'red',
  'orange',
  'olive',
  'green',
  'teal',
  'blue',
  'purple',
  'magenta',
  'black',
  'gray',
];
