import 'package:flutter/material.dart';
import '../utils/simple_markdown.dart';

/// Draws chat text with basic Markdown formatting (see [SimpleMarkdown]).
class MarkdownText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final Color? boldColor;

  const MarkdownText({
    super.key,
    required this.text,
    required this.style,
    this.boldColor,
  });

  @override
  Widget build(BuildContext context) {
    final blocks = SimpleMarkdown.parse(text);
    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      if (i > 0) children.add(const SizedBox(height: 8));
      children.add(_buildBlock(blocks[i]));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _buildBlock(MdBlock block) {
    switch (block.type) {
      case MdBlockType.paragraph:
        return _rich(block.spans, style);
      case MdBlockType.heading:
        final size = block.level <= 1 ? 18.0 : (block.level == 2 ? 16.0 : 15.0);
        return _rich(
          block.spans,
          style.copyWith(fontSize: size, fontWeight: FontWeight.w700),
        );
      case MdBlockType.bullet:
        return _listRow('\u2022', block.spans, 18);
      case MdBlockType.numbered:
        return _listRow(block.marker, block.spans, 26);
      case MdBlockType.quote:
        return Container(
          padding: const EdgeInsets.only(left: 10),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: (style.color ?? Colors.black).withAlpha(90), width: 3),
            ),
          ),
          child: _rich(block.spans, style.copyWith(fontStyle: FontStyle.italic)),
        );
      case MdBlockType.code:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0x14000000),
            borderRadius: BorderRadius.circular(8),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              block.plainText,
              style: style.copyWith(fontFamily: 'monospace', fontSize: (style.fontSize ?? 14) - 1),
            ),
          ),
        );
      case MdBlockType.rule:
        return Divider(height: 12, color: (style.color ?? Colors.black).withAlpha(51));
    }
  }

  Widget _listRow(String marker, List<MdSpan> spans, double markerWidth) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: markerWidth, child: Text(marker, style: style)),
        Expanded(child: _rich(spans, style)),
      ],
    );
  }

  Widget _rich(List<MdSpan> spans, TextStyle base) {
    return Text.rich(
      TextSpan(
        style: base,
        children: spans.map((s) => _span(s, base)).toList(),
      ),
    );
  }

  TextSpan _span(MdSpan s, TextStyle base) {
    return TextSpan(
      text: s.text,
      style: TextStyle(
        fontWeight: s.bold ? FontWeight.w700 : null,
        fontStyle: s.italic ? FontStyle.italic : null,
        color: s.bold ? (boldColor ?? base.color) : null,
        fontFamily: s.code ? 'monospace' : null,
        backgroundColor: s.code ? const Color(0x1F000000) : null,
      ),
    );
  }
}
