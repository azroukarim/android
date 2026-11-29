import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../data/update_service.dart';
import '../l10n/app_localizations.dart';
import '../theme.dart';
import 'tv_focus.dart';

/// Drives the update prompt at startup and the manual check in Settings.
class UpdatePrompter with WidgetsBindingObserver {
  UpdatePrompter._() {
    WidgetsBinding.instance.addObserver(this);
  }

  static final UpdatePrompter I = UpdatePrompter._();

  bool _startupStarted = false;
  bool _observerAdded = true;
  File? _pendingFile;

  /// Called once on the first frame of the app.
  Future<void> checkOnStartup(GlobalKey<NavigatorState> navigatorKey) async {
    if (_startupStarted) return;
    _startupStarted = true;
    // Let the home screen settle before covering it with a dialog.
    await Future<void>.delayed(const Duration(seconds: 3));
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    UpdateInfo? info;
    try {
      info = await UpdateService.I.check();
    } catch (_) {
      // Offline or GitHub unavailable: stay silent, the app still works.
      return;
    }
    if (!context.mounted || info == null) return;
    await showAvailable(context, info);
  }

  /// Called from the Settings tile; always reports the result.
  Future<void> checkManually(BuildContext context) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _CheckingDialog(),
    );
    UpdateInfo? info;
    Object? error;
    try {
      info = await UpdateService.I.check();
    } catch (caught) {
      error = caught;
    }
    if (!context.mounted) return;
    if (navigator.canPop()) navigator.pop();
    if (error != null) {
      await _message(
        context,
        icon: Icons.cloud_off_rounded,
        titleKey: 'update.checkFailedTitle',
        bodyKey: 'update.checkFailed',
      );
      return;
    }
    if (info == null) {
      await _message(
        context,
        icon: Icons.check_circle_outline_rounded,
        titleKey: 'update.upToDateTitle',
        bodyKey: 'update.upToDate',
        params: {'version': kAppVersion},
      );
      return;
    }
    await showAvailable(context, info);
  }

  Future<void> showAvailable(BuildContext context, UpdateInfo info) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => _UpdateDialog(info: info),
    );
    if (accepted != true || !context.mounted) return;
    await _downloadAndInstall(context, info);
  }

  Future<void> _downloadAndInstall(
    BuildContext context,
    UpdateInfo info,
  ) async {
    final remote = await UpdateService.I.fileForDevice(info);
    if (remote == null) {
      await _message(
        context,
        icon: Icons.devices_other_rounded,
        titleKey: 'update.noFileTitle',
        bodyKey: 'update.noFile',
      );
      return;
    }

    final percent = ValueNotifier<int?>(null);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DownloadDialog(percent: percent, version: info.version),
    );
    try {
      final apk = await UpdateService.I.download(
        remote,
        onProgress: (received, total) {
          percent.value = total > 0 ? (received * 100) ~/ total : null;
        },
      );
      _closeDialog(context);
      if (!context.mounted) return;
      if (!await UpdateService.I.canInstall()) {
        await _askForPermission(context, apk);
        return;
      }
      await UpdateService.I.install(apk);
    } catch (error) {
      _closeDialog(context);
      if (!context.mounted) return;
      final key = error is UpdateChecksumException
          ? 'update.checksumFailed'
          : 'update.downloadFailed';
      await _message(
        context,
        icon: Icons.error_outline_rounded,
        titleKey: 'update.failedTitle',
        bodyKey: key,
      );
    }
  }

  Future<void> _askForPermission(BuildContext context, File apk) async {
    final open = await showDialog<bool>(
      context: context,
      builder: (_) => const _PermissionDialog(),
    );
    if (open != true) return;
    // Keep the verified APK ready: once the user returns from Android's
    // settings, didChangeAppLifecycleState launches the installer.
    _pendingFile = apk;
    if (!_observerAdded) {
      WidgetsBinding.instance.addObserver(this);
      _observerAdded = true;
    }
    await UpdateService.I.openInstallSettings();
  }

  Future<void> _message(
    BuildContext context, {
    required IconData icon,
    required String titleKey,
    required String bodyKey,
    Map<String, String> params = const {},
  }) async {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _NoticeDialog(
        icon: icon,
        titleKey: titleKey,
        bodyKey: bodyKey,
        params: params,
      ),
    );
  }

  void _closeDialog(BuildContext context) {
    final navigator = Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) navigator.pop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final pending = _pendingFile;
    if (pending == null) return;
    unawaited(() async {
      if (!await UpdateService.I.canInstall()) return;
      _pendingFile = null;
      if (_observerAdded) {
        WidgetsBinding.instance.removeObserver(this);
        _observerAdded = false;
      }
      try {
        await UpdateService.I.install(pending);
      } catch (_) {
        // The user can retry from Settings > UPDATE.
      }
    }());
  }
}

class _CheckingDialog extends StatelessWidget {
  const _CheckingDialog();

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: false,
      child: Dialog(
        backgroundColor: kPanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: kAccent),
              const SizedBox(height: 18),
              Text(
                S.of(context).t('update.checking'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UpdateDialog extends StatelessWidget {
  final UpdateInfo info;

  const _UpdateDialog({required this.info});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Dialog(
      backgroundColor: kPanel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 26, 28, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.system_update_alt_rounded,
                color: kAccent,
                size: 46,
              ),
              const SizedBox(height: 14),
              Text(
                s.t('update.title'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                s.t('update.body', {
                  'version': info.version,
                  'current': kAppVersion,
                }),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: kDim,
                  fontSize: 15,
                  height: 1.4,
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (info.notes.trim().isNotEmpty) ...[
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 110),
                  child: SingleChildScrollView(
                    child: Text(
                      '${s.t('update.notes')}\n${info.notes.trim()}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: _ActionButton(
                      label: s.t('update.later'),
                      icon: Icons.close_rounded,
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: _ActionButton(
                      label: s.t('update.now'),
                      icon: Icons.download_rounded,
                      accent: kPurple,
                      autofocus: true,
                      onTap: () => Navigator.of(context).pop(true),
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

class _DownloadDialog extends StatelessWidget {
  final ValueNotifier<int?> percent;
  final String version;

  const _DownloadDialog({required this.percent, required this.version});

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: false,
      child: Dialog(
        backgroundColor: kPanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 26, 28, 26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.download_rounded, color: kAccent, size: 40),
                const SizedBox(height: 14),
                Text(
                  S.of(context).t('update.downloading'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Streamplayer $version',
                  style: const TextStyle(color: kDim, fontSize: 13),
                ),
                const SizedBox(height: 22),
                ValueListenableBuilder<int?>(
                  valueListenable: percent,
                  builder: (context, value, _) => Column(
                    children: [
                      LinearProgressIndicator(
                        value: value == null ? null : value / 100.0,
                        minHeight: 8,
                        backgroundColor: Colors.white.withValues(alpha: 0.12),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          kAccent,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        value == null
                            ? S.of(context).t('update.downloading')
                            : S.of(context).t('update.percent', {
                                'percent': '$value',
                              }),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PermissionDialog extends StatelessWidget {
  const _PermissionDialog();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Dialog(
      backgroundColor: kPanel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 26, 28, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_open_rounded, color: kAccent, size: 46),
              const SizedBox(height: 14),
              Text(
                s.t('update.permissionTitle'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                s.t('update.permissionBody'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: kDim,
                  fontSize: 14,
                  height: 1.4,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: _ActionButton(
                      label: s.t('update.later'),
                      icon: Icons.close_rounded,
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: _ActionButton(
                      label: s.t('update.openSettings'),
                      icon: Icons.settings_rounded,
                      accent: kPurple,
                      autofocus: true,
                      onTap: () => Navigator.of(context).pop(true),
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

class _NoticeDialog extends StatelessWidget {
  final IconData icon;
  final String titleKey;
  final String bodyKey;
  final Map<String, String> params;

  const _NoticeDialog({
    required this.icon,
    required this.titleKey,
    required this.bodyKey,
    required this.params,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Dialog(
      backgroundColor: kPanel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 26, 28, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: kAccent, size: 42),
              const SizedBox(height: 14),
              Text(
                s.t(titleKey),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                s.t(bodyKey, params),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: kDim,
                  fontSize: 14,
                  height: 1.4,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: _ActionButton(
                  label: s.t('update.close'),
                  icon: Icons.check_rounded,
                  accent: kPurple,
                  autofocus: true,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatefulWidget {
  final String label;
  final IconData icon;
  final Color? accent;
  final bool autofocus;
  final VoidCallback onTap;

  const _ActionButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.accent,
    this.autofocus = false,
  });

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent ?? Colors.white;
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (focused) {
        if (mounted) setState(() => _focused = focused);
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          height: 54,
          decoration: BoxDecoration(
            color: widget.accent == null
                ? (_focused ? Colors.white.withValues(alpha: 0.14) : kPanelAlt)
                : accent.withValues(alpha: _focused ? 0.34 : 0.18),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _focused ? Colors.white : accent.withValues(alpha: 0.45),
              width: _focused ? 2.4 : 1.2,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(widget.icon, color: Colors.white, size: 21),
              const SizedBox(width: 9),
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
