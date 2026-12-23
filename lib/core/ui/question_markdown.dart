/// Question text (stems, options, hints, explanations) is often written in Markdown. These helpers find it and make
/// it safe for the Markdown renderer without touching the maths. Same rules as outstagram-web `markdown.ts`.
library;

final _math = RegExp(r'\$\$[\s\S]+?\$\$|\\\[[\s\S]+?\\\]|\\\([\s\S]+?\\\)|\$[^$]+?\$');
final _marks = [
  RegExp(r'\*\*[^*\n]+?\*\*'), // **bold**
  RegExp(r'(^|[^*\w])\*[^*\s](?:[^*\n]*[^*\s])?\*(?![*\w])'), // *italic*
  RegExp(r'^\s*[-*+] +\S', multiLine: true), // bullets
  RegExp(r'^\s*\d{1,2}[.)] +\S', multiLine: true), // 1. steps
  RegExp(r'^#{1,6} +\S', multiLine: true), // headings
  RegExp(r'^\s*\|.*\|\s*$', multiLine: true), // tables
  RegExp(r'`[^`\n]+`'),
  RegExp(r'^> ', multiLine: true),
];

/// Does the text use Markdown (outside its maths)?
bool hasMarkdown(String text) {
  final t = text.replaceAll(_math, 'x');
  return _marks.any((r) => r.hasMatch(t));
}

final _row = RegExp(r'^\s*\|.*\|\s*$');
final _inlineMath = RegExp(r'\$[^$]+?\$');

/// Keeps the author's single line breaks, gives a table the blank line it needs, and protects `|` in table maths.
String prepareMarkdown(String text) {
  // Inline maths may run over a line break; the renderer wants it on one line.
  final lines = text.replaceAllMapped(_math, (m) {
    final s = m[0]!;
    return s.startsWith(r'$$') || s.startsWith(r'\[') ? s : s.replaceAll(RegExp(r'\s*\n\s*'), ' ');
  }).split('\n');
  final out = <String>[];
  var display = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final next = i + 1 < lines.length ? lines[i + 1] : '';
    final marks = r'$$'.allMatches(line).length;
    final inMath = display || marks > 0 || line.contains(r'\[') || line.contains(r'\]');
    if (marks.isOdd) display = !display;
    if (!inMath && _row.hasMatch(line)) {
      if (i > 0 && !_row.hasMatch(lines[i - 1]) && lines[i - 1].trim().isNotEmpty) out.add('');
      out.add(line.replaceAllMapped(_inlineMath, (m) => m[0]!.replaceAll(r'\|', r'\Vert ').replaceAll('|', r'\vert ')));
      if (next.trim().isNotEmpty && !_row.hasMatch(next)) out.add('');
    } else if (inMath || line.trim().isEmpty || next.trim().isEmpty || RegExp(r'^#{1,6} ').hasMatch(line)) {
      out.add(line);
    } else {
      out.add('${line.trimRight()}  ');
    }
  }
  return out.join('\n');
}

/// Short previews: the words without the marks.
String stripMarkdown(String text) => text.splitMapJoin(_math,
    onMatch: (m) => m[0]!,
    onNonMatch: (s) => s
        .replaceAllMapped(RegExp(r'\*{1,3}([^*\n]+?)\*{1,3}'), (m) => m[1]!)
        .replaceAll(RegExp(r'^#{1,6} +', multiLine: true), '')
        .replaceAll(RegExp(r'^\s*\|?[-:| ]{3,}\|?\s*$', multiLine: true), ''));
