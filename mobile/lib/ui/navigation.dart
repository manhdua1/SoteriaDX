import 'package:material_ui/material_ui.dart';

import 'arcade_map.dart';
import 'style.dart';

enum _Tab {
  home('Home', Icons.home_outlined, Icons.home, [
    (Icons.trending_up, 'Trending'),
    (Icons.today_outlined, 'Daily'),
    (Icons.history, 'Recently'),
    (Icons.flag_outlined, 'Goals'),
  ]),
  songs('Songs', Icons.library_music_outlined, Icons.library_music, []),
  play('Play', Icons.play_circle_outline, Icons.play_circle, [
    (Icons.shuffle, 'Random'),
    (Icons.emoji_events_outlined, 'Challenge'),
    (Icons.casino_outlined, 'Roulette'),
    (Icons.repeat, 'Practice'),
  ]),
  progress('Progress', Icons.insights_outlined, Icons.insights, [
    (Icons.star_outline, 'Best 50'),
    (Icons.speed, 'Rating'),
    (Icons.badge_outlined, 'Plates'),
    (Icons.bar_chart, 'Analytics'),
  ]),
  profile('Profile', Icons.person_outline, Icons.person, [
    (Icons.account_circle_outlined, 'Account'),
    (Icons.sync, 'Sync'),
    (Icons.settings_outlined, 'Settings'),
  ]);

  const _Tab(this.title, this.icon, this.activeIcon, this.features);

  final String title;
  final IconData icon;
  final IconData activeIcon;
  final List<(IconData, String)> features;
}

class AppNavigation extends StatefulWidget {
  const AppNavigation({super.key, required this.songs, this.arcadeBuilder});

  final Widget songs;
  final WidgetBuilder? arcadeBuilder;

  @override
  State<AppNavigation> createState() => _AppNavigationState();
}

class _AppNavigationState extends State<AppNavigation> {
  _Tab selected = _Tab.songs;

  void select(int index) {
    if (selected.index == index) return;
    FocusScope.of(context).unfocus();
    setState(() => selected = _Tab.values[index]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: IndexedStack(
            sizing: StackFit.expand,
            index: selected.index,
            children: [
              for (final tab in _Tab.values)
                TickerMode(
                  enabled: tab == selected,
                  child: tab == _Tab.songs ? widget.songs : _Preview(tab, widget.arcadeBuilder),
                ),
            ],
          ),
        ),
      ),
    ),
    bottomNavigationBar: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 360;
        return NavigationBar(
          height: compact ? 64 : 72,
          elevation: 0,
          backgroundColor: Theme.of(context).colorScheme.surface,
          selectedIndex: selected.index,
          onDestinationSelected: select,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final active = states.contains(WidgetState.selected);
            return TextStyle(
              color: active ? mint : quiet,
              fontSize: compact ? 11 : 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            );
          }),
          destinations: [
            for (final tab in _Tab.values)
              NavigationDestination(
                icon: Icon(tab.icon, color: quiet),
                selectedIcon: Icon(tab.activeIcon, color: mint),
                label: tab.title,
              ),
          ],
        );
      },
    ),
  );
}

class AppTitle extends StatelessWidget {
  const AppTitle({super.key, this.trailing});

  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: Row(
      children: [
        const Icon(Icons.graphic_eq, color: mint),
        const SizedBox(width: 8),
        const Expanded(child: Text('SoteriaDX', style: heading)),
        ?trailing,
      ],
    ),
  );
}

class _Preview extends StatelessWidget {
  const _Preview(this.tab, this.arcadeBuilder);

  final _Tab tab;
  final WidgetBuilder? arcadeBuilder;

  @override
  Widget build(BuildContext context) => ListView(
    primary: false,
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
    children: [
      const AppTitle(),
      const SizedBox(height: 24),
      Semantics(
        header: true,
        child: Text(tab.title, style: heading.copyWith(fontSize: 30)),
      ),
      const SizedBox(height: 8),
      if (tab == _Tab.profile) ...[
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.map_outlined, color: mint),
          title: const Text('Arcade Map'),
          trailing: const Icon(Icons.chevron_right, color: quiet),
          onTap: () => Navigator.push(context, MaterialPageRoute<void>(
            builder: arcadeBuilder ?? (_) => const ArcadeMap(),
          )),
        ),
        const SizedBox(height: 12),
      ],
      Text('Planned features', style: label.copyWith(color: mint)),
      const SizedBox(height: 16),
      for (final (icon, name) in tab.features) ...[
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Row(
            children: [
              Icon(icon, color: quiet, size: 22),
              const SizedBox(width: 14),
              Expanded(child: Text(name, style: const TextStyle(fontSize: 16))),
            ],
          ),
        ),
      ],
    ],
  );
}