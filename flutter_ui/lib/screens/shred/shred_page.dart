import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/app_colors.dart';
import '../../models/engine_models.dart';
import '../../services/engine_service.dart';
import '../widgets/common.dart';

class ShredPage extends StatefulWidget {
  const ShredPage({super.key, required this.engine});
  final EngineService engine;
  @override
  State<ShredPage> createState() => _ShredPageState();
}

class _ShredPageState extends State<ShredPage> {
  StreamSubscription<EngineNotification>? subscription;
  Map<String, dynamic>? review;
  Map<String, dynamic>? result;
  Map<String, dynamic>? progress;
  bool enablingDrop = false;
  bool dropEnabled = false;
  bool inspecting = false;
  bool shredding = false;
  int? enabledEnginePid;
  String? error;

  @override
  void initState() {
    super.initState();
    subscription = widget.engine.notifications.listen(_onNotification);
    widget.engine.addListener(_onEngineChanged);
    if (widget.engine.isReady) _enableDropTarget();
  }

  @override
  void dispose() {
    subscription?.cancel();
    widget.engine.removeListener(_onEngineChanged);
    if (widget.engine.isReady)
      unawaited(
        widget.engine
            .request(
              'secureDelete.dropTarget.disable',
              timeout: const Duration(seconds: 2),
            )
            .catchError((_) => <String, dynamic>{}),
      );
    super.dispose();
  }

  void _onEngineChanged() {
    if (!mounted) return;
    if (widget.engine.isReady &&
        enabledEnginePid != widget.engine.enginePid &&
        !enablingDrop)
      _enableDropTarget();
    if (!widget.engine.isReady &&
        (review != null || shredding || dropEnabled)) {
      setState(() {
        enabledEnginePid = null;
        dropEnabled = false;
        review = null;
        inspecting = false;
        shredding = false;
        progress = null;
        error =
            'The engine stopped, so the reviewed selection was invalidated. Reconnect and drop the files again.';
      });
    }
  }

  Future<void> _enableDropTarget() async {
    setState(() {
      enablingDrop = true;
      dropEnabled = false;
    });
    try {
      final response = await widget.engine.request(
        'secureDelete.dropTarget.enable',
        params: {'uiPid': pid},
      );
      if (!mounted) return;
      setState(() {
        enablingDrop = false;
        dropEnabled = response['enabled'] as bool? ?? false;
        enabledEnginePid = widget.engine.enginePid;
        if (!dropEnabled)
          error =
              response['message'] as String? ??
              'Explorer drag-and-drop could not be enabled.';
      });
    } catch (e) {
      if (mounted)
        setState(() {
          enablingDrop = false;
          dropEnabled = false;
          error = '$e';
        });
    }
  }

  void _onNotification(EngineNotification notification) {
    if (!mounted) return;
    if (notification.method == 'secureDelete.filesDropped') {
      final paths = (notification.params['paths'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList();
      if (paths.isNotEmpty) _inspect(paths);
    } else if (notification.method == 'secureDelete.progress' && shredding) {
      setState(() => progress = notification.params);
    }
  }

  Future<void> _inspect(List<String> paths) async {
    if (shredding) return;
    setState(() {
      inspecting = true;
      review = null;
      result = null;
      progress = null;
      error = null;
    });
    try {
      final response = await widget.engine.request(
        'secureDelete.inspect',
        params: {'paths': paths},
        timeout: const Duration(minutes: 2),
      );
      if (mounted)
        setState(() {
          review = response;
          inspecting = false;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          inspecting = false;
          error = '$e';
        });
    }
  }

  Future<void> _showConfirmation() async {
    final snapshot = review;
    if (snapshot == null || snapshot['canDelete'] != true) return;
    final controller = TextEditingController();
    var exact = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.shield_outlined, color: AppColors.red),
              SizedBox(width: 10),
              Text('Last safety check'),
            ],
          ),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${(snapshot['files'] as List?)?.length ?? 0} files · ${formatBytes(snapshot['totalBytes'])} · ${snapshot['passes'] ?? 3} overwrite passes',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                const Text(
                  'This cannot be undone. The engine will recheck file identity and locks before writing, then overwrite, flush, rename, and delete every reviewed file.',
                  style: TextStyle(color: AppColors.muted, height: 1.45),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: controller,
                  autofocus: true,
                  onChanged: (value) =>
                      setDialogState(() => exact = value == 'SHRED'),
                  decoration: const InputDecoration(
                    labelText: 'Type SHRED to confirm',
                    hintText: 'SHRED',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: exact ? () => Navigator.pop(context, true) : null,
              style: FilledButton.styleFrom(backgroundColor: AppColors.red),
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('Permanently shred'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (confirmed == true && mounted) await _startShred();
  }

  Future<void> _startShred() async {
    final selectionId = review?['selectionId'] as String?;
    if (selectionId == null) return;
    setState(() {
      shredding = true;
      result = null;
      error = null;
      progress = {
        'progress': 0.0,
        'message': 'Rechecking every file…',
        'phase': 'validating',
      };
    });
    try {
      final response = await widget.engine.request(
        'secureDelete.start',
        params: {'selectionId': selectionId, 'confirmation': 'SHRED'},
        timeout: const Duration(hours: 2),
      );
      if (mounted)
        setState(() {
          result = response;
          shredding = false;
          review = null;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          shredding = false;
          review = null;
          error = '$e';
        });
    }
  }

  void _clearReview() => setState(() {
    review = null;
    result = null;
    progress = null;
    error = null;
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const PageHeading(
        eyebrow: 'Secure delete',
        title: 'Some files should truly leave.',
        description:
            'Drop files from Explorer. Nothing is changed until review is complete and you type the exact confirmation.',
      ),
      const SizedBox(height: 22),
      if (error != null) ...[
        _ErrorBanner(
          message: error!,
          onDismiss: () => setState(() => error = null),
        ),
        const SizedBox(height: 12),
      ],
      Expanded(child: _body()),
    ],
  );

  Widget _body() {
    if (!widget.engine.isReady)
      return SurfaceCard(
        child: DesignedState(
          icon: Icons.cable_rounded,
          title: 'Engine connection required',
          message:
              'File inspection and deletion happen only in the isolated .NET engine.',
          action: FilledButton.icon(
            onPressed: widget.engine.restart,
            icon: const Icon(Icons.refresh),
            label: const Text('Reconnect'),
          ),
        ),
      );
    if (shredding) return _ShredProgress(progress: progress ?? const {});
    if (result != null)
      return _ShredResult(result: result!, onDone: _clearReview);
    if (inspecting)
      return const SurfaceCard(
        child: DesignedState(
          icon: Icons.manage_search_rounded,
          title: 'Checking every file…',
          message:
              'Confirming file identity and asking Windows which processes hold open handles.',
          busy: true,
        ),
      );
    if (review != null)
      return _ReviewPanel(
        review: review!,
        onCancel: _clearReview,
        onConfirm: _showConfirmation,
      );
    return _DropEmpty(
      enabled: dropEnabled,
      enabling: enablingDrop,
      onRetry: _enableDropTarget,
    );
  }
}

class _DropEmpty extends StatelessWidget {
  const _DropEmpty({
    required this.enabled,
    required this.enabling,
    required this.onRetry,
  });
  final bool enabled;
  final bool enabling;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final zone = Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: enabled ? AppColors.teal : AppColors.line,
            width: enabled ? 1.5 : 1,
          ),
        ),
        child: DesignedState(
          icon: Icons.file_download_outlined,
          title: enabling
              ? 'Preparing the drop zone…'
              : enabled
              ? 'Drop files anywhere in this window'
              : 'Explorer drop is unavailable',
          message: enabled
              ? 'Files are inspected first. Folders and reparse points are rejected, and locked files name the process holding them.'
              : 'The engine could not register this window as an Explorer drop target.',
          busy: enabling,
          action: !enabled && !enabling
              ? OutlinedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Try again'),
                )
              : null,
        ),
      );
      final notes = SurfaceCard(
        color: AppColors.navy,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.lock_outline_rounded,
              color: AppColors.lime,
              size: 26,
            ),
            const Spacer(),
            const Text(
              'Three deliberate passes',
              style: TextStyle(
                color: AppColors.white,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Random data, zeroes, then fresh random data. Every pass is flushed before the file is truncated and renamed.',
              style: TextStyle(
                color: AppColors.white.withValues(alpha: .65),
                fontSize: 12,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'On SSDs, hardware wear-leveling can retain remapped cells. Device encryption or manufacturer secure erase is stronger for whole-device disposal.',
              style: TextStyle(
                color: AppColors.white.withValues(alpha: .48),
                fontSize: 10,
                height: 1.4,
              ),
            ),
            const Spacer(),
          ],
        ),
      );
      if (constraints.maxWidth > 820)
        return Row(
          children: [
            Expanded(flex: 3, child: zone),
            const SizedBox(width: 16),
            Expanded(flex: 2, child: notes),
          ],
        );
      return Column(
        children: [
          Expanded(child: zone),
          const SizedBox(height: 12),
          SizedBox(height: 190, child: notes),
        ],
      );
    },
  );
}

class _ReviewPanel extends StatelessWidget {
  const _ReviewPanel({
    required this.review,
    required this.onCancel,
    required this.onConfirm,
  });
  final Map<String, dynamic> review;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;
  @override
  Widget build(BuildContext context) {
    final files = (review['files'] as List<dynamic>? ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>())
        .toList();
    final canDelete = review['canDelete'] as bool? ?? false;
    return Column(
      children: [
        SurfaceCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          color: canDelete ? AppColors.tealSoft : AppColors.amberSoft,
          child: Row(
            children: [
              Icon(
                canDelete
                    ? Icons.verified_outlined
                    : Icons.lock_outline_rounded,
                color: canDelete ? AppColors.teal : const Color(0xFF805B12),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      canDelete
                          ? 'All files are ready for review'
                          : 'Deletion is blocked',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      '${files.length} files · ${formatBytes(review['totalBytes'])} · review expires ${_expiryLabel(review['expiresAtUtc'])}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(onPressed: onCancel, child: const Text('Clear')),
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: canDelete ? onConfirm : null,
                style: FilledButton.styleFrom(backgroundColor: AppColors.red),
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                label: const Text('Review & confirm'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: SurfaceCard(
            padding: EdgeInsets.zero,
            child: ListView.separated(
              itemCount: files.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) =>
                  _FileReviewRow(file: files[index]),
            ),
          ),
        ),
      ],
    );
  }
}

class _FileReviewRow extends StatelessWidget {
  const _FileReviewRow({required this.file});
  final Map<String, dynamic> file;
  @override
  Widget build(BuildContext context) {
    final ready = file['state'] == 'ready';
    final locks = (file['lockingProcesses'] as List<dynamic>? ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>())
        .toList();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: ready ? AppColors.tealSoft : AppColors.redSoft,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              ready
                  ? Icons.insert_drive_file_outlined
                  : Icons.lock_outline_rounded,
              color: ready ? AppColors.teal : AppColors.red,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        file['name'] as String? ?? 'Unknown file',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      label: ready
                          ? 'READY'
                          : '${file['state'] ?? 'BLOCKED'}'.toUpperCase(),
                      kind: ready ? StatusKind.success : StatusKind.danger,
                      compact: true,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${file['path'] ?? ''} · ${formatBytes(file['sizeBytes'])}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.muted, fontSize: 11),
                ),
                if (!ready) ...[
                  const SizedBox(height: 6),
                  Text(
                    file['message'] as String? ??
                        'This file cannot be deleted.',
                    style: const TextStyle(color: AppColors.red, fontSize: 11),
                  ),
                  for (final process in locks)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        'Held by ${process['displayName'] ?? process['name'] ?? 'process'} (PID ${process['pid'] ?? '—'})',
                        style: const TextStyle(
                          color: AppColors.red,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ShredProgress extends StatelessWidget {
  const _ShredProgress({required this.progress});
  final Map<String, dynamic> progress;
  @override
  Widget build(BuildContext context) {
    final value = (progress['progress'] as num?)?.toDouble() ?? 0;
    final pass = (progress['passIndex'] as num?)?.toInt() ?? 0;
    final passCount = (progress['passCount'] as num?)?.toInt() ?? 3;
    return SurfaceCard(
      color: AppColors.navy,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: AppColors.white.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Icon(
                  Icons.security_rounded,
                  color: AppColors.lime,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                progress['message'] as String? ?? 'Securely deleting…',
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: 23,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                progress['fileName'] as String? ?? 'Rechecking selection',
                style: TextStyle(
                  color: AppColors.white.withValues(alpha: .6),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 22),
              LinearProgressIndicator(
                value: value.clamp(0, 1),
                minHeight: 8,
                color: AppColors.lime,
                backgroundColor: AppColors.white.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(99),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    pass == 0 ? 'Validation' : 'Pass $pass of $passCount',
                    style: TextStyle(
                      color: AppColors.white.withValues(alpha: .62),
                      fontSize: 11,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${(value * 100).toStringAsFixed(0)}%',
                    style: const TextStyle(
                      color: AppColors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShredResult extends StatelessWidget {
  const _ShredResult({required this.result, required this.onDone});
  final Map<String, dynamic> result;
  final VoidCallback onDone;
  @override
  Widget build(BuildContext context) {
    final success = result['succeeded'] == true;
    final files = (result['files'] as List<dynamic>? ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>())
        .toList();
    return SurfaceCard(
      child: Column(
        children: [
          Expanded(
            child: DesignedState(
              icon: success ? Icons.check_rounded : Icons.warning_amber_rounded,
              title: success
                  ? 'Files permanently deleted'
                  : 'Some files need attention',
              message:
                  result['message'] as String? ?? 'Secure delete finished.',
              action: FilledButton(
                onPressed: onDone,
                child: const Text('Shred more files'),
              ),
            ),
          ),
          if (files.isNotEmpty)
            Container(
              constraints: const BoxConstraints(maxHeight: 190),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              child: ListView.builder(
                itemCount: files.length,
                itemBuilder: (context, index) {
                  final file = files[index];
                  final deleted = file['state'] == 'deleted';
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      deleted
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      color: deleted ? AppColors.teal : AppColors.red,
                    ),
                    title: Text(
                      file['name'] as String? ??
                          file['path'] as String? ??
                          'File',
                    ),
                    subtitle: Text(file['message'] as String? ?? ''),
                    trailing: Text(
                      '${file['passesCompleted'] ?? 0} passes',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});
  final String message;
  final VoidCallback onDismiss;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: AppColors.redSoft,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        const Icon(Icons.error_outline, size: 18, color: AppColors.red),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(fontSize: 12, color: AppColors.red),
          ),
        ),
        IconButton(
          onPressed: onDismiss,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.close, size: 17),
        ),
      ],
    ),
  );
}

String _expiryLabel(dynamic value) {
  if (value is! String) return 'soon';
  final date = DateTime.tryParse(value)?.toLocal();
  if (date == null) return 'soon';
  final minute = date.minute.toString().padLeft(2, '0');
  return '${date.hour}:$minute';
}
