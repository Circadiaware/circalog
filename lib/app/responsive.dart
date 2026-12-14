import 'package:material_ui/material_ui.dart';

/// The single logical-pixel breakpoint for Circalog. Below it the shell uses the
/// bottom bar and screens use one pane; at or above it the shell uses the rail
/// and a screen may show its second pane.
const double circalogWideBreakpoint = 840;

bool isCircalogWide(double width) => width >= circalogWideBreakpoint;

/// A two-pane surface whose primary pane keeps its element identity when the
/// window crosses the breakpoint.
///
/// The primary pane is always the first child of a [Row] and the secondary pane
/// is added or removed as a sibling. This is deliberate: swapping between a
/// bare child and a [Row] would recreate the primary subtree and lose scroll
/// position, focus nodes and a roving Tab stop. With a stable path, a resize
/// only adds or removes the secondary pane.
class ResponsivePanes extends StatelessWidget {
  const ResponsivePanes({
    super.key,
    required this.primary,
    required this.secondary,
    this.secondaryWidth = 340,
  });

  final Widget primary;
  final Widget secondary;
  final double secondaryWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= circalogWideBreakpoint;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(child: primary),
            if (wide) ...<Widget>[
              const VerticalDivider(width: 1),
              SizedBox(width: secondaryWidth, child: secondary),
            ],
          ],
        );
      },
    );
  }
}
