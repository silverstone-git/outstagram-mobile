import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

import '../../core/l10n/tr.dart';
import '../../core/ui/equation_menu.dart';

/// An equation the student long-pressed.
class PickedEquation {
  const PickedEquation(this.latex, {required this.display});
  final String latex;
  final bool display;
}

/// Port of outstagram-web `TutorMarkdown.normalizeMath`: models emit `\( \)` / `\[ \]` and sometimes
/// bare `\begin{..}`; display math is put on its own `$$` fenced lines. A dangling `$$` (mid-stream)
/// is dropped so half an equation doesn't swallow the rest of the answer.
String normalizeMath(String src) {
  var t = src
      .replaceAllMapped(RegExp(r'\\\[([\s\S]+?)\\\]'), (m) => '\$\$${m[1]}\$\$')
      .replaceAllMapped(RegExp(r'\\\(([\s\S]+?)\\\)'), (m) => '\$${m[1]}\$');
  final marks = RegExp(r'\$\$').allMatches(t).length;
  if (marks.isOdd) {
    final i = t.lastIndexOf(r'$$');
    t = t.substring(0, i) + t.substring(i + 2);
  }
  final out = StringBuffer();
  var last = 0;
  for (final m in RegExp(r'\$\$([\s\S]*?)\$\$').allMatches(t)) {
    out.write(_bareEnvs(t.substring(last, m.start)));
    out.write('\n\n\$\$\n${m[1]!.trim()}\n\$\$\n\n');
    last = m.end;
  }
  out.write(_bareEnvs(t.substring(last)));
  return out.toString();
}

// A bare environment gets its own block; one already inside `$…$` stays where it is.
final _env = RegExp(r'\$[^$]+?\$|\\begin\{([a-zA-Z*]+)\}[\s\S]*?\\end\{\1\}');

String _bareEnvs(String s) => s.replaceAllMapped(_env, (m) => m[0]!.startsWith(r'$') ? m[0]! : '\n\n\$\$\n${m[0]}\n\$\$\n\n');

/// `$$` on its own line … `$$` → `<mathblock tex="…">`.
class _MathBlockSyntax extends md.BlockSyntax {
  static final _fence = RegExp(r'^\s*\$\$\s*$');

  @override
  RegExp get pattern => _fence;

  @override
  md.Node parse(md.BlockParser parser) {
    parser.advance();
    final lines = <String>[];
    while (!parser.isDone) {
      final line = parser.current.content;
      parser.advance();
      if (_fence.hasMatch(line)) break;
      lines.add(line);
    }
    return md.Element.empty('mathblock')..attributes['tex'] = lines.join('\n').trim();
  }
}

/// `$…$` on one line → `<math tex="…">`. Runs before the default syntaxes, so `_` and `\` inside
/// the formula aren't treated as emphasis or escapes.
class _MathInlineSyntax extends md.InlineSyntax {
  _MathInlineSyntax() : super(r'\$([^$\n]+?)\$', startCharacter: 0x24);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.empty('math')..attributes['tex'] = match[1]!.trim());
    return true;
  }
}

class _MathBuilder extends MarkdownElementBuilder {
  _MathBuilder({required this.display, required this.onPick, this.highlight});

  final bool display;
  final ValueChanged<PickedEquation>? onPick;
  final String? highlight;

  @override
  bool isBlockElement() => display;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final tex = element.attributes['tex'] ?? '';
    final style = DefaultTextStyle.of(context).style.merge(parentStyle).merge(preferredStyle);
    final lit = highlight != null && eqKey(highlight!) == eqKey(tex);
    Widget pressable(Widget child) {
      final c = lit ? EquationPulse(child: child) : child;
      if (onPick == null) return c;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: () {
          HapticFeedback.mediumImpact();
          onPick!(PickedEquation(tex, display: display));
        },
        child: c,
      );
    }

    final math = Math.tex(
      tex,
      mathStyle: display ? MathStyle.display : MathStyle.text,
      textStyle: style,
      onErrorFallback: (_) => Text(display ? '\$\$$tex\$\$' : '\$$tex\$', style: style),
    );
    if (display) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: pressable(SingleChildScrollView(scrollDirection: Axis.horizontal, child: math)),
      );
    }
    // A Text.rich is merged into the paragraph by flutter_markdown, so inline math flows with the text.
    // texBreak splits long formulas at operators so they wrap (and puts back the space it drops).
    List<Widget> parts;
    try {
      parts = lit ? [math] : math.texBreak().parts;
    } catch (_) {
      parts = [math];
    }
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < parts.length; i++) ...[
            if (i > 0) const TextSpan(text: ' '),
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: pressable(parts[i]),
            ),
          ],
        ],
      ),
    );
  }
}

/// Tutor answer: GitHub-flavoured Markdown + LaTeX. Long-press an equation to call [onPickEquation].
class TutorMarkdown extends StatelessWidget {
  const TutorMarkdown(this.text, {super.key, this.onPickEquation, this.onTapLink, this.highlight, this.style});

  final String text;
  final ValueChanged<PickedEquation>? onPickEquation;

  /// LaTeX of an equation to scroll to and pulse (opened from "Saved equations").
  final String? highlight;
  final void Function(String href)? onTapLink;

  /// Text style of the surrounding card (question text); the chat's own by default.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final base = theme.textTheme.bodyMedium!.copyWith(fontSize: 15, height: 1.45, color: cs.onSurface).merge(style);
    return MarkdownBody(
      data: normalizeMath(text),
      fitContent: true,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      blockSyntaxes: [_MathBlockSyntax()],
      inlineSyntaxes: [_MathInlineSyntax()],
      builders: {
        'math': _MathBuilder(display: false, onPick: onPickEquation, highlight: highlight),
        'mathblock': _MathBuilder(display: true, onPick: onPickEquation, highlight: highlight),
      },
      imageBuilder: (uri, title, alt) => TutorFigure(uri, alt: alt),
      onTapLink: (_, href, _) {
        if (href != null) onTapLink?.call(href);
      },
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        p: base,
        listBullet: base,
        h1: base.copyWith(fontSize: (base.fontSize ?? 15) + 4, fontWeight: FontWeight.w800),
        h2: base.copyWith(fontSize: (base.fontSize ?? 15) + 2, fontWeight: FontWeight.w800),
        h3: base.copyWith(fontSize: (base.fontSize ?? 15) + 1, fontWeight: FontWeight.w700),
        code: base.copyWith(fontFamily: 'monospace', fontSize: 13.5, backgroundColor: cs.surfaceContainerHighest),
        codeblockDecoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        blockquoteDecoration: BoxDecoration(
          border: Border(left: BorderSide(color: cs.primary.withValues(alpha: 0.6), width: 3)),
        ),
        blockquotePadding: const EdgeInsets.only(left: 10),
        a: base.copyWith(color: cs.primary, decoration: TextDecoration.underline),
        tableBorder: TableBorder.all(color: cs.outlineVariant),
        tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7), // 16 broke short words on phones
        tableBody: base.copyWith(fontSize: 13.5),
        tableHead: base.copyWith(fontSize: 13.5, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// A figure the tutor drew (server `lib/tutor_figures.py`): SVG or PNG behind a presigned URL, on a white card so
/// dark-on-transparent drawings stay readable in dark mode. Tap to zoom. Cached by object path (the URL's signature
/// changes on every fetch).
class TutorFigure extends StatelessWidget {
  const TutorFigure(this.uri, {super.key, this.alt});

  final Uri uri;
  final String? alt;

  bool get _svg => uri.path.toLowerCase().endsWith('.svg');

  Widget _image({BoxFit fit = BoxFit.contain}) {
    final url = uri.toString();
    final fallback = Padding(
      padding: const EdgeInsets.all(12),
      child: Text(alt?.isNotEmpty == true ? alt! : tr('Figure'), style: const TextStyle(color: Colors.black54)),
    );
    if (_svg) {
      return SvgPicture.network(
        url,
        fit: fit,
        placeholderBuilder: (_) =>
            const SizedBox(height: 120, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
        errorBuilder: (_, _, _) => fallback,
      );
    }
    return CachedNetworkImage(
      imageUrl: url,
      cacheKey: uri.path,
      fit: fit,
      placeholder: (_, _) =>
          const SizedBox(height: 120, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
      errorWidget: (_, _, _) => fallback,
    );
  }

  void _zoom(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.white,
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(maxScale: 8, child: Center(child: _image())),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                tooltip: tr('Close'),
                icon: const Icon(Icons.close, color: Colors.black87),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      return Text(alt?.isNotEmpty == true ? '[${alt!}]' : '');
    }
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            image: true,
            label: alt,
            button: true,
            child: GestureDetector(
              onTap: () => _zoom(context),
              child: Container(
                constraints: const BoxConstraints(maxHeight: 320),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: _image(),
              ),
            ),
          ),
          if (alt?.isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                alt!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}
