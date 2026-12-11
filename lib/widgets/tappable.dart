import 'package:flutter/material.dart';

/// A real button for custom-drawn tiles: ripple (painted above [decoration]
/// via [Ink]), button semantics with an optional spoken [semanticLabel], and
/// a minimum height so the target is never smaller than [minHeight].
///
/// Replaces bare `GestureDetector` + `Container` pairs, which have no ripple,
/// aren't announced as buttons, and can shrink below 44px.
class Tappable extends StatelessWidget {
  final VoidCallback? onTap;
  final Widget child;
  final Decoration? decoration;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final String? semanticLabel;
  final double minHeight;
  final AlignmentGeometry? alignment;

  /// Announced as selected / not selected (tabs, choices); null = not a choice.
  final bool? selected;

  const Tappable({
    super.key,
    required this.onTap,
    required this.child,
    this.decoration,
    this.borderRadius = const BorderRadius.all(Radius.circular(10)),
    this.padding,
    this.margin,
    this.semanticLabel,
    this.minHeight = 48,
    this.alignment,
    this.selected,
  });

  @override
  Widget build(BuildContext context) {
    Widget content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: alignment == null
          ? child
          : Align(alignment: alignment!, child: child),
    );
    if (padding != null) content = Padding(padding: padding!, child: content);
    Widget result = Material(
      type: MaterialType.transparency,
      child: Ink(
        decoration: decoration,
        child: InkWell(
          onTap: onTap,
          borderRadius: borderRadius,
          child: content,
        ),
      ),
    );
    result = Semantics(
      button: onTap != null,
      enabled: onTap != null,
      selected: selected,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: result,
    );
    if (margin != null) result = Padding(padding: margin!, child: result);
    return result;
  }
}
