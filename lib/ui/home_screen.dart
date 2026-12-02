import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/license_service.dart';
import '../data/refresh_service.dart';
import '../data/remote_playlist_service.dart';
import '../data/repository.dart';
import '../l10n/app_localizations.dart';
import '../theme.dart';
import 'app_backdrop.dart';
import 'back_guard.dart';
import 'settings_screen.dart';
import 'tv_focus.dart';

/// IB Player Pro style home screen: a colourful gradient background, the
/// account expiry in the top-right corner, a large "En direct" tile and the
/// Films / Séries / Compte / Changer la liste tiles next to it.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // Ignore the duplicate BACK some TV boxes send after leaving a
        // screen; only a deliberate BACK from Home closes the app.
        if (!BackGuard.allow()) return;
        SystemNavigator.pop();
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            const AppBackdrop(),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 16,
                ),
                child: Stack(
                  children: [
                    Column(
                      children: [
                        // Room for the logo pinned in the top-left corner.
                        const SizedBox(height: 62),
                        Expanded(
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: SizedBox(
                                width: 673,
                                height: 210,
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _MenuTile(
                                      icon: Icons.live_tv_rounded,
                                      label: S.of(context).t('home.live'),
                                      width: 190,
                                      height: 210,
                                      big: true,
                                      autofocus: true,
                                      onTap: () => _openLive(context),
                                    ),
                                    const SizedBox(width: 18),
                                    Column(
                                      children: [
                                        _MenuTile(
                                          icon:
                                              Icons.play_circle_outline_rounded,
                                          label: S.of(context).t('home.movies'),
                                          width: 140,
                                          height: 95,
                                          onTap: () => Navigator.pushNamed(
                                            context,
                                            '/movies',
                                          ),
                                        ),
                                        const SizedBox(height: 20),
                                        _MenuTile(
                                          icon: Icons.people_outline_rounded,
                                          label: S
                                              .of(context)
                                              .t('home.account'),
                                          width: 140,
                                          height: 95,
                                          onTap: () => _showAccount(context),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(width: 16),
                                    Column(
                                      children: [
                                        _MenuTile(
                                          icon: Icons.movie_creation_outlined,
                                          label: S.of(context).t('home.series'),
                                          width: 140,
                                          height: 95,
                                          onTap: () => Navigator.pushNamed(
                                            context,
                                            '/series',
                                          ),
                                        ),
                                        const SizedBox(height: 20),
                                        _MenuTile(
                                          icon: Icons.swap_horiz_rounded,
                                          label: S
                                              .of(context)
                                              .t('home.changeList'),
                                          width: 140,
                                          height: 95,
                                          onTap: () => Navigator.pushNamed(
                                            context,
                                            '/setup',
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(width: 14),
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _OutlineButton(
                                          icon: Icons.settings_outlined,
                                          label: S
                                              .of(context)
                                              .t('home.settings'),
                                          onTap: () => _showSettings(context),
                                        ),
                                        const SizedBox(height: 17),
                                        _OutlineButton(
                                          icon: Icons.refresh_rounded,
                                          label: S.of(context).t('home.reload'),
                                          onTap: () => _reload(context),
                                        ),
                                        const SizedBox(height: 17),
                                        _OutlineButton(
                                          icon:
                                              Icons.power_settings_new_rounded,
                                          label: S.of(context).t('home.quit'),
                                          onTap: () => _confirmExit(context),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Text(
                          S.of(context).t('home.version', {
                            'version': kAppVersion,
                          }),
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                    ),
                    const Positioned(top: 0, left: 0, child: _Logo()),
                    const Positioned(top: 6, right: 24, child: _TopStatus()),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Opens the channel list. When the app is still refreshing the catalogue,
  /// a blocking wait screen is shown (all the buttons are disabled) until the
  /// channels are ready, then the bouquet list opens.
  Future<void> _openLive(BuildContext context) async {
    if ((RefreshService.I.running.value &&
            !RefreshService.I.backgroundCatalog.value) ||
        !RefreshService.I.channelsReady.value) {
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierLabel: 'channels',
        barrierColor: Colors.black.withValues(alpha: 0.82),
        transitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, _, _) => const _ChannelsGate(),
      );
    }
    if (!context.mounted) return;
    Navigator.pushNamed(context, '/live');
  }

  Future<void> _reload(BuildContext context) async {
    final repo = Repository.I;
    final c = repo.config;
    if (c == null) {
      _snack(context, S.of(context).t('home.noPlaylist'));
      return;
    }

    // An M3U playlist whose cache is empty is downloaded again (with retries)
    // and a progress dialog is shown.
    if (c.type == 'm3u' && !await repo.hasStoredData()) {
      if (!context.mounted) return;
      final progress = ValueNotifier<double>(0);
      final status = ValueNotifier<String>(S.of(context).t('home.connecting'));
      final navigator = Navigator.of(context, rootNavigator: true);
      var open = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ImportDialog(progress: progress, status: status),
      ).whenComplete(() => open = false);
      String? error;
      try {
        await repo.importM3u(
          c.url,
          playlistId: c.id,
          onProgress: (p, s) {
            progress.value = p;
            status.value = s;
          },
        );
        await repo.reload();
      } catch (e) {
        error = '$e';
      }
      if (open) navigator.pop();
      if (!context.mounted) return;
      _snack(
        context,
        error == null
            ? S.of(context).t('home.imported')
            : S.of(context).t('home.importFailed', {'error': error}),
      );
      return;
    }

    await repo.reload();
    await repo.quickRefresh();
    if (!context.mounted) return;
    _snack(
      context,
      repo.refreshStatus.value.isEmpty
          ? S.of(context).t('home.refreshed')
          : repo.refreshStatus.value,
    );
  }

  void _snack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xEE12111E),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _showAccount(BuildContext context) async {
    final c = Repository.I.config;
    DeviceIdentity identity;
    try {
      identity = await LicenseService.I.identity();
    } on Object {
      identity = const DeviceIdentity();
    }
    if (!context.mounted) return;
    final candidates = LicenseService.I.candidates(identity);
    final fingerprint = candidates.isEmpty ? null : candidates.first;
    final deviceKey = LicenseService.I.deviceKey(identity);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kPanel,
        title: Text(
          S.of(ctx).t('home.account'),
          style: const TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _infoRow(S.of(ctx).t('home.playlist'), c?.name ?? '-'),
            _infoRow(S.of(ctx).t('home.type'), (c?.type ?? '-').toUpperCase()),
            if (c != null && c.type == 'xtream')
              _infoRow(S.of(ctx).t('home.server'), c.url),
            if (c != null && c.username.isNotEmpty)
              _infoRow(S.of(ctx).t('home.user'), c.username),
            _infoRow(
              S.of(ctx).t('home.expiresOn'),
              (c?.expiry.isNotEmpty ?? false) ? _formatExpiry(c!.expiry) : '-',
            ),
            if (fingerprint != null)
              _infoRow('Identifiant', fingerprint),
            if (deviceKey != null) _infoRow('Clé appareil', deviceKey),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final count = await RemotePlaylistService.I.sync();
              await RemotePlaylistService.I.report();
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              messenger.showSnackBar(
                SnackBar(
                  content: Text(
                    count > 0
                        ? '$count playlist(s) reçue(s)'
                        : 'Aucune playlist en attente',
                  ),
                ),
              );
            },
            child: const Text('Recevoir une playlist'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(S.of(ctx).t('home.close')),
          ),
        ],
      ),
    );
  }

  void _showSettings(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
  }

  Future<void> _confirmExit(BuildContext context) async {
    final quit = await showDialog<bool>(
      context: context,
      builder: (_) => const _ExitDialog(),
    );
    if (quit == true) {
      // Closes the activity: the TV returns to the Android home screen.
      await SystemNavigator.pop();
    }
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: const TextStyle(color: Colors.white)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

String _formatExpiry(String raw) {
  final parts = raw.split('/');
  if (parts.length == 3) {
    final day = parts[0].padLeft(2, '0');
    final month = parts[1].padLeft(2, '0');
    final year = parts[2];
    if (year.length == 4 &&
        int.tryParse(day) != null &&
        int.tryParse(month) != null) {
      return '$year-$month-$day';
    }
  }
  return raw;
}

class _TopStatus extends StatelessWidget {
  const _TopStatus();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: Repository.I.playlistsVersion,
      builder: (context, _, _) {
        final c = Repository.I.config;
        final text = c == null
            ? ''
            : c.expiry.isEmpty
            ? c.name
            : S.of(context).t('home.currentExpires', {
                'date': _formatExpiry(c.expiry),
              });
        return Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              text,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 15,
                fontWeight: FontWeight.w700,
                shadows: const [Shadow(color: Colors.black38, blurRadius: 6)],
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: Repository.I.refreshing,
              builder: (context, refreshing, _) {
                if (!refreshing) return const SizedBox.shrink();
                return ValueListenableBuilder<String>(
                  valueListenable: Repository.I.refreshStatus,
                  builder: (context, status, _) => Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.6,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          status,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Image.asset(
          'assets/branding/streamplayer_logo.png',
          width: 54,
          height: 54,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
        const SizedBox(width: 14),
        const Text(
          'Stream',
          style: TextStyle(
            color: Colors.white,
            fontSize: 38,
            fontWeight: FontWeight.w700,
            letterSpacing: -1.4,
            shadows: [
              Shadow(
                color: Colors.black26,
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
        ),
        const Text(
          'player',
          style: TextStyle(
            color: Color(0xFF59E0FF),
            fontSize: 38,
            fontWeight: FontWeight.w700,
            letterSpacing: -1.4,
            shadows: [
              Shadow(
                color: Colors.black26,
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MenuTile extends StatefulWidget {
  final IconData icon;
  final String label;
  final double width;
  final double height;
  final bool big;
  final bool autofocus;
  final VoidCallback onTap;

  const _MenuTile({
    required this.icon,
    required this.label,
    required this.width,
    required this.height,
    required this.onTap,
    this.big = false,
    this.autofocus = false,
  });

  @override
  State<_MenuTile> createState() => _MenuTileState();
}

class _MenuTileState extends State<_MenuTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            gradient: kTileGradient,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: _focused
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.10),
              width: _focused ? 2.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 16,
                offset: const Offset(0, 8),
              ),
              if (_focused)
                BoxShadow(
                  color: Colors.white.withValues(alpha: 0.20),
                  blurRadius: 22,
                  spreadRadius: 1,
                ),
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                widget.icon,
                color: Colors.white,
                size: widget.big ? 62 : 30,
              ),
              SizedBox(height: widget.big ? 20 : 9),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  widget.label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: widget.big ? 21 : 14,
                    fontWeight: FontWeight.w700,
                    height: 1.15,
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

class _OutlineButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _OutlineButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  State<_OutlineButton> createState() => _OutlineButtonState();
}

class _OutlineButtonState extends State<_OutlineButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      onActivate: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          width: 155,
          height: 48,
          decoration: BoxDecoration(
            color: _focused
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.black.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _focused
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.72),
              width: _focused ? 2 : 1.2,
            ),
            boxShadow: _focused
                ? [
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.16),
                      blurRadius: 14,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(widget.icon, color: Colors.white, size: 20),
              const SizedBox(width: 12),
              // Shrink the label instead of overflowing on narrow phone
              // screens or when a translation is longer than expected.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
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

class _ImportDialog extends StatelessWidget {
  final ValueNotifier<double> progress;
  final ValueNotifier<String> status;

  const _ImportDialog({required this.progress, required this.status});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: kPanel,
        title: Text(
          S.of(context).t('home.importTitle'),
          style: TextStyle(color: Colors.white),
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<double>(
                valueListenable: progress,
                builder: (context, value, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: value,
                    minHeight: 8,
                    backgroundColor: Colors.white12,
                    color: kAccent,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              ValueListenableBuilder<String>(
                valueListenable: status,
                builder: (context, text, _) =>
                    Text(text, style: const TextStyle(color: Colors.white)),
              ),
              const SizedBox(height: 6),
              Text(
                S.of(context).t('home.importHint'),
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExitDialog extends StatelessWidget {
  const _ExitDialog();

  @override
  Widget build(BuildContext context) {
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
              const Icon(
                Icons.power_settings_new_rounded,
                color: kRed,
                size: 46,
              ),
              const SizedBox(height: 14),
              Text(
                S.of(context).t('home.quitTitle'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                S.of(context).t('home.quitBody'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: kDim, fontSize: 15, height: 1.4),
              ),
              const SizedBox(height: 26),
              Row(
                children: [
                  Expanded(
                    child: _DialogButton(
                      label: S.of(context).t('home.stay'),
                      icon: Icons.play_arrow_rounded,
                      autofocus: true,
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: _DialogButton(
                      label: S.of(context).t('home.quit'),
                      icon: Icons.power_settings_new_rounded,
                      accent: kRed,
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

class _DialogButton extends StatefulWidget {
  final String label;
  final IconData icon;
  final Color? accent;
  final bool autofocus;
  final VoidCallback onTap;

  const _DialogButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.accent,
    this.autofocus = false,
  });

  @override
  State<_DialogButton> createState() => _DialogButtonState();
}

class _DialogButtonState extends State<_DialogButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent ?? Colors.white;
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          height: 54,
          decoration: BoxDecoration(
            color: widget.accent == null
                ? (_focused ? Colors.white.withValues(alpha: 0.14) : kPanelAlt)
                : accent.withValues(alpha: _focused ? 0.34 : 0.16),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _focused ? Colors.white : accent.withValues(alpha: 0.45),
              width: _focused ? 2.4 : 1.2,
            ),
            boxShadow: _focused
                ? [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.25),
                      blurRadius: 16,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(widget.icon, color: Colors.white, size: 22),
              const SizedBox(width: 10),
              Text(
                widget.label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-screen wait shown when the channels are opened while the startup
/// refresh is still running: it blocks every button until the live list is
/// refreshed, then the home screen opens the bouquet list.
class _ChannelsGate extends StatefulWidget {
  const _ChannelsGate();

  @override
  State<_ChannelsGate> createState() => _ChannelsGateState();
}

class _ChannelsGateState extends State<_ChannelsGate>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    RefreshService.I.channelsReady.addListener(_release);
    RefreshService.I.running.addListener(_release);
    WidgetsBinding.instance.addPostFrameCallback((_) => _release());
  }

  @override
  void dispose() {
    RefreshService.I.channelsReady.removeListener(_release);
    RefreshService.I.running.removeListener(_release);
    _spin.dispose();
    super.dispose();
  }

  /// Leaves the wait screen as soon as the channels are refreshed, or when the
  /// refresh stops for any reason (failure, no playlist, ...).
  void _release() {
    if (!mounted || _closed) return;
    if ((RefreshService.I.running.value &&
            !RefreshService.I.backgroundCatalog.value) ||
        !RefreshService.I.channelsReady.value) {
      return;
    }
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Material(
        type: MaterialType.transparency,
        // Consumes every remote/keyboard event so focus cannot slip back to
        // the home buttons hidden behind the wait screen.
        child: Focus(
          autofocus: true,
          onKeyEvent: (node, event) => KeyEventResult.handled,
          child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RotationTransition(
                turns: _spin,
                child: Container(
                  width: 104,
                  height: 104,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.black.withValues(alpha: 0.35),
                    border: Border.all(color: kAccent, width: 3),
                  ),
                  child: Image.asset(
                    'assets/branding/streamplayer_logo.png',
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(height: 26),
              const SizedBox(
                width: 30,
                height: 30,
                child: CircularProgressIndicator(
                  strokeWidth: 2.6,
                  color: kAccent,
                ),
              ),
              const SizedBox(height: 22),
              Text(
                S.of(context).t('refresh.channels'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<String>(
                valueListenable: Repository.I.refreshStatus,
                builder: (context, value, _) => Text(
                  value,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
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
