/// A slim strip that tells the user what the app is doing about the network.
///
/// It sits above the bottom navigation rather than at the top of the screen, so
/// it never displaces a header or a gradient the way a system-style banner
/// would, and it only appears when it has something to say:
///
///  * **Offline.** Stated plainly. For a premium user it also says their
///    library is there, because the whole point of the feature is that the
///    session they were about to start still works.
///  * **Saving.** Work done offline is on its way to the server, with a count
///    so the number visibly falls rather than sitting at "syncing…" forever.
///  * **Saved.** Shown briefly once the queue drains, then it disappears.
///
/// The reassurance is the point: a student who reviewed forty cards on a bus
/// needs to see that the work is not stranded on their phone.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/offline/connectivity.dart';
import '../../core/offline/offline_access.dart';
import '../../core/offline/outbox.dart';
import '../../core/theme/app_colors.dart';

/// How long "saved" stays up after the last queued item lands.
const _confirmationDuration = Duration(seconds: 3);

enum _Mode { offline, saving, saved }

class OfflineBanner extends StatefulWidget {
  const OfflineBanner({super.key});

  @override
  State<OfflineBanner> createState() => _OfflineBannerState();
}

class _OfflineBannerState extends State<OfflineBanner> {
  Timer? _confirmationTimer;
  bool _showConfirmation = false;
  late int _lastPending;

  @override
  void initState() {
    super.initState();
    _lastPending = Outbox.pendingCount.value;
    Outbox.pendingCount.addListener(_onPendingChanged);
  }

  @override
  void dispose() {
    _confirmationTimer?.cancel();
    Outbox.pendingCount.removeListener(_onPendingChanged);
    super.dispose();
  }

  /// Catch the moment the queue empties, which is the only time "saved" is
  /// true rather than merely "nothing pending" — the latter is the normal
  /// state of an online app and deserves no banner at all.
  void _onPendingChanged() {
    final pending = Outbox.pendingCount.value;
    final justDrained = _lastPending > 0 && pending == 0;
    _lastPending = pending;
    if (!justDrained || !mounted) return;

    setState(() => _showConfirmation = true);
    _confirmationTimer?.cancel();
    _confirmationTimer = Timer(_confirmationDuration, () {
      if (mounted) setState(() => _showConfirmation = false);
    });
  }

  _Mode? _mode(bool online, int pending) {
    if (!online) return _Mode.offline;
    if (pending > 0) return _Mode.saving;
    if (_showConfirmation) return _Mode.saved;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        ConnectivityService.isOnline,
        Outbox.pendingCount,
        OfflineAccess.notifier,
      ]),
      builder: (context, _) {
        final pending = Outbox.pendingCount.value;
        final mode = _mode(ConnectivityService.isOnline.value, pending);

        return AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.bottomCenter,
          child: mode == null
              ? const SizedBox(width: double.infinity)
              : _Strip(mode: mode, pending: pending),
        );
      },
    );
  }
}

class _Strip extends StatelessWidget {
  final _Mode mode;
  final int pending;

  const _Strip({required this.mode, required this.pending});

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (mode) {
      _Mode.offline => (AppColors.surfaceVariant, AppColors.textSecondary),
      _Mode.saving => (
          AppColors.info.withValues(alpha: 0.10),
          AppColors.info,
        ),
      _Mode.saved => (
          AppColors.success.withValues(alpha: 0.12),
          AppColors.success,
        ),
    };

    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        color: background,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _Leading(mode: mode, color: foreground),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                _label,
                style: TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (mode == _Mode.saving) ...[
              const SizedBox(width: 8),
              Text(
                '$pending left',
                style: TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: foreground.withValues(alpha: 0.75),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String get _label => switch (mode) {
        // Two different promises. Only one of them is true for a free user, and
        // claiming the other would send them looking for a library that is not
        // on the device.
        _Mode.offline => OfflineAccess.enabled
            ? "You're offline — your library is ready"
            : "You're offline",
        _Mode.saving => 'Saving your offline study',
        _Mode.saved => 'Your offline study is saved',
      };
}

class _Leading extends StatelessWidget {
  final _Mode mode;
  final Color color;

  const _Leading({required this.mode, required this.color});

  @override
  Widget build(BuildContext context) {
    if (mode == _Mode.saving) {
      // A spinner is the clearest signal that something is in flight, but it
      // never stops turning — so honour the platform's reduce-motion setting
      // and let the falling count carry the progress instead.
      if (MediaQuery.of(context).disableAnimations) {
        return Icon(Icons.cloud_upload_rounded, size: 15, color: color);
      }
      return SizedBox(
        width: 13,
        height: 13,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          valueColor: AlwaysStoppedAnimation(color),
        ),
      );
    }
    return Icon(
      mode == _Mode.offline
          ? Icons.cloud_off_rounded
          : Icons.cloud_done_rounded,
      size: 15,
      color: color,
    );
  }
}
