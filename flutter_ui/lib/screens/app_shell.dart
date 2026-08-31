import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../services/engine_service.dart';
import 'apps/apps_page.dart';
import 'overview/overview_page.dart';
import 'shred/shred_page.dart';
import 'storage/storage_page.dart';
import 'widgets/common.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.engine});
  final EngineService engine;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int selected = 0;
  final Set<int> visitedPages = {0};
  late final List<Widget> pages;

  @override
  void initState() {
    super.initState();
    pages = [
      OverviewPage(
        engine: widget.engine,
        onNavigate: _selectPage,
      ),
      StoragePage(engine: widget.engine),
      AppsPage(engine: widget.engine),
      ShredPage(engine: widget.engine),
    ];
  }

  void _selectPage(int value) {
    if (value == selected) return;
    setState(() {
      selected = value;
      visitedPages.add(value);
    });
  }

  List<Widget> get mountedPages => [
    for (var index = 0; index < pages.length; index++)
      if (visitedPages.contains(index)) pages[index] else const SizedBox.shrink(),
  ];

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.engine,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final expandedNav = constraints.maxWidth >= 1080;
            final narrow = constraints.maxWidth < 700;
            if (narrow) {
              return Scaffold(
                body: Column(
                  children: [
                    _TopBar(engine: widget.engine),
                    if (widget.engine.interruptionMessage != null)
                      _InterruptionBanner(engine: widget.engine),
                    Expanded(
                      child: _PageViewport(
                        pages: mountedPages,
                        selectedIndex: selected,
                      ),
                    ),
                  ],
                ),
                bottomNavigationBar: NavigationBar(
                  selectedIndex: selected,
                  onDestinationSelected: _selectPage,
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.grid_view_rounded),
                      label: 'Home',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.space_dashboard_outlined),
                      label: 'Storage',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.widgets_outlined),
                      label: 'Apps',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.shield_outlined),
                      label: 'Shred',
                    ),
                  ],
                ),
              );
            }
            return Scaffold(
              body: Row(
                children: [
                  _SideBar(
                    selected: selected,
                    expanded: expandedNav,
                    onSelected: _selectPage,
                    engine: widget.engine,
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        _TopBar(engine: widget.engine),
                        if (widget.engine.interruptionMessage != null)
                          _InterruptionBanner(engine: widget.engine),
                        Expanded(
                          child: _PageViewport(
                            pages: mountedPages,
                            selectedIndex: selected,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _PageViewport extends StatelessWidget {
  const _PageViewport({required this.pages, required this.selectedIndex});
  final List<Widget> pages;
  final int selectedIndex;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: AppColors.canvas,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
      child: IndexedStack(
        index: selectedIndex,
        sizing: StackFit.expand,
        children: pages,
      ),
    ),
  );
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.engine});
  final EngineService engine;
  @override
  Widget build(BuildContext context) => Container(
    height: 64,
    padding: const EdgeInsets.symmetric(horizontal: 28),
    decoration: const BoxDecoration(
      color: AppColors.surface,
      border: Border(bottom: BorderSide(color: AppColors.line)),
    ),
    child: Row(
      children: [
        const Expanded(
          child: Text(
            'Your PC, made lighter.',
            style: TextStyle(fontSize: 13, color: AppColors.muted),
          ),
        ),
        InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => _EngineDialog(engine: engine),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: switch (engine.status) {
                      EngineStatus.ready => AppColors.teal,
                      EngineStatus.connecting => AppColors.amber,
                      EngineStatus.failed => AppColors.red,
                      EngineStatus.stopped => AppColors.muted,
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  switch (engine.status) {
                    EngineStatus.ready => 'Engine ready',
                    EngineStatus.connecting => 'Connecting',
                    EngineStatus.failed => 'Needs attention',
                    EngineStatus.stopped => 'Stopped',
                  },
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.expand_more_rounded, size: 17),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _SideBar extends StatelessWidget {
  const _SideBar({
    required this.selected,
    required this.expanded,
    required this.onSelected,
    required this.engine,
  });
  final int selected;
  final bool expanded;
  final ValueChanged<int> onSelected;
  final EngineService engine;
  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 180),
    width: expanded ? 224 : 80,
    color: AppColors.navy,
    child: SafeArea(
      child: Column(
        children: [
          SizedBox(
            height: 80,
            child: Row(
              mainAxisAlignment: expanded
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                if (expanded) const SizedBox(width: 22),
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppColors.lime,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    Icons.auto_awesome_mosaic_rounded,
                    color: AppColors.navy,
                    size: 20,
                  ),
                ),
                if (expanded) ...[
                  const SizedBox(width: 12),
                  const Text(
                    'Luma',
                    style: TextStyle(
                      color: AppColors.white,
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          _NavItem(
            icon: Icons.grid_view_rounded,
            label: 'Overview',
            selected: selected == 0,
            expanded: expanded,
            onTap: () => onSelected(0),
          ),
          _NavItem(
            icon: Icons.space_dashboard_outlined,
            label: 'Storage',
            selected: selected == 1,
            expanded: expanded,
            onTap: () => onSelected(1),
          ),
          _NavItem(
            icon: Icons.widgets_outlined,
            label: 'Apps',
            selected: selected == 2,
            expanded: expanded,
            onTap: () => onSelected(2),
          ),
          _NavItem(
            icon: Icons.shield_outlined,
            label: 'Shred',
            selected: selected == 3,
            expanded: expanded,
            onTap: () => onSelected(3),
          ),
          const Spacer(),
          if (expanded)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'All system work stays in the isolated engine.',
                style: TextStyle(
                  color: AppColors.white.withValues(alpha: .52),
                  fontSize: 11,
                  height: 1.45,
                ),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.expanded,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final bool expanded;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: expanded ? 12 : 10, vertical: 3),
    child: Tooltip(
      message: expanded ? '' : label,
      child: Material(
        color: selected
            ? AppColors.white.withValues(alpha: .1)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 50,
            child: Row(
              mainAxisAlignment: expanded
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                if (expanded) const SizedBox(width: 14),
                Icon(
                  icon,
                  color: selected
                      ? AppColors.lime
                      : AppColors.white.withValues(alpha: .62),
                  size: 21,
                ),
                if (expanded) ...[
                  const SizedBox(width: 13),
                  Text(
                    label,
                    style: TextStyle(
                      color: selected
                          ? AppColors.white
                          : AppColors.white.withValues(alpha: .68),
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _InterruptionBanner extends StatelessWidget {
  const _InterruptionBanner({required this.engine});
  final EngineService engine;
  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.redSoft,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: AppColors.red,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              engine.interruptionMessage!,
              style: const TextStyle(color: AppColors.red, fontSize: 12),
            ),
          ),
          TextButton(
            onPressed: engine.restart,
            child: const Text('Restart engine'),
          ),
          IconButton(
            onPressed: engine.dismissInterruption,
            icon: const Icon(Icons.close, size: 18),
            tooltip: 'Dismiss',
          ),
        ],
      ),
    ),
  );
}

class _EngineDialog extends StatelessWidget {
  const _EngineDialog({required this.engine});
  final EngineService engine;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Engine connection'),
    content: SizedBox(
      width: 430,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusPill(
                label: engine.isReady ? 'Ready' : engine.status.name,
                kind: engine.isReady
                    ? StatusKind.success
                    : engine.status == EngineStatus.failed
                    ? StatusKind.danger
                    : StatusKind.warning,
              ),
              const Spacer(),
              Text(
                '${engine.startupMilliseconds} ms',
                style: const TextStyle(color: AppColors.muted),
              ),
            ],
          ),
          const SizedBox(height: 18),
          DetailLine(label: 'Process', value: engine.engineName),
          DetailLine(label: 'Version', value: engine.engineVersion),
          DetailLine(label: 'Protocol', value: engine.protocolVersion),
          DetailLine(label: 'PID', value: '${engine.enginePid ?? '—'}'),
          DetailLine(label: 'Transport', value: 'stdio JSON-RPC · unelevated'),
          if (engine.errorMessage != null) ...[
            const SizedBox(height: 12),
            Text(
              engine.errorMessage!,
              style: const TextStyle(color: AppColors.red, fontSize: 12),
            ),
          ],
        ],
      ),
    ),
    actions: [
      if (!engine.isReady)
        OutlinedButton.icon(
          onPressed: engine.restart,
          icon: const Icon(Icons.refresh),
          label: const Text('Restart'),
        ),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}
