import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_colors.dart';
import '../../models/engine_models.dart';
import '../../services/engine_service.dart';
import '../widgets/common.dart';

class StoragePage extends StatefulWidget {
  const StoragePage({super.key, required this.engine});
  final EngineService engine;
  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  StreamSubscription<EngineNotification>? subscription;
  List<VolumeInfo> volumes = const [];
  VolumeInfo? selectedVolume;
  List<ScanNode> breadcrumbs = const [];
  List<ScanNode> children = const [];
  String? scanId;
  bool loadingVolumes = false;
  bool scanning = false;
  bool loadingChildren = false;
  bool hasMore = false;
  int totalChildren = 0;
  double progress = 0;
  int filesProcessed = 0;
  int directoriesProcessed = 0;
  int bytesScanned = 0;
  String currentPath = '';
  String? error;
  String? message;
  Timer? refreshTimer;

  ScanNode? get currentNode => breadcrumbs.isEmpty ? null : breadcrumbs.last;

  @override
  void initState() {
    super.initState();
    subscription = widget.engine.notifications.listen(_onNotification);
    widget.engine.addListener(_onEngineChanged);
    if (widget.engine.isReady) _loadVolumes();
  }

  @override
  void dispose() {
    subscription?.cancel();
    refreshTimer?.cancel();
    widget.engine.removeListener(_onEngineChanged);
    super.dispose();
  }

  void _onEngineChanged() {
    if (!mounted) return;
    if (widget.engine.isReady && volumes.isEmpty && !loadingVolumes)
      _loadVolumes();
    if (!widget.engine.isReady && scanId != null) {
      refreshTimer?.cancel();
      setState(() {
        scanId = null;
        scanning = false;
        loadingChildren = false;
        breadcrumbs = const [];
        children = const [];
        error =
            'The scan belonged to an engine process that is no longer running. Reconnect, then start a fresh scan.';
      });
    }
  }

  Future<void> _loadVolumes() async {
    setState(() {
      loadingVolumes = true;
      error = null;
    });
    try {
      final result = await widget.engine.request('scan.volumes');
      final loaded = (result['volumes'] as List<dynamic>? ?? const [])
          .map((e) => VolumeInfo.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
      if (!mounted) return;
      setState(() {
        volumes = loaded;
        selectedVolume = loaded.where((v) => v.ready).firstOrNull;
        loadingVolumes = false;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          loadingVolumes = false;
          error = '$e';
        });
    }
  }

  Future<void> _startScan() async {
    final volume = selectedVolume;
    if (volume == null) return;
    setState(() {
      scanning = true;
      error = null;
      message = null;
      progress = 0;
      filesProcessed = 0;
      directoriesProcessed = 0;
      bytesScanned = 0;
      children = const [];
      breadcrumbs = const [];
    });
    try {
      final result = await widget.engine.request(
        'scan.start',
        params: {'rootPath': volume.rootPath},
      );
      final root = ScanNode.fromJson(
        (result['rootNode'] as Map).cast<String, dynamic>(),
      );
      if (!mounted) return;
      setState(() {
        scanId = result['scanId'] as String?;
        breadcrumbs = [root];
      });
      await _loadChildren(replace: true);
    } catch (e) {
      if (mounted)
        setState(() {
          scanning = false;
          error = '$e';
        });
    }
  }

  Future<void> _cancelScan() async {
    final id = scanId;
    if (id == null) return;
    try {
      await widget.engine.request('scan.cancel', params: {'scanId': id});
      if (mounted)
        setState(() {
          scanning = false;
          message =
              'Scan cancelled. The engine stopped enumerating the volume.';
        });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> _loadChildren({required bool replace}) async {
    final id = scanId;
    final node = currentNode;
    if (id == null || node == null || loadingChildren) return;
    setState(() => loadingChildren = true);
    try {
      final result = await widget.engine.request(
        'scan.children',
        params: {
          'scanId': id,
          'nodeId': node.id,
          'offset': replace ? 0 : children.length,
          'limit': 80,
        },
      );
      final loaded = (result['children'] as List<dynamic>? ?? const [])
          .map((e) => ScanNode.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
      if (!mounted || currentNode?.id != node.id) return;
      setState(() {
        children = replace ? loaded : [...children, ...loaded];
        hasMore = result['hasMore'] as bool? ?? false;
        totalChildren =
            (result['totalChildren'] as num?)?.toInt() ?? children.length;
        loadingChildren = false;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          loadingChildren = false;
          error = '$e';
        });
    }
  }

  void _queueProgressRefresh() {
    if (refreshTimer?.isActive ?? false) return;
    refreshTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted && scanId != null) _loadChildren(replace: true);
    });
  }

  void _onNotification(EngineNotification event) {
    if (!mounted || event.params['scanId'] != scanId) return;
    switch (event.method) {
      case 'scan.progress':
        setState(() {
          progress =
              (event.params['approximateProgress'] as num?)?.toDouble() ??
              progress;
          filesProcessed =
              (event.params['filesProcessed'] as num?)?.toInt() ??
              filesProcessed;
          directoriesProcessed =
              (event.params['directoriesProcessed'] as num?)?.toInt() ??
              directoriesProcessed;
          bytesScanned =
              (event.params['bytesScanned'] as num?)?.toInt() ?? bytesScanned;
          currentPath = event.params['currentPath'] as String? ?? currentPath;
        });
        _queueProgressRefresh();
      case 'scan.node.updated':
        final raw = event.params['node'];
        if (raw is Map) {
          final updated = ScanNode.fromJson(raw.cast<String, dynamic>());
          final crumbIndex = breadcrumbs.indexWhere(
            (node) => node.id == updated.id,
          );
          final childIndex = children.indexWhere(
            (node) => node.id == updated.id,
          );
          if (crumbIndex >= 0 || childIndex >= 0)
            setState(() {
              if (crumbIndex >= 0)
                breadcrumbs = [...breadcrumbs]..[crumbIndex] = updated;
              if (childIndex >= 0)
                children = [...children]..[childIndex] = updated;
            });
        }
      case 'scan.completed':
        refreshTimer?.cancel();
        setState(() {
          scanning = false;
          progress = 1;
          message = 'Scan complete. Sizes reflect allocated disk space.';
        });
        _loadChildren(replace: true);
      case 'scan.failed':
        refreshTimer?.cancel();
        setState(() {
          scanning = false;
          final detail = event.params['details'] as String? ?? '';
          if (detail.toLowerCase().contains('cancel'))
            message = 'Scan cancelled. Partial results remain available.';
          else
            error =
                event.params['message'] as String? ??
                'The scan could not continue.';
        });
    }
  }

  Future<void> _drillInto(ScanNode node) async {
    if (!node.isDirectory) return;
    setState(() {
      breadcrumbs = [...breadcrumbs, node];
      children = const [];
      hasMore = false;
      totalChildren = 0;
    });
    await _loadChildren(replace: true);
  }

  Future<void> _goToCrumb(int index) async {
    setState(() {
      breadcrumbs = breadcrumbs.take(index + 1).toList();
      children = const [];
    });
    await _loadChildren(replace: true);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeading(
          eyebrow: 'Storage map',
          title: 'See where your space went.',
          description:
              'A live map of allocated size. Open any folder to keep exploring—only one bounded level crosses the process boundary.',
          action: _buildVolumeAction(),
        ),
        const SizedBox(height: 22),
        if (error != null)
          _MessageBar(
            message: error!,
            danger: true,
            onClose: () => setState(() => error = null),
          ),
        if (message != null)
          _MessageBar(
            message: message!,
            onClose: () => setState(() => message = null),
          ),
        if (error != null || message != null) const SizedBox(height: 12),
        Expanded(child: _buildBody()),
      ],
    );
  }

  Widget _buildVolumeAction() {
    if (loadingVolumes)
      return const SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 190,
          child: DropdownButtonFormField<VolumeInfo>(
            initialValue: selectedVolume,
            decoration: const InputDecoration(
              labelText: 'Volume',
              isDense: true,
            ),
            items: volumes
                .map(
                  (v) => DropdownMenuItem(
                    value: v,
                    enabled: v.ready,
                    child: Text(
                      '${v.label.isEmpty ? 'Local disk' : v.label}  ${v.rootPath}',
                    ),
                  ),
                )
                .toList(),
            onChanged: scanning
                ? null
                : (value) => setState(() => selectedVolume = value),
          ),
        ),
        const SizedBox(width: 10),
        if (scanning)
          OutlinedButton.icon(
            onPressed: _cancelScan,
            icon: const Icon(Icons.stop_rounded, size: 18),
            label: const Text('Cancel'),
          )
        else
          FilledButton.icon(
            onPressed: widget.engine.isReady && selectedVolume != null
                ? _startScan
                : null,
            icon: const Icon(Icons.radar_rounded, size: 18),
            label: Text(scanId == null ? 'Scan' : 'Scan again'),
          ),
      ],
    );
  }

  Widget _buildBody() {
    if (!widget.engine.isReady)
      return SurfaceCard(
        child: DesignedState(
          icon: Icons.cable_rounded,
          title: 'Engine connection required',
          message: 'Storage enumeration runs in the isolated .NET engine.',
          action: FilledButton.icon(
            onPressed: widget.engine.restart,
            icon: const Icon(Icons.refresh),
            label: const Text('Reconnect'),
          ),
        ),
      );
    if (scanId == null)
      return _VolumeEmpty(volumes: volumes, selected: selectedVolume);
    return Column(
      children: [
        _ProgressStrip(
          scanning: scanning,
          progress: progress,
          files: filesProcessed,
          directories: directoriesProcessed,
          bytes: bytesScanned,
          path: currentPath,
        ),
        const SizedBox(height: 12),
        _Breadcrumbs(nodes: breadcrumbs, onSelected: _goToCrumb),
        const SizedBox(height: 12),
        Expanded(
          child: SurfaceCard(
            padding: const EdgeInsets.all(8),
            child: children.isEmpty
                ? DesignedState(
                    icon: Icons.folder_open_rounded,
                    title: loadingChildren || scanning
                        ? 'Mapping this folder…'
                        : 'This folder is empty',
                    message: scanning
                        ? 'Tiles will appear as the engine discovers allocated files.'
                        : 'There is no allocated file content to show here.',
                    busy: loadingChildren || scanning,
                  )
                : Column(
                    children: [
                      Expanded(
                        child: TreemapView(nodes: children, onOpen: _drillInto),
                      ),
                      Container(
                        height: 50,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: const BoxDecoration(
                          border: Border(
                            top: BorderSide(color: AppColors.line),
                          ),
                        ),
                        child: Row(
                          children: [
                            Text(
                              '${children.length} of $totalChildren items',
                              style: const TextStyle(
                                color: AppColors.muted,
                                fontSize: 12,
                              ),
                            ),
                            const Spacer(),
                            if (loadingChildren)
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            else if (hasMore)
                              TextButton(
                                onPressed: () => _loadChildren(replace: false),
                                child: const Text('Load next 80'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _VolumeEmpty extends StatelessWidget {
  const _VolumeEmpty({required this.volumes, required this.selected});
  final List<VolumeInfo> volumes;
  final VolumeInfo? selected;
  @override
  Widget build(BuildContext context) {
    final volume = selected;
    return SurfaceCard(
      child: DesignedState(
        icon: Icons.donut_large_rounded,
        title: volumes.isEmpty
            ? 'No ready volumes found'
            : 'Ready for a closer look',
        message: volume == null
            ? 'Connect a readable drive, then refresh the engine.'
            : '${volume.label.isEmpty ? 'Local disk' : volume.label} has ${formatBytes(volume.totalBytes)} total capacity and ${formatBytes(volume.freeBytes)} available. Start a scan to build its map.',
      ),
    );
  }
}

class _ProgressStrip extends StatelessWidget {
  const _ProgressStrip({
    required this.scanning,
    required this.progress,
    required this.files,
    required this.directories,
    required this.bytes,
    required this.path,
  });
  final bool scanning;
  final double progress;
  final int files;
  final int directories;
  final int bytes;
  final String path;
  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
    color: scanning ? AppColors.tealSoft : AppColors.surface,
    child: Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: scanning ? AppColors.teal : AppColors.navy,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            scanning ? Icons.radar_rounded : Icons.check_rounded,
            color: Colors.white,
            size: 20,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                scanning
                    ? 'Scanning · ${(progress.clamp(0, 1) * 100).toStringAsFixed(0)}%'
                    : 'Scan complete',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                path.isEmpty
                    ? '$files files · $directories folders · ${formatBytes(bytes)}'
                    : path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.muted, fontSize: 11),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Text(
          '$files files',
          style: const TextStyle(fontSize: 11, color: AppColors.muted),
        ),
      ],
    ),
  );
}

class _Breadcrumbs extends StatelessWidget {
  const _Breadcrumbs({required this.nodes, required this.onSelected});
  final List<ScanNode> nodes;
  final ValueChanged<int> onSelected;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 32,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: nodes.length,
      separatorBuilder: (_, _) => const Icon(
        Icons.chevron_right_rounded,
        size: 17,
        color: AppColors.muted,
      ),
      itemBuilder: (context, index) {
        final isLast = index == nodes.length - 1;
        return TextButton.icon(
          onPressed: isLast ? null : () => onSelected(index),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            disabledForegroundColor: AppColors.ink,
          ),
          icon: index == 0
              ? const Icon(Icons.storage_rounded, size: 16)
              : const SizedBox.shrink(),
          label: Text(
            nodes[index].name,
            style: TextStyle(
              fontWeight: isLast ? FontWeight.w700 : FontWeight.w500,
              fontSize: 12,
            ),
          ),
        );
      },
    ),
  );
}

class TreemapView extends StatelessWidget {
  const TreemapView({super.key, required this.nodes, required this.onOpen});
  final List<ScanNode> nodes;
  final ValueChanged<ScanNode> onOpen;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final tiles = _layoutTreemap(
        nodes,
        Size(constraints.maxWidth, constraints.maxHeight),
      );
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTapUp: (details) {
            for (final tile in tiles.reversed) {
              if (tile.rect.contains(details.localPosition)) {
                onOpen(tile.node);
                break;
              }
            }
          },
          child: CustomPaint(
            size: Size.infinite,
            painter: _TreemapPainter(tiles),
          ),
        ),
      );
    },
  );
}

class _TreemapTile {
  const _TreemapTile(this.node, this.rect, this.color);
  final ScanNode node;
  final Rect rect;
  final Color color;
}

List<_TreemapTile> _layoutTreemap(List<ScanNode> source, Size size) {
  final nodes = source.where((node) => node.sizeBytes > 0).toList()
    ..sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
  if (nodes.isEmpty || size.isEmpty) return const [];
  final total = nodes.fold<double>(
    0,
    (sum, node) => sum + math.max(1, node.sizeBytes),
  );
  var remaining = Rect.fromLTWH(0, 0, size.width, size.height);
  var remainingWeight = total;
  final tiles = <_TreemapTile>[];
  for (var i = 0; i < nodes.length; i++) {
    final weight = math.max(1, nodes[i].sizeBytes).toDouble();
    Rect rect;
    if (i == nodes.length - 1 || remainingWeight <= weight) {
      rect = remaining;
    } else if (remaining.width >= remaining.height) {
      final width = remaining.width * weight / remainingWeight;
      rect = Rect.fromLTWH(
        remaining.left,
        remaining.top,
        width,
        remaining.height,
      );
      remaining = Rect.fromLTWH(
        remaining.left + width,
        remaining.top,
        remaining.width - width,
        remaining.height,
      );
    } else {
      final height = remaining.height * weight / remainingWeight;
      rect = Rect.fromLTWH(
        remaining.left,
        remaining.top,
        remaining.width,
        height,
      );
      remaining = Rect.fromLTWH(
        remaining.left,
        remaining.top + height,
        remaining.width,
        remaining.height - height,
      );
    }
    remainingWeight -= weight;
    if (rect.width >= 2 && rect.height >= 2)
      tiles.add(
        _TreemapTile(
          nodes[i],
          rect.deflate(2),
          AppColors.treemap[i % AppColors.treemap.length],
        ),
      );
  }
  return tiles;
}

class _TreemapPainter extends CustomPainter {
  const _TreemapPainter(this.tiles);
  final List<_TreemapTile> tiles;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final tile in tiles) {
      paint.color = tile.color;
      canvas.drawRRect(
        RRect.fromRectAndRadius(tile.rect, const Radius.circular(8)),
        paint,
      );
      if (tile.rect.width > 80 && tile.rect.height > 46) {
        final name = TextPainter(
          text: TextSpan(
            text: tile.node.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          maxLines: 1,
          ellipsis: '…',
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: tile.rect.width - 20);
        final sizeText = TextPainter(
          text: TextSpan(
            text: formatBytes(tile.node.sizeBytes),
            style: TextStyle(
              color: Colors.white.withValues(alpha: .78),
              fontSize: 10,
            ),
          ),
          maxLines: 1,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: tile.rect.width - 20);
        name.paint(canvas, Offset(tile.rect.left + 10, tile.rect.top + 9));
        if (tile.rect.height > 66)
          sizeText.paint(
            canvas,
            Offset(tile.rect.left + 10, tile.rect.top + 28),
          );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TreemapPainter oldDelegate) =>
      oldDelegate.tiles != tiles;
}

class _MessageBar extends StatelessWidget {
  const _MessageBar({
    required this.message,
    required this.onClose,
    this.danger = false,
  });
  final String message;
  final VoidCallback onClose;
  final bool danger;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: danger ? AppColors.redSoft : AppColors.tealSoft,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        Icon(
          danger ? Icons.error_outline : Icons.check_circle_outline,
          size: 18,
          color: danger ? AppColors.red : AppColors.teal,
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            message,
            style: TextStyle(
              fontSize: 12,
              color: danger ? AppColors.red : AppColors.teal,
            ),
          ),
        ),
        IconButton(
          onPressed: onClose,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.close, size: 17),
        ),
      ],
    ),
  );
}
