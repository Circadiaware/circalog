import 'package:material_ui/material_ui.dart';

import 'responsive.dart';
import 'strings.dart';

/// Four destinations in a bottom bar on narrow windows and a rail at or above
/// 840 logical pixels. The destination order never changes; only Log is
/// selected at first launch.
class NavigationShell extends StatefulWidget {
  const NavigationShell({super.key, this.pages});

  /// Optional screen bodies supplied by the composition root. The first four
  /// entries map to Log, History, Graphs and More; a null entry keeps the
  /// placeholder for that destination.
  final List<Widget?>? pages;

  @override
  State<NavigationShell> createState() => _NavigationShellState();
}

class _NavigationShellState extends State<NavigationShell> {
  static const List<_Destination> _destinations = <_Destination>[
    _Destination(
      label: CircalogStrings.log,
      title: CircalogStrings.logTitle,
      keyName: 'log',
      icon: Icons.touch_app_outlined,
      selectedIcon: Icons.touch_app,
    ),
    _Destination(
      label: CircalogStrings.history,
      title: CircalogStrings.historyTitle,
      keyName: 'history',
      icon: Icons.history_outlined,
      selectedIcon: Icons.history,
    ),
    _Destination(
      label: CircalogStrings.graphs,
      title: CircalogStrings.graphsTitle,
      keyName: 'graphs',
      icon: Icons.insights_outlined,
      selectedIcon: Icons.insights,
    ),
    _Destination(
      label: CircalogStrings.more,
      title: CircalogStrings.moreTitle,
      keyName: 'more',
      icon: Icons.more_horiz_outlined,
      selectedIcon: Icons.more_horiz,
    ),
  ];

  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final selected = _destinations[_selectedIndex];
    final placeholders = _placeholderPages();
    final provided = widget.pages;
    final body =
        provided != null &&
            _selectedIndex < provided.length &&
            provided[_selectedIndex] != null
        ? provided[_selectedIndex]!
        : placeholders[_selectedIndex];
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= circalogWideBreakpoint;
        return Scaffold(
          appBar: AppBar(
            title: Text(
              selected.title,
              key: Key('${selected.keyName}-title'),
            ),
          ),
          // The body keeps the same path inside a Row whether or not the rail
          // is present, so crossing 840 preserves selection, focus and drafts.
          body: Row(
            children: <Widget>[
              if (wide) ...<Widget>[
                NavigationRail(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: _select,
                  labelType: NavigationRailLabelType.all,
                  destinations: <NavigationRailDestination>[
                    for (final destination in _destinations)
                      NavigationRailDestination(
                        icon: Icon(destination.icon),
                        selectedIcon: Icon(destination.selectedIcon),
                        label: Text(destination.label),
                      ),
                  ],
                ),
                const VerticalDivider(width: 1),
              ],
              Expanded(child: body),
            ],
          ),
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: _select,
                  destinations: <NavigationDestination>[
                    for (final destination in _destinations)
                      NavigationDestination(
                        icon: Icon(destination.icon),
                        selectedIcon: Icon(destination.selectedIcon),
                        label: destination.label,
                      ),
                  ],
                ),
        );
      },
    );
  }

  void _select(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  List<Widget> _placeholderPages() {
    return const <Widget>[
      _EmptyState(icon: Icons.touch_app_outlined, message: ''),
      _EmptyState(
        icon: Icons.history_outlined,
        message: CircalogStrings.emptyHistory,
      ),
      _EmptyState(
        icon: Icons.insights_outlined,
        message: CircalogStrings.emptyGraphs,
      ),
      _EmptyState(
        icon: Icons.more_horiz_outlined,
        message: CircalogStrings.moreLocalOnly,
      ),
    ];
  }
}

class _Destination {
  const _Destination({
    required this.label,
    required this.title,
    required this.keyName,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final String title;
  final String keyName;
  final IconData icon;
  final IconData selectedIcon;
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 32, color: Theme.of(context).colorScheme.outline),
            if (message.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center),
            ],
          ],
        ),
      ),
    );
  }
}
