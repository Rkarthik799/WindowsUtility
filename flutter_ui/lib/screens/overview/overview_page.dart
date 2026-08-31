import 'package:flutter/material.dart';

import '../../core/app_colors.dart';
import '../../services/engine_service.dart';
import '../widgets/common.dart';

class OverviewPage extends StatelessWidget {
  const OverviewPage({
    super.key,
    required this.engine,
    required this.onNavigate,
  });
  final EngineService engine;
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1180),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PageHeading(
            eyebrow: 'Overview',
            title: 'A calmer Windows starts here.',
            description:
                'Understand what fills your drive, remove unwanted apps completely, and dispose of sensitive files with confidence.',
          ),
          const SizedBox(height: 28),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 840;
              final first = _HeroPanel(
                engine: engine,
                onScan: () => onNavigate(1),
              );
              final second = _SafetyPanel(engine: engine);
              return wide
                  ? SizedBox(
                      height: 340,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(flex: 3, child: first),
                          const SizedBox(width: 18),
                          Expanded(flex: 2, child: second),
                        ],
                      ),
                    )
                  : Column(
                      children: [
                        SizedBox(height: 340, child: first),
                        const SizedBox(height: 18),
                        SizedBox(height: 292, child: second),
                      ],
                    );
            },
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              final cards = [
                _ActionCard(
                  icon: Icons.space_dashboard_rounded,
                  tint: AppColors.tealSoft,
                  iconColor: AppColors.teal,
                  title: 'See what takes space',
                  text:
                      'A progressive, drillable map of real on-disk allocation.',
                  action: 'Open storage',
                  onTap: () => onNavigate(1),
                ),
                _ActionCard(
                  icon: Icons.widgets_rounded,
                  tint: AppColors.amberSoft,
                  iconColor: const Color(0xFF8A6212),
                  title: 'Review installed apps',
                  text:
                      'Recognizable names with per-user and system-image scope.',
                  action: 'Browse apps',
                  onTap: () => onNavigate(2),
                ),
                _ActionCard(
                  icon: Icons.shield_rounded,
                  tint: AppColors.redSoft,
                  iconColor: AppColors.red,
                  title: 'Shred private files',
                  text:
                      'Three overwrite passes with lock checks before deletion.',
                  action: 'Open shredder',
                  onTap: () => onNavigate(3),
                ),
              ];
              if (constraints.maxWidth >= 900)
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < cards.length; i++) ...[
                        Expanded(child: cards[i]),
                        if (i < cards.length - 1) const SizedBox(width: 14),
                      ],
                    ],
                  ),
                );
              return Column(
                children: [
                  for (final card in cards) ...[
                    card,
                    const SizedBox(height: 12),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}

class _HeroPanel extends StatelessWidget {
  const _HeroPanel({required this.engine, required this.onScan});
  final EngineService engine;
  final VoidCallback onScan;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(28),
    decoration: BoxDecoration(
      color: AppColors.navy,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            StatusPill(
              label: engine.isReady
                  ? 'READY TO EXPLORE'
                  : 'ENGINE ${engine.status.name.toUpperCase()}',
              kind: engine.isReady ? StatusKind.success : StatusKind.warning,
            ),
            const Spacer(),
            Icon(
              Icons.blur_on_rounded,
              color: AppColors.white.withValues(alpha: .25),
              size: 42,
            ),
          ],
        ),
        const Spacer(),
        const Text(
          'Find the space\nyou forgot about.',
          style: TextStyle(
            color: AppColors.white,
            fontSize: 34,
            height: 1.06,
            fontWeight: FontWeight.w700,
            letterSpacing: -1,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Scan stays unprivileged and fills the map as folders arrive.',
          style: TextStyle(
            color: AppColors.white.withValues(alpha: .64),
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: engine.isReady ? onScan : engine.restart,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.lime,
            foregroundColor: AppColors.navy,
          ),
          icon: Icon(
            engine.isReady
                ? Icons.arrow_forward_rounded
                : Icons.refresh_rounded,
          ),
          label: Text(engine.isReady ? 'Choose a drive' : 'Reconnect engine'),
        ),
      ],
    ),
  );
}

class _SafetyPanel extends StatelessWidget {
  const _SafetyPanel({required this.engine});
  final EngineService engine;
  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Designed around safety',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.muted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const Spacer(),
        _SafetyRow(
          icon: Icons.person_outline_rounded,
          title: 'UI stays unelevated',
          subtitle: 'UAC appears only for confirmed app removal.',
        ),
        const SizedBox(height: 18),
        _SafetyRow(
          icon: Icons.restore_rounded,
          title: 'Restore point first',
          subtitle: 'Removal is blocked if Windows cannot create one.',
        ),
        const SizedBox(height: 18),
        _SafetyRow(
          icon: Icons.hub_outlined,
          title: 'No listening socket',
          subtitle: 'Local process communication uses stdio JSON.',
        ),
        const Spacer(),
      ],
    ),
  );
}

class _SafetyRow extends StatelessWidget {
  const _SafetyRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 19, color: AppColors.teal),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.muted,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.tint,
    required this.iconColor,
    required this.title,
    required this.text,
    required this.action,
    required this.onTap,
  });
  final IconData icon;
  final Color tint;
  final Color iconColor;
  final String title;
  final String text;
  final String action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: tint,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: iconColor, size: 22),
        ),
        const SizedBox(height: 18),
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 7),
        Text(
          text,
          style: const TextStyle(
            color: AppColors.muted,
            fontSize: 12,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: onTap,
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          label: Text(action),
          iconAlignment: IconAlignment.end,
          icon: const Icon(Icons.arrow_forward_rounded, size: 16),
        ),
      ],
    ),
  );
}
