import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// An outlined field under its label, with a line of help or what is wrong with it.
class JazamField extends StatelessWidget {
  const JazamField({
    super.key,
    required this.label,
    required this.controller,
    this.placeholder,
    this.help,
    this.problem,
    this.link = false,
    this.last = false,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final String? placeholder, help, problem;
  final bool link; // for the keyboard: no capitals and no corrections
  final bool last; // of the form
  final ValueChanged<String>? onChanged;

  static OutlineInputBorder _border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: color, width: 2));

  @override
  Widget build(BuildContext context) {
    final problem = this.problem, line = problem == null ? _border(Shades.outline) : _border(problemColor);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 7, children: [
      ExcludeSemantics(child: Text(label, style: archivo(15, line: 20, weight: 700))),
      Semantics(
        label: label,
        child: TextField(
          controller: controller,
          onChanged: onChanged,
          keyboardType: link ? TextInputType.url : TextInputType.text,
          textCapitalization: link ? TextCapitalization.none : TextCapitalization.words,
          autocorrect: false,
          enableSuggestions: !link,
          textInputAction: last ? TextInputAction.done : TextInputAction.next,
          inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
          style: archivo(16, line: 20, weight: 500),
          cursorColor: Shades.text,
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            hintText: placeholder,
            hintStyle: archivo(16, line: 20, weight: 500, color: Shades.secondary),
            enabledBorder: line,
            focusedBorder: problem == null ? _border(Shades.text) : line,
          ),
        ),
      ),
      if (problem != null)
        Semantics(liveRegion: true, child: Text(problem, style: archivo(14, line: 19, weight: 600)))
      else if (help != null)
        Text(help!, style: archivo(14, line: 19, color: Shades.secondary)),
    ]);
  }
}
