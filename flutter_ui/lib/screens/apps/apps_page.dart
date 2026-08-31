import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_colors.dart';
import '../../models/engine_models.dart';
import '../../services/engine_service.dart';
import '../widgets/common.dart';

enum _ScopeFilter { all, currentUser, provisioned }

class AppsPage extends StatefulWidget {
  const AppsPage({super.key, required this.engine});
  final EngineService engine;
  @override
  State<AppsPage> createState() => _AppsPageState();
}

class _AppsPageState extends State<AppsPage> {
  StreamSubscription<EngineNotification>? subscription;
  List<AppPackage> packages = const [];
  List<PackageMetadata> catalog = const [];
  bool loading = false;
  bool loadedOnce = false;
  String? error;
  String query = '';
  _ScopeFilter scope = _ScopeFilter.all;
  bool provisionedAvailable = true;
  String provisionedSource = '';
  String? provisionedError;
  String? removingKey;
  ValueNotifier<Map<String, dynamic>>? removalState;

  @override
  void initState() {
    super.initState();
    subscription = widget.engine.notifications.listen(_onNotification);
    widget.engine.addListener(_onEngineChanged);
    _loadCatalog();
    if (widget.engine.isReady) _loadPackages();
  }

  @override
  void dispose() {
    subscription?.cancel();
    widget.engine.removeListener(_onEngineChanged);
    removalState?.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    try {
      final decoded =
          jsonDecode(await rootBundle.loadString('assets/package_catalog.json'))
              as List<dynamic>;
      if (mounted)
        setState(
          () => catalog = decoded
              .map(
                (e) => PackageMetadata.fromJson(
                  (e as Map).cast<String, dynamic>(),
                ),
              )
              .toList(),
        );
    } catch (e) {
      if (mounted)
        setState(
          () => error = 'Package presentation data could not be loaded: $e',
        );
    }
  }

  void _onEngineChanged() {
    if (!mounted) return;
    if (widget.engine.isReady && !loadedOnce && !loading) _loadPackages();
    if (!widget.engine.isReady && removingKey != null) {
      removalState?.value = {
        'finished': true,
        'outcome': 'unknown',
        'message':
            'The engine exited during removal. Check Windows package state after reconnecting before retrying.',
      };
      setState(() => removingKey = null);
    }
  }

  void _onNotification(EngineNotification notification) {
    if (notification.method != 'packages.remove.progress' ||
        removalState == null)
      return;
    removalState!.value = {...notification.params, 'finished': false};
  }

  Future<void> _loadPackages() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await widget.engine.request(
        'packages.list',
        timeout: const Duration(minutes: 2),
      );
      final items = (result['packages'] as List<dynamic>? ?? const [])
          .map((e) => AppPackage.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
      if (!mounted) return;
      setState(() {
        packages = items;
        loading = false;
        loadedOnce = true;
        provisionedAvailable = result['provisionedAvailable'] as bool? ?? false;
        provisionedSource =
            result['provisionedSource'] as String? ?? 'unavailable';
        provisionedError = result['provisionedError'] as String?;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          loading = false;
          loadedOnce = true;
          error = '$e';
        });
    }
  }

  PackageMetadata? _metadataFor(AppPackage package) {
    final values = [
      package.packageKey,
      package.name,
      package.packageFullName,
      package.packageFamilyName,
      package.installLocation,
    ].map((e) => e.toLowerCase());
    for (final item in catalog) {
      final match = item.match.toLowerCase();
      if (values.any((value) => value == match || value.startsWith(match)))
        return item;
    }
    return null;
  }

  List<AppPackage> get visiblePackages {
    final needle = query.trim().toLowerCase();
    return packages.where((package) {
      if (scope == _ScopeFilter.currentUser && !package.installedForCurrentUser)
        return false;
      if (scope == _ScopeFilter.provisioned && !package.provisioned)
        return false;
      if (needle.isEmpty) return true;
      final metadata = _metadataFor(package);
      return [
        packageDisplayName(package, metadata),
        metadata?.description ?? '',
        package.name,
      ].any((value) => value.toLowerCase().contains(needle));
    }).toList()..sort(
      (a, b) => packageDisplayName(a, _metadataFor(a)).toLowerCase().compareTo(
        packageDisplayName(b, _metadataFor(b)).toLowerCase(),
      ),
    );
  }

  Future<void> _confirmRemoval(
    AppPackage package,
    PackageMetadata metadata,
  ) async {
    var accepted = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppColors.redSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.delete_forever_outlined,
                  color: AppColors.red,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text('Remove ${metadata.displayName}?')),
            ],
          ),
          content: SizedBox(
            width: 510,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'This is a complete system removal, not a normal uninstall. Windows will ask for administrator approval only after you confirm.',
                  style: TextStyle(color: AppColors.muted, height: 1.45),
                ),
                const SizedBox(height: 18),
                const _RemovalFact(
                  icon: Icons.restore_rounded,
                  title: 'Create and verify a restore point',
                  text: 'If this fails, no package change is allowed.',
                ),
                const _RemovalFact(
                  icon: Icons.people_outline_rounded,
                  title: 'Remove for every existing user',
                  text: 'All registered copies are removed.',
                ),
                const _RemovalFact(
                  icon: Icons.person_add_alt_rounded,
                  title: 'Remove from future profiles',
                  text: 'The package is deprovisioned from the system image.',
                ),
                const _RemovalFact(
                  icon: Icons.block_rounded,
                  title: 'Disable reinstall triggers',
                  text:
                      'Matching scheduled tasks and services are verified disabled.',
                ),
                const SizedBox(height: 14),
                CheckboxListTile(
                  value: accepted,
                  onChanged: (value) =>
                      setDialogState(() => accepted = value ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'I understand this changes every user profile.',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep app'),
            ),
            FilledButton(
              onPressed: accepted ? () => Navigator.pop(context, true) : null,
              style: FilledButton.styleFrom(backgroundColor: AppColors.red),
              child: const Text('Continue to UAC'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runRemoval(package, metadata);
  }

  Future<void> _runRemoval(AppPackage package, PackageMetadata metadata) async {
    removalState?.dispose();
    removalState = ValueNotifier({
      'phase': 'waitingForElevation',
      'message': 'Waiting for administrator approval…',
      'stepIndex': 0,
      'totalSteps': 4,
      'elapsedSeconds': 0,
      'finished': false,
    });
    setState(() => removingKey = package.packageKey);

    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _RemovalProgressDialog(
          name: metadata.displayName,
          state: removalState!,
        ),
      ),
    );
    try {
      final result = await widget.engine.request(
        'packages.remove',
        params: {'packageKey': package.packageKey},
        timeout: const Duration(minutes: 20),
      );
      removalState!.value = {...result, 'finished': true};
      if (result['removalStarted'] == true) await _loadPackages();
    } catch (e) {
      removalState!.value = {
        'finished': true,
        'outcome': 'failed',
        'message': '$e',
        'failureCode': e is EngineException ? e.code : 'UI_ERROR',
      };
    } finally {
      if (mounted) setState(() => removingKey = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = visiblePackages;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compactHeight = constraints.maxHeight < 520;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (compactHeight)
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'INSTALLED APPS',
                          style: TextStyle(
                            color: AppColors.teal,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Know what lives on this PC.',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton.outlined(
                    onPressed: widget.engine.isReady && !loading
                        ? _loadPackages
                        : null,
                    tooltip: 'Refresh package inventory',
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
                ],
              )
            else
              PageHeading(
                eyebrow: 'Installed apps',
                title: 'Know what lives on this PC.',
                description:
                    'Friendly names up front, technical identities only when you ask. Scope is resolved without administrator access.',
                action: OutlinedButton.icon(
                  onPressed: widget.engine.isReady && !loading
                      ? _loadPackages
                      : null,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Refresh'),
                ),
              ),
            SizedBox(height: compactHeight ? 10 : 22),
            if (!provisionedAvailable && loadedOnce) ...[
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: AppColors.amberSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.info_outline_rounded,
                      color: Color(0xFF805B12),
                      size: 19,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'System-image scope is incomplete. ${provisionedError ?? 'Windows did not expose a readable provisioned-package source.'}',
                        style: const TextStyle(
                          color: Color(0xFF805B12),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            _Filters(
              queryChanged: (value) => setState(() => query = value),
              scope: scope,
              scopeChanged: (value) => setState(() => scope = value),
              count: filtered.length,
              source: provisionedSource,
            ),
            const SizedBox(height: 12),
            Expanded(child: _buildBody(filtered)),
          ],
        );
      },
    );
  }

  Widget _buildBody(List<AppPackage> filtered) {
    if (!widget.engine.isReady)
      return SurfaceCard(
        child: DesignedState(
          icon: Icons.cable_rounded,
          title: 'Engine connection required',
          message: 'Package inventory is read by the isolated .NET engine.',
          action: FilledButton.icon(
            onPressed: widget.engine.restart,
            icon: const Icon(Icons.refresh),
            label: const Text('Reconnect'),
          ),
        ),
      );
    if (loading)
      return const SurfaceCard(
        child: DesignedState(
          icon: Icons.widgets_outlined,
          title: 'Reading installed apps…',
          message:
              'Checking current-user registrations and the provisioned system image.',
          busy: true,
        ),
      );
    if (error != null)
      return SurfaceCard(
        child: DesignedState(
          icon: Icons.error_outline_rounded,
          title: 'Inventory could not be loaded',
          message: error!,
          action: FilledButton.icon(
            onPressed: _loadPackages,
            icon: const Icon(Icons.refresh),
            label: const Text('Try again'),
          ),
        ),
      );
    if (filtered.isEmpty)
      return const SurfaceCard(
        child: DesignedState(
          icon: Icons.search_off_rounded,
          title: 'No apps match',
          message: 'Try another search or widen the scope filter.',
        ),
      );
    return SurfaceCard(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ListView.separated(
          itemCount: filtered.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final package = filtered[index];
            final metadata = _metadataFor(package);
            return _PackageRow(
              package: package,
              metadata: metadata,
              busy: removingKey == package.packageKey,
              onRemove: metadata?.completeRemovalSupported == true
                  ? () => _confirmRemoval(package, metadata!)
                  : null,
            );
          },
        ),
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.queryChanged,
    required this.scope,
    required this.scopeChanged,
    required this.count,
    required this.source,
  });
  final ValueChanged<String> queryChanged;
  final _ScopeFilter scope;
  final ValueChanged<_ScopeFilter> scopeChanged;
  final int count;
  final String source;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final search = TextField(
        onChanged: queryChanged,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search_rounded, size: 20),
          hintText: 'Search recognizable names',
          isDense: true,
        ),
      );
      final scopes = SegmentedButton<_ScopeFilter>(
        segments: const [
          ButtonSegment(value: _ScopeFilter.all, label: Text('All')),
          ButtonSegment(
            value: _ScopeFilter.currentUser,
            label: Text('This user'),
          ),
          ButtonSegment(
            value: _ScopeFilter.provisioned,
            label: Text('System image'),
          ),
        ],
        selected: {scope},
        onSelectionChanged: (value) => scopeChanged(value.first),
        showSelectedIcon: false,
      );
      final stats = Text(
        '$count apps · scope source: ${source.isEmpty ? 'pending' : source}',
        style: const TextStyle(color: AppColors.muted, fontSize: 11),
      );
      if (constraints.maxWidth > 780)
        return Row(
          children: [
            SizedBox(width: 300, child: search),
            const SizedBox(width: 12),
            scopes,
            if (constraints.maxWidth > 1120) ...[const Spacer(), stats],
          ],
        );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          search,
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [scopes, stats],
          ),
        ],
      );
    },
  );
}

class _PackageRow extends StatelessWidget {
  const _PackageRow({
    required this.package,
    required this.metadata,
    required this.busy,
    this.onRemove,
  });
  final AppPackage package;
  final PackageMetadata? metadata;
  final bool busy;
  final VoidCallback? onRemove;
  @override
  Widget build(BuildContext context) {
    final name = packageDisplayName(package, metadata);
    final description =
        metadata?.description ??
        'A packaged Windows application installed on this PC.';
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
      childrenPadding: const EdgeInsets.fromLTRB(76, 0, 20, 16),
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: _iconTint(metadata?.icon),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(_iconFor(metadata?.icon), color: AppColors.navy, size: 21),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
          const SizedBox(width: 10),
          _ScopePill(scope: package.scope),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Text(
          description,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Divider(),
              DetailLine(label: 'Package key', value: package.packageKey),
              DetailLine(label: 'Full name', value: package.packageFullName),
              DetailLine(label: 'Family', value: package.packageFamilyName),
              DetailLine(label: 'Publisher', value: package.publisher),
              DetailLine(label: 'Version', value: package.version),
              DetailLine(
                label: 'Install location',
                value: package.installLocation,
              ),
              if (onRemove != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: busy ? null : onRemove,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.red,
                    side: const BorderSide(color: AppColors.red),
                  ),
                  icon: busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline_rounded, size: 18),
                  label: Text(
                    busy ? 'Removal in progress' : 'Complete removal…',
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ScopePill extends StatelessWidget {
  const _ScopePill({required this.scope});
  final String scope;
  @override
  Widget build(BuildContext context) => StatusPill(
    label: switch (scope.toLowerCase()) {
      'both' => 'THIS USER + SYSTEM',
      'provisioned' => 'SYSTEM IMAGE',
      'peruser' || 'currentuser' => 'THIS USER',
      _ => scope.toUpperCase(),
    },
    kind: scope.toLowerCase() == 'both'
        ? StatusKind.success
        : StatusKind.neutral,
    compact: true,
  );
}

class _RemovalFact extends StatelessWidget {
  const _RemovalFact({
    required this.icon,
    required this.title,
    required this.text,
  });
  final IconData icon;
  final String title;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 18, color: AppColors.teal),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                text,
                style: const TextStyle(fontSize: 11, color: AppColors.muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _RemovalProgressDialog extends StatelessWidget {
  const _RemovalProgressDialog({required this.name, required this.state});
  final String name;
  final ValueNotifier<Map<String, dynamic>> state;
  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<Map<String, dynamic>>(
    valueListenable: state,
    builder: (context, value, _) {
      final finished = value['finished'] as bool? ?? false;
      final outcome = value['outcome'] as String?;
      final succeeded = outcome == 'succeeded';
      final cancelled =
          outcome == 'cancelled' ||
          value['cancelled'] == true ||
          value['failureCode'] == 'UAC_CANCELLED';
      final blocked = outcome == 'blocked';
      final step = (value['step'] as Map?)?.cast<String, dynamic>();
      final index = (value['stepIndex'] as num?)?.toInt() ?? 0;
      final total = (value['totalSteps'] as num?)?.toInt() ?? 4;
      final elapsed = (value['elapsedSeconds'] as num?)?.toInt() ?? 0;
      return PopScope(
        canPop: finished,
        child: AlertDialog(
          title: Text(
            finished
                ? succeeded
                      ? '$name removed'
                      : cancelled
                      ? 'Approval cancelled'
                      : blocked
                      ? 'Removal safely blocked'
                      : 'Removal needs attention'
                : index <= 1
                ? 'Creating a safety checkpoint'
                : 'Removing $name',
          ),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!finished) ...[
                  LinearProgressIndicator(
                    value: index == 0 ? null : index / total,
                    minHeight: 7,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    value['message'] as String? ?? 'Working…',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    index <= 1
                        ? 'Windows restore-point creation can take several minutes. $elapsed seconds elapsed.'
                        : 'Step $index of $total · $elapsed seconds elapsed',
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                    ),
                  ),
                  if (step != null) ...[
                    const SizedBox(height: 16),
                    SurfaceCard(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.pending_outlined,
                            size: 18,
                            color: AppColors.teal,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              step['title'] as String? ?? '',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ] else ...[
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: succeeded
                          ? AppColors.tealSoft
                          : cancelled
                          ? AppColors.surfaceAlt
                          : AppColors.redSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      succeeded
                          ? Icons.check_rounded
                          : cancelled
                          ? Icons.close_rounded
                          : Icons.warning_amber_rounded,
                      color: succeeded
                          ? AppColors.teal
                          : cancelled
                          ? AppColors.muted
                          : AppColors.red,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    value['message'] as String? ?? 'The operation ended.',
                    style: const TextStyle(height: 1.45),
                  ),
                  if (value['recoveryGuidance'] case final String guidance) ...[
                    const SizedBox(height: 12),
                    Text(
                      guidance,
                      style: const TextStyle(
                        color: AppColors.red,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ],
                  if (blocked) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'No package removal step was started.',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          actions: [
            if (finished)
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
          ],
        ),
      );
    },
  );
}

String humanizePackageName(String value) {
  final segments = value
      .trim()
      .split('.')
      .where((segment) => segment.isNotEmpty)
      .toList();
  while (segments.isNotEmpty && RegExp(r'^\d+$').hasMatch(segments.last)) {
    segments.removeLast();
  }
  if (segments.isNotEmpty && segments.first.toLowerCase() == 'microsoft') {
    segments.removeAt(0);
  }
  final readable = segments
      .join(' ')
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .replaceAllMapped(
        RegExp(r'([a-z0-9])([A-Z])'),
        (match) => '${match.group(1)} ${match.group(2)}',
      )
      .replaceAllMapped(
        RegExp(r'([A-Z]+)([A-Z][a-z])'),
        (match) => '${match.group(1)} ${match.group(2)}',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return readable.isEmpty ? 'Windows app' : readable;
}

String packageDisplayName(AppPackage package, [PackageMetadata? metadata]) {
  if (metadata != null && metadata.displayName.trim().isNotEmpty) {
    return metadata.displayName.trim();
  }

  var candidate = package.name.trim();
  final looksLikeIdentifier = RegExp(
    r'^\{?[0-9a-f]{8}-[0-9a-f-]{27,}\}?$',
    caseSensitive: false,
  ).hasMatch(candidate);
  final looksMeaningless =
      candidate.isEmpty || RegExp(r'^\d+$').hasMatch(candidate);

  if (looksLikeIdentifier || looksMeaningless) {
    final normalizedLocation = package.installLocation.replaceAll('/', r'\');
    final segments = normalizedLocation
        .split(r'\')
        .where((part) => part.trim().isNotEmpty)
        .toList();
    if (segments.isNotEmpty) {
      candidate = segments.last.split('_').first;
    }
  }

  final name = humanizePackageName(candidate).trim();
  if ((name == 'Windows app' && (looksLikeIdentifier || looksMeaningless)) ||
      name.isEmpty ||
      RegExp(r'^\d+$').hasMatch(name) ||
      RegExp(
        r'^\{?[0-9a-f]{8}-[0-9a-f-]{27,}\}?$',
        caseSensitive: false,
      ).hasMatch(name)) {
    return 'Windows system component';
  }
  return name;
}

IconData _iconFor(String? key) => switch (key) {
  'games' => Icons.sports_esports_outlined,
  'video' => Icons.movie_creation_outlined,
  'news' => Icons.newspaper_rounded,
  'calculator' => Icons.calculate_outlined,
  'photos' => Icons.photo_library_outlined,
  'paint' => Icons.palette_outlined,
  'notes' => Icons.description_outlined,
  'camera' => Icons.camera_alt_outlined,
  'snip' => Icons.content_cut_rounded,
  'help' => Icons.help_outline_rounded,
  'audio' => Icons.mic_none_rounded,
  'music' => Icons.library_music_outlined,
  'terminal' => Icons.terminal_rounded,
  'sticky' => Icons.sticky_note_2_outlined,
  'tasks' => Icons.checklist_rounded,
  'phone' => Icons.phone_android_rounded,
  'runtime' => Icons.memory_rounded,
  _ => Icons.apps_rounded,
};

Color _iconTint(String? key) => switch (key) {
  'games' || 'video' || 'music' => const Color(0xFFE5DDF0),
  'news' || 'notes' || 'sticky' => AppColors.amberSoft,
  'photos' || 'paint' || 'camera' => const Color(0xFFDCE9F1),
  _ => AppColors.tealSoft,
};
