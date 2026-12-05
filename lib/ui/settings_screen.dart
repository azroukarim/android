import 'package:flutter/material.dart';
import 'package:intl/intl.dart' as intl;

import '../data/adult_content_service.dart';
import '../data/playback.dart';
import '../data/player_engine.dart';
import '../data/refresh_service.dart';
import '../data/resume_service.dart';
import '../data/subtitle_style.dart';
import '../data/weather_service.dart';
import '../l10n/app_localizations.dart';
import '../theme.dart';
import 'app_backdrop.dart';
import 'tv_focus.dart';
import 'update_dialog.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackdrop(),
          SafeArea(
            child: Column(
              children: [
                _SettingsHeader(
                  title: S.of(context).t('settings.title'),
                  subtitle: S.of(context).t('settings.subtitle', {
                    'version': kAppVersion,
                  }),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(48, 12, 48, 28),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 980),
                        child: ValueListenableBuilder<PlayerEngineKind>(
                          valueListenable: PlayerEngineService.I.engine,
                          builder: (context, engine, _) {
                            return LayoutBuilder(
                              builder: (context, constraints) {
                                const spacing = 18.0;
                                const tileHeight = 96.0;
                                // Three columns on every supported screen:
                                // the six settings become two rows of three.
                                final cellWidth =
                                    (constraints.maxWidth - spacing * 2) / 3;
                                return GridView.count(
                                  crossAxisCount: 3,
                                  crossAxisSpacing: spacing,
                                  mainAxisSpacing: spacing,
                                  childAspectRatio: cellWidth / tileHeight,
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  children: [
                                    _SettingsTile(
                                      icon: Icons.subtitles_rounded,
                                      title: S.of(context).t('settings.subs'),
                                      subtitle: S
                                          .of(context)
                                          .t('settings.subsDesc'),
                                      autofocus: true,
                                      onTap: () => Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const SubtitleStyleScreen(),
                                        ),
                                      ),
                                    ),
                                    _SettingsTile(
                                      icon: engine.icon,
                                      title: S.of(context).t('settings.player'),
                                      subtitle: S.of(context).t(
                                        'settings.playerDesc',
                                        {'engine': engine.shortLabel},
                                      ),
                                      onTap: () => Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const PlayerEngineScreen(),
                                        ),
                                      ),
                                    ),
                                    _SettingsTile(
                                      icon: Icons.language_rounded,
                                      title: S
                                          .of(context)
                                          .t('settings.language'),
                                      subtitle: S
                                          .of(context)
                                          .t('settings.languageDesc'),
                                      onTap: () => Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const LanguageScreen(),
                                        ),
                                      ),
                                    ),
                                    ValueListenableBuilder<RefreshInterval>(
                                      valueListenable:
                                          RefreshService.I.interval,
                                      builder: (context, interval, _) {
                                        return _SettingsTile(
                                          icon: Icons.update_rounded,
                                          title: S
                                              .of(context)
                                              .t('settings.refresh'),
                                          subtitle: S
                                              .of(context)
                                              .t(interval.labelKey),
                                          onTap: () =>
                                              Navigator.of(context).push(
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      const RefreshScreen(),
                                                ),
                                              ),
                                        );
                                      },
                                    ),
                                    ValueListenableBuilder<bool>(
                                      valueListenable: ResumeService.I.enabled,
                                      builder: (context, enabled, _) {
                                        return _SettingsTile(
                                          icon:
                                              Icons.play_circle_outline_rounded,
                                          title: S
                                              .of(context)
                                              .t('settings.resume'),
                                          subtitle: S
                                              .of(context)
                                              .t(
                                                enabled
                                                    ? 'settings.resumeOn'
                                                    : 'settings.resumeOff',
                                              ),
                                          onTap: () => ResumeService.I
                                              .setEnabled(!enabled),
                                        );
                                      },
                                    ),
                                    ListenableBuilder(
                                      listenable: Listenable.merge([
                                        WeatherService.I.current,
                                        WeatherService.I.city,
                                      ]),
                                      builder: (context, _) {
                                        final weather =
                                            WeatherService.I.current.value;
                                        final city =
                                            WeatherService.I.city.value;
                                        final subtitle = weather != null
                                            ? '${weather.temperature.round()}°C · ${weather.city}'
                                            : city?.name ??
                                                  S
                                                      .of(context)
                                                      .t(
                                                        'settings.weatherDesc',
                                                      );
                                        return _SettingsTile(
                                          icon: Icons.wb_sunny_rounded,
                                          title: S
                                              .of(context)
                                              .t('settings.weather'),
                                          subtitle: subtitle,
                                          onTap: () =>
                                              Navigator.of(context).push(
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      const WeatherScreen(),
                                                ),
                                              ),
                                        );
                                      },
                                    ),
                                    ValueListenableBuilder<bool>(
                                      valueListenable:
                                          AdultContentService.I.showAdult,
                                      builder: (context, showAdult, _) {
                                        return _SettingsTile(
                                          icon: showAdult
                                              ? Icons.visibility_rounded
                                              : Icons.visibility_off_rounded,
                                          title: S
                                              .of(context)
                                              .t('settings.adult'),
                                          subtitle: S.of(context).t(
                                            showAdult
                                                ? 'adult.visible'
                                                : 'adult.hidden',
                                          ),
                                          onTap: () =>
                                              Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  const AdultContentScreen(),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                    _SettingsTile(
                                      icon: Icons.system_update_alt_rounded,
                                      title: S.of(context).t('settings.update'),
                                      subtitle: S.of(context).t(
                                        'settings.updateDesc',
                                        {'version': kAppVersion},
                                      ),
                                      onTap: () => UpdatePrompter.I
                                          .checkManually(context),
                                    ),
                                  ],
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                const _BottomHint(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PlayerEngineScreen extends StatelessWidget {
  const PlayerEngineScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackdrop(),
          SafeArea(
            child: Column(
              children: [
                _SettingsHeader(
                  title: S.of(context).t('settings.playerTitle'),
                  subtitle: S.of(context).t('settings.playerSub'),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(48, 12, 48, 28),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 780),
                        child: ValueListenableBuilder<PlayerEngineKind>(
                          valueListenable: PlayerEngineService.I.engine,
                          builder: (context, current, _) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    for (final kind
                                        in PlayerEngineKind.values) ...[
                                      _EngineCard(
                                        kind: kind,
                                        selected: kind == current,
                                        autofocus: kind == current,
                                        onTap: () =>
                                            PlayerEngineService.I.save(kind),
                                      ),
                                      if (kind != PlayerEngineKind.values.last)
                                        const SizedBox(width: 18),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 14),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: kPanel,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: Colors.white12),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        current.icon,
                                        color: kAccent,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          current.description,
                                          style: const TextStyle(
                                            color: kDim,
                                            fontSize: 13,
                                            height: 1.3,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: kPanel,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: Colors.white12),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Icon(
                                        Icons.info_outline_rounded,
                                        color: kAccent,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          S
                                              .of(context)
                                              .t(
                                                current ==
                                                        PlayerEngineKind
                                                            .exoplayer
                                                    ? 'settings.exo4kNote'
                                                    : 'settings.engineNote',
                                              ),
                                          style: TextStyle(
                                            color: kDim,
                                            fontSize: 13,
                                            height: 1.3,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                const _BottomHint(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EngineCard extends StatefulWidget {
  final PlayerEngineKind kind;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const _EngineCard({
    required this.kind,
    required this.selected,
    required this.autofocus,
    required this.onTap,
  });

  @override
  State<_EngineCard> createState() => _EngineCardState();
}

class _EngineCardState extends State<_EngineCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final accent = widget.selected ? kAccent : kPurple;
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (value) => setState(() => _focused = value),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          width: 156,
          height: 152,
          decoration: BoxDecoration(
            gradient: widget.selected
                ? kTileGradient
                : const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [kPanelAlt, kPanel],
                  ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _focused
                  ? Colors.white
                  : widget.selected
                  ? kAccent
                  : Colors.white12,
              width: _focused || widget.selected ? 2.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 12,
                offset: const Offset(0, 6),
              ),
              if (_focused)
                BoxShadow(color: accent.withValues(alpha: 0.3), blurRadius: 18),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Icon(
                      widget.kind.icon,
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    widget.kind.shortLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 5),
                  if (widget.kind == PlayerEngineKind.mpv)
                    Text(
                      S.of(context).t('settings.recommended'),
                      style: const TextStyle(
                        color: kAccent,
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.5,
                      ),
                    ),
                ],
              ),
              if (widget.selected)
                const Positioned(
                  top: 8,
                  right: 8,
                  child: Icon(
                    Icons.check_circle_rounded,
                    color: kAccent,
                    size: 18,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Language picker: English, French, Spanish or follow the system locale.
class LanguageScreen extends StatelessWidget {
  const LanguageScreen({super.key});

  static const _options = [
    AppLocaleMode.system,
    AppLocaleMode.en,
    AppLocaleMode.fr,
    AppLocaleMode.es,
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackdrop(),
          SafeArea(
            child: Column(
              children: [
                _SettingsHeader(
                  title: S.of(context).t('language.title'),
                  subtitle: S.of(context).t('language.sub'),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(48, 12, 48, 28),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 980),
                        child: ValueListenableBuilder<AppLocaleMode>(
                          valueListenable: LocaleService.I.mode,
                          builder: (context, current, _) {
                            return Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 18,
                              runSpacing: 18,
                              children: [
                                for (final option in _options)
                                  _LanguageTile(
                                    mode: option,
                                    label: _label(context, option),
                                    selected: option == current,
                                    autofocus: option == current,
                                    onTap: () async {
                                      await LocaleService.I.save(option);
                                      if (context.mounted) {
                                        Navigator.of(context).pop();
                                      }
                                    },
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    S.of(context).t('language.note'),
                    style: const TextStyle(color: kDim, fontSize: 13),
                  ),
                ),
                const _BottomHint(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _label(BuildContext context, AppLocaleMode mode) {
    final s = S.of(context);
    return switch (mode) {
      AppLocaleMode.system => s.t('language.system'),
      AppLocaleMode.en => s.t('language.en'),
      AppLocaleMode.fr => s.t('language.fr'),
      AppLocaleMode.es => s.t('language.es'),
    };
  }
}

class _LanguageTile extends StatefulWidget {
  final AppLocaleMode mode;
  final String label;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const _LanguageTile({
    required this.mode,
    required this.label,
    required this.selected,
    required this.autofocus,
    required this.onTap,
  });

  @override
  State<_LanguageTile> createState() => _LanguageTileState();
}

class _LanguageTileState extends State<_LanguageTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final icon = widget.mode == AppLocaleMode.system
        ? Icons.settings_suggest_rounded
        : Icons.translate_rounded;
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (value) => setState(() => _focused = value),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          width: 280,
          height: 96,
          decoration: BoxDecoration(
            gradient: kTileGradient,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: _focused || widget.selected
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.10),
              width: _focused || widget.selected ? 2.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 16,
                offset: const Offset(0, 8),
              ),
              if (_focused || widget.selected)
                BoxShadow(
                  color: Colors.white.withValues(alpha: 0.20),
                  blurRadius: 22,
                  spreadRadius: 1,
                ),
            ],
          ),
          child: Row(
            children: [
              const SizedBox(width: 20),
              Icon(icon, color: Colors.white, size: 32),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    height: 1.15,
                  ),
                ),
              ),
              if (widget.selected)
                const Padding(
                  padding: EdgeInsets.only(right: 16),
                  child: Icon(
                    Icons.check_circle_rounded,
                    color: kAccent,
                    size: 22,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Refresh scheduling. The four timing choices are saved immediately; the
/// button at the bottom starts a refresh right away so the "Nouveautés"
/// bouquet can be populated without waiting for the next scheduled one.
class RefreshScreen extends StatelessWidget {
  const RefreshScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackdrop(),
          SafeArea(
            child: Column(
              children: [
                _SettingsHeader(
                  title: S.of(context).t('refresh.title'),
                  subtitle: S.of(context).t('refresh.sub'),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(48, 10, 48, 12),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 980),
                        child: ValueListenableBuilder<RefreshInterval>(
                          valueListenable: RefreshService.I.interval,
                          builder: (context, current, _) {
                            return Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 18,
                              runSpacing: 18,
                              children: [
                                for (final option in RefreshInterval.values)
                                  _RefreshTile(
                                    label: S.of(context).t(option.labelKey),
                                    selected: option == current,
                                    autofocus: option == current,
                                    onTap: () => RefreshService.I.save(option),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                ValueListenableBuilder<String>(
                  valueListenable: RefreshService.I.status,
                  builder: (context, status, _) {
                    return ValueListenableBuilder<bool>(
                      valueListenable: RefreshService.I.running,
                      builder: (context, running, _) {
                        final last = RefreshService.I.lastRun;
                        final lastText = last == null
                            ? S.of(context).t('refresh.neverRun')
                            : S.of(context).t('refresh.last', {
                                'date': _formatDate(last),
                              });
                        final text = status.isEmpty ? lastText : status;
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 48,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (running)
                                const Padding(
                                  padding: EdgeInsets.only(right: 10),
                                  child: SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: kAccent,
                                    ),
                                  ),
                                ),
                              Flexible(
                                child: Text(
                                  text,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: kDim,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: SizedBox(
                    width: 280,
                    child: _SettingsTile(
                      icon: Icons.refresh_rounded,
                      title: S.of(context).t('refresh.now'),
                      subtitle: S.of(context).t('refresh.nowDesc'),
                      onTap: () => RefreshService.I.runNow(),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    S.of(context).t('refresh.note'),
                    style: const TextStyle(color: kDim, fontSize: 12),
                  ),
                ),
                const _BottomHint(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year} '
        '${two(date.hour)}:${two(date.minute)}';
  }
}

class _RefreshTile extends StatefulWidget {
  final String label;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const _RefreshTile({
    required this.label,
    required this.selected,
    required this.autofocus,
    required this.onTap,
  });

  @override
  State<_RefreshTile> createState() => _RefreshTileState();
}

class _RefreshTileState extends State<_RefreshTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (value) => setState(() => _focused = value),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          width: 280,
          height: 96,
          decoration: BoxDecoration(
            gradient: kTileGradient,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: _focused || widget.selected
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.10),
              width: _focused || widget.selected ? 2.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 16,
                offset: const Offset(0, 8),
              ),
              if (_focused || widget.selected)
                BoxShadow(
                  color: Colors.white.withValues(alpha: 0.20),
                  blurRadius: 22,
                  spreadRadius: 1,
                ),
            ],
          ),
          child: Row(
            children: [
              const SizedBox(width: 20),
              const Icon(Icons.schedule_rounded, color: Colors.white, size: 32),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    height: 1.15,
                  ),
                ),
              ),
              if (widget.selected)
                const Padding(
                  padding: EdgeInsets.only(right: 16),
                  child: Icon(
                    Icons.check_circle_rounded,
                    color: kAccent,
                    size: 22,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class SubtitleStyleScreen extends StatelessWidget {
  const SubtitleStyleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackdrop(),
          SafeArea(
            child: Column(
              children: [
                _SettingsHeader(
                  title: S.of(context).t('settings.subsTitle'),
                  subtitle: S.of(context).t('settings.subsSub'),
                ),
                Expanded(
                  child: ValueListenableBuilder<SubtitleStyleSettings>(
                    valueListenable: SubtitleStyleService.I.settings,
                    builder: (context, style, _) {
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(48, 8, 48, 28),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 980),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _SubtitlePreview(style: style),
                                const SizedBox(height: 16),
                                _SectionTitle(
                                  S.of(context).t('settings.textSize'),
                                ),
                                _FontSizeRow(style: style),
                                const SizedBox(height: 14),
                                _SectionTitle(
                                  S.of(context).t('settings.textColor'),
                                ),
                                _ColorRow(
                                  colors: const [
                                    0xFFFFFFFF,
                                    0xFFFFEB3B,
                                    0xFF59E0FF,
                                    0xFF7CFFB2,
                                    0xFFFFB74D,
                                    0xFFFF7A90,
                                    0xFFD0BFFF,
                                  ],
                                  selected: style.textColor,
                                  onSelect: (color) => _save(
                                    context,
                                    style.copyWith(textColor: color),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                _SectionTitle(
                                  S.of(context).t('settings.background'),
                                ),
                                _ColorRow(
                                  colors: const [
                                    0x00000000,
                                    0x99000000,
                                    0xCC000000,
                                    0x991B1030,
                                    0x992C1E52,
                                    0x99103A5C,
                                    0x993B1B26,
                                    0xCCF5F0E6,
                                  ],
                                  selected: style.backgroundColor,
                                  onSelect: (color) => _save(
                                    context,
                                    style.copyWith(backgroundColor: color),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                _SectionTitle(
                                  S.of(context).t('settings.outline'),
                                ),
                                _ColorRow(
                                  colors: const [
                                    0xFF000000,
                                    0xFFFFFFFF,
                                    0xFF2A1B4D,
                                    0xFF103A5C,
                                  ],
                                  selected: style.outlineColor,
                                  onSelect: (color) => _save(
                                    context,
                                    style.copyWith(outlineColor: color),
                                  ),
                                  compact: true,
                                ),
                                const SizedBox(height: 14),
                                _OutlineSizeRow(style: style),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    _PillButton(
                                      label: S.of(context).t('settings.reset'),
                                      icon: Icons.restart_alt_rounded,
                                      onTap: () => _save(
                                        context,
                                        const SubtitleStyleSettings(),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const _BottomHint(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Future<void> _save(
    BuildContext context,
    SubtitleStyleSettings style,
  ) async {
    await SubtitleStyleService.I.save(style);
    await PlaybackService.I.applySubtitleStyle();
  }
}

class _SubtitlePreview extends StatelessWidget {
  final SubtitleStyleSettings style;
  const _SubtitlePreview({required this.style});

  @override
  Widget build(BuildContext context) {
    final textColor = Color(style.textColor);
    final backgroundColor = Color(style.backgroundColor);
    final outline = Color(style.outlineColor);
    final previewSize = (style.fontSize * 0.72).clamp(16.0, 44.0);
    return Container(
      width: double.infinity,
      height: 150,
      decoration: BoxDecoration(
        color: kPanelAlt,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white12),
      ),
      alignment: Alignment.center,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Simulated picture behind the subtitle.
            Container(
              width: double.infinity,
              height: 90,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF243B55), Color(0xFF141E30)],
                ),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              color: backgroundColor,
              child: Text(
                S.of(context).t('settings.sample'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: textColor,
                  fontSize: previewSize,
                  fontWeight: FontWeight.w900,
                  height: 1.25,
                  shadows: [
                    for (final offset in const [1.0, -1.0])
                      Shadow(
                        color: outline,
                        offset: Offset(offset, offset),
                        blurRadius: 0,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FontSizeRow extends StatelessWidget {
  final SubtitleStyleSettings style;
  const _FontSizeRow({required this.style});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _StepButton(
          icon: Icons.remove_rounded,
          onTap: () => SubtitleStyleScreen._save(
            context,
            style.copyWith(fontSize: (style.fontSize - 4).clamp(24, 100)),
          ),
        ),
        Container(
          width: 72,
          height: 36,
          margin: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: kPanel,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white24),
          ),
          child: Text(
            '${style.fontSize.round()}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        _StepButton(
          icon: Icons.add_rounded,
          onTap: () => SubtitleStyleScreen._save(
            context,
            style.copyWith(fontSize: (style.fontSize + 4).clamp(24, 100)),
          ),
        ),
        const SizedBox(width: 18),
        Text(
          S.of(context).t('settings.livePreview'),
          style: const TextStyle(color: kDim, fontSize: 13),
        ),
      ],
    );
  }
}

class _OutlineSizeRow extends StatelessWidget {
  final SubtitleStyleSettings style;
  const _OutlineSizeRow({required this.style});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _StepButton(
          icon: Icons.remove_rounded,
          onTap: () => SubtitleStyleScreen._save(
            context,
            style.copyWith(outlineSize: (style.outlineSize - 0.5).clamp(0, 8)),
          ),
        ),
        Container(
          width: 72,
          height: 36,
          margin: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: kPanel,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white24),
          ),
          child: Text(
            style.outlineSize.toStringAsFixed(1),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        _StepButton(
          icon: Icons.add_rounded,
          onTap: () => SubtitleStyleScreen._save(
            context,
            style.copyWith(outlineSize: (style.outlineSize + 0.5).clamp(0, 8)),
          ),
        ),
        const SizedBox(width: 18),
        Text(
          S.of(context).t('settings.outlineWidth'),
          style: const TextStyle(color: kDim, fontSize: 13),
        ),
      ],
    );
  }
}

class _ColorRow extends StatelessWidget {
  final List<int> colors;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool compact;
  const _ColorRow({
    required this.colors,
    required this.selected,
    required this.onSelect,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 12,
      runSpacing: 10,
      children: [
        for (final color in colors)
          _ColorSwatch(
            color: color,
            selected: color == selected,
            size: compact ? 40 : 48,
            onTap: () => onSelect(color),
          ),
      ],
    );
  }
}

class _ColorSwatch extends StatefulWidget {
  final int color;
  final bool selected;
  final double size;
  final VoidCallback onTap;
  const _ColorSwatch({
    required this.color,
    required this.selected,
    required this.size,
    required this.onTap,
  });

  @override
  State<_ColorSwatch> createState() => _ColorSwatchState();
}

class _ColorSwatchState extends State<_ColorSwatch> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final color = Color(widget.color);
    final transparent = ((widget.color >> 24) & 0xFF) == 0;
    return TvFocus(
      onActivate: widget.onTap,
      onFocusChange: (value) => setState(() => _focused = value),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: transparent ? Colors.transparent : color,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _focused
                  ? kAccent
                  : widget.selected
                  ? Colors.white
                  : Colors.white24,
              width: _focused || widget.selected ? 2 : 1,
            ),
            boxShadow: _focused
                ? [
                    BoxShadow(
                      color: kAccent.withValues(alpha: .35),
                      blurRadius: 14,
                    ),
                  ]
                : null,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (transparent)
                const Icon(Icons.block_rounded, color: Colors.white, size: 18),
              if (widget.selected)
                Icon(Icons.check_rounded, color: _contrast(color), size: 20),
            ],
          ),
        ),
      ),
    );
  }

  static Color _contrast(Color color) {
    if (color.a == 0) return Colors.white;
    final luminance = color.computeLuminance();
    return luminance > .55 ? Colors.black : Colors.white;
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 15,
          fontWeight: FontWeight.w900,
          letterSpacing: .3,
        ),
      ),
    );
  }
}

class _StepButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _StepButton({required this.icon, required this.onTap});

  @override
  State<_StepButton> createState() => _StepButtonState();
}

class _StepButtonState extends State<_StepButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      onActivate: widget.onTap,
      onFocusChange: (value) => setState(() => _focused = value),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: _focused ? kAccent : kPanel,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _focused ? kAccent : Colors.white24),
          ),
          child: Icon(
            widget.icon,
            color: _focused ? Colors.black : Colors.white,
            size: 18,
          ),
        ),
      ),
    );
  }
}

class _PillButton extends StatefulWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  const _PillButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.focusNode,
  });

  @override
  State<_PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<_PillButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      focusNode: widget.focusNode,
      onActivate: widget.onTap,
      onFocusChange: (value) => setState(() => _focused = value),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: _focused ? kAccent : kPanel,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _focused ? kAccent : Colors.white24),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                color: _focused ? Colors.black : Colors.white,
                size: 16,
              ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  color: _focused ? Colors.black : Colors.white,
                  fontSize: 12,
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

class _SettingsHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  const _SettingsHeader({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    // Compact single-line header: keeps the back action, page title and
    // version subtitle on one row so the content gets most of the screen.
    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 8, 48, 2),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Row(
            children: [
              TvFocus(
                autofocus: false,
                onActivate: () => Navigator.of(context).maybePop(),
                underline: true,
                child: GestureDetector(
                  onTap: () => Navigator.of(context).maybePop(),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  height: 1,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: kDim, fontSize: 12),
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

/// Settings → Adult content. Shows a simple menu to hide/show adult channels
/// and categories. Hidden by default.
class AdultContentScreen extends StatelessWidget {
  const AdultContentScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackdrop(),
          SafeArea(
            child: Column(
              children: [
                _SettingsHeader(
                  title: S.of(context).t('adult.title'),
                  subtitle: S.of(context).t('adult.sub'),
                ),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 820),
                      child: ValueListenableBuilder<bool>(
                        valueListenable: AdultContentService.I.showAdult,
                        builder: (context, showAdult, _) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _AdultOptionTile(
                                icon: Icons.visibility_off_rounded,
                                title: S.of(context).t('adult.hide'),
                                subtitle: S.of(context).t('adult.hidden'),
                                selected: !showAdult,
                                autofocus: !showAdult,
                                onTap: () async {
                                  await AdultContentService.I
                                      .setShowAdult(false);
                                  if (context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                              ),
                              const SizedBox(height: 18),
                              _AdultOptionTile(
                                icon: Icons.visibility_rounded,
                                title: S.of(context).t('adult.show'),
                                subtitle: S.of(context).t('adult.visible'),
                                selected: showAdult,
                                autofocus: showAdult,
                                onTap: () async {
                                  await AdultContentService.I
                                      .setShowAdult(true);
                                  if (context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                              ),
                              const SizedBox(height: 22),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 24),
                                child: Text(
                                  S.of(context).t('adult.note'),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: kDim,
                                    fontSize: 13,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
                const _BottomHint(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AdultOptionTile extends StatefulWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const _AdultOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.autofocus,
    required this.onTap,
  });

  @override
  State<_AdultOptionTile> createState() => _AdultOptionTileState();
}

class _AdultOptionTileState extends State<_AdultOptionTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (value) => setState(() => _focused = value),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 96),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          decoration: BoxDecoration(
            gradient: kTileGradient,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: _focused || widget.selected
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.10),
              width: _focused || widget.selected ? 2.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 16,
                offset: const Offset(0, 8),
              ),
              if (_focused || widget.selected)
                BoxShadow(
                  color: Colors.white.withValues(alpha: 0.20),
                  blurRadius: 22,
                  spreadRadius: 1,
                ),
            ],
          ),
          child: Row(
            children: [
              Icon(widget.icon, color: Colors.white, size: 34),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.subtitle,
                      style: const TextStyle(color: kDim, fontSize: 13),
                    ),
                  ],
                ),
              ),
              if (widget.selected)
                const Icon(
                  Icons.check_circle_rounded,
                  color: kAccent,
                  size: 24,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Settings → Weather. Typing a city resolves it to coordinates, fetches the
/// current conditions and stores the city so the player can show them under
/// "LECTURE" in the info bar.
class WeatherScreen extends StatefulWidget {
  const WeatherScreen({super.key});

  @override
  State<WeatherScreen> createState() => _WeatherScreenState();
}

class _WeatherScreenState extends State<WeatherScreen> {
  final _cityCtrl = TextEditingController();
  final _cityFocus = FocusNode();
  final _searchFocus = FocusNode();
  final _refreshFocus = FocusNode();

  bool _searching = false;
  String? _error;
  List<GeoCity> _results = const [];
  bool _showResults = false;

  @override
  void initState() {
    super.initState();
    _cityCtrl.text = WeatherService.I.city.value?.name ?? '';
  }

  @override
  void dispose() {
    _cityCtrl.dispose();
    _cityFocus.dispose();
    _searchFocus.dispose();
    _refreshFocus.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _cityCtrl.text.trim();
    if (query.isEmpty) {
      setState(() {
        _error = S.of(context).t('weather.cityHint');
        _showResults = false;
      });
      _cityFocus.requestFocus();
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
      _showResults = true;
      _results = const [];
    });
    try {
      final results = await WeatherService.I.search(query);
      if (!mounted) return;
      setState(() {
        _searching = false;
        _results = results;
        if (results.isEmpty) {
          // Open-Meteo's geocoder only understands Latin spelling; guide the
          // user instead of showing a generic "not found" for Arabic input.
          _error = RegExp(r'[\u0600-\u06FF]').hasMatch(query)
              ? S.of(context).t('weather.latinHint')
              : S.of(context).t('weather.notFound');
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = S.of(context).t('weather.error');
      });
    }
  }

  Future<void> _select(GeoCity city) async {
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      await WeatherService.I.selectCity(city);
      if (!mounted) return;
      _cityCtrl.text = city.name;
      setState(() {
        _searching = false;
        _showResults = false;
        _results = const [];
      });
      _refreshFocus.requestFocus();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = S.of(context).t('weather.error');
      });
    }
  }

  Future<void> _refresh() async {
    setState(() => _error = null);
    await WeatherService.I.refreshIfStale(force: true);
    if (!mounted) return;
    if (WeatherService.I.current.value == null) {
      setState(() => _error = S.of(context).t('weather.error'));
    }
  }

  Future<void> _remove() async {
    await WeatherService.I.removeCity();
    if (!mounted) return;
    _cityCtrl.clear();
    setState(() {
      _results = const [];
      _showResults = false;
      _error = null;
    });
    _cityFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const AppBackdrop(),
          SafeArea(
            child: Column(
              children: [
                _SettingsHeader(
                  title: S.of(context).t('weather.title'),
                  subtitle: S.of(context).t('weather.sub'),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(48, 8, 48, 20),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 980),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _cityCtrl,
                                    focusNode: _cityFocus,
                                    autofocus:
                                        WeatherService.I.city.value == null,
                                    textInputAction: TextInputAction.search,
                                    onSubmitted: (_) => _search(),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: S
                                          .of(context)
                                          .t('weather.cityHint'),
                                      hintStyle: const TextStyle(
                                        color: Colors.white38,
                                        fontSize: 15,
                                      ),
                                      prefixIcon: const Icon(
                                        Icons.location_city_rounded,
                                        color: Colors.white70,
                                        size: 20,
                                      ),
                                      filled: true,
                                      fillColor: const Color(0xFF151329),
                                      contentPadding: const EdgeInsets.symmetric(
                                        vertical: 14,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: BorderSide.none,
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide:
                                            const BorderSide(color: kAccent),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                _PillButton(
                                  label: S.of(context).t('weather.search'),
                                  icon: Icons.search_rounded,
                                  onTap: _search,
                                  focusNode: _searchFocus,
                                ),
                              ],
                            ),
                            if (_searching) ...[
                              const SizedBox(height: 10),
                              const LinearProgressIndicator(
                                minHeight: 2,
                                color: kAccent,
                                backgroundColor: Colors.white12,
                              ),
                            ],
                            if (_error != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                _error!,
                                style: const TextStyle(
                                  color: kRed,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                            if (_showResults && _results.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              for (final city in _results) ...[
                                _CityTile(
                                  city: city,
                                  onTap: () => _select(city),
                                ),
                                const SizedBox(height: 8),
                              ],
                            ],
                            const SizedBox(height: 14),
                            ValueListenableBuilder<WeatherInfo?>(
                              valueListenable: WeatherService.I.current,
                              builder: (context, weather, _) {
                                if (weather == null) {
                                  return const _WeatherEmpty();
                                }
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    _WeatherCard(
                                      info: weather,
                                      refreshFocus: _refreshFocus,
                                      onRefresh: _refresh,
                                      onRemove: _remove,
                                    ),
                                    const SizedBox(height: 12),
                                    _ForecastCard(days: weather.days),
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: 10),
                            Text(
                              S.of(context).t('weather.source'),
                              style: const TextStyle(
                                color: kDim,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const _BottomHint(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WeatherEmpty extends StatelessWidget {
  const _WeatherEmpty();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      decoration: BoxDecoration(
        color: kPanel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          const Icon(Icons.wb_sunny_rounded, color: kAccent, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              S.of(context).t('weather.empty'),
              style: const TextStyle(
                color: kDim,
                fontSize: 13,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CityTile extends StatefulWidget {
  final GeoCity city;
  final VoidCallback onTap;

  const _CityTile({required this.city, required this.onTap});

  @override
  State<_CityTile> createState() => _CityTileState();
}

class _CityTileState extends State<_CityTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final region = [
      if (widget.city.admin1.isNotEmpty) widget.city.admin1,
      if (widget.city.country.isNotEmpty) widget.city.country,
    ].join(' · ');
    return TvFocus(
      onActivate: widget.onTap,
      onFocusChange: (value) => setState(() => _focused = value),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          decoration: BoxDecoration(
            color: _focused
                ? kAccent.withValues(alpha: 0.16)
                : kPanel.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: _focused ? kAccent : Colors.white12,
              width: _focused ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.place_rounded,
                color: _focused ? kAccent : Colors.white70,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: widget.city.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (region.isNotEmpty)
                        TextSpan(
                          text: '  ·  $region',
                          style: const TextStyle(
                            color: kDim,
                            fontSize: 11.5,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WeatherCard extends StatelessWidget {
  final WeatherInfo info;
  final FocusNode refreshFocus;
  final VoidCallback onRefresh;
  final VoidCallback onRemove;

  const _WeatherCard({
    required this.info,
    required this.refreshFocus,
    required this.onRefresh,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    String two(int value) => value.toString().padLeft(2, '0');
    final time = '${two(info.time.hour)}:${two(info.time.minute)}';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
      decoration: BoxDecoration(
        gradient: kTileGradient,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(info.icon, color: kAccent, size: 54),
              const SizedBox(width: 18),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${info.temperature.round()}°C',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 42,
                      fontWeight: FontWeight.w900,
                      height: 1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    info.description,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    info.city,
                    style: const TextStyle(color: kDim, fontSize: 12),
                  ),
                ],
              ),
              const Spacer(),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${S.of(context).t('weather.humidity')} ${info.humidity}%',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${S.of(context).t('weather.wind')} ${info.wind.round()} km/h',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    S.of(context).t('weather.updated', {'time': time}),
                    style: const TextStyle(color: kDim, fontSize: 11),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _PillButton(
                label: S.of(context).t('weather.refresh'),
                icon: Icons.refresh_rounded,
                onTap: onRefresh,
                focusNode: refreshFocus,
              ),
              const SizedBox(width: 10),
              _PillButton(
                label: S.of(context).t('weather.remove'),
                icon: Icons.delete_outline_rounded,
                onTap: onRemove,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Seven-day forecast strip shown under the current conditions in Settings.
class _ForecastCard extends StatelessWidget {
  final List<WeatherDay> days;

  const _ForecastCard({required this.days});

  String _label(BuildContext context, int index, DateTime date) {
    if (index == 0) return S.of(context).t('weather.today');
    if (index == 1) return S.of(context).t('weather.tomorrow');
    return intl.DateFormat.E(Localizations.localeOf(context).languageCode)
        .format(date);
  }

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: kPanel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            S.of(context).t('weather.week'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < days.length && i < 7; i++)
                Expanded(
                  child: _ForecastDay(
                    day: days[i],
                    label: _label(context, i, days[i].date),
                    highlight: i < 2,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ForecastDay extends StatelessWidget {
  final WeatherDay day;
  final String label;
  final bool highlight;

  const _ForecastDay({
    required this.day,
    required this.label,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: highlight ? kAccent : Colors.white70,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Icon(day.icon, color: highlight ? kAccent : Colors.white70, size: 26),
        const SizedBox(height: 6),
        Text(
          '${day.max.round()}°',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '${day.min.round()}°',
          style: const TextStyle(color: kDim, fontSize: 12),
        ),
      ],
    );
  }
}

/// Compact Settings button using the exact same visual language as the Home
/// menu tiles: red gradient, white icon/label, white focus outline.
class _SettingsTile extends StatefulWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool autofocus;
  final VoidCallback onTap;

  const _SettingsTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.autofocus = false,
  });

  @override
  State<_SettingsTile> createState() => _SettingsTileState();
}

class _SettingsTileState extends State<_SettingsTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (value) => setState(() => _focused = value),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          width: double.infinity,
          height: 96,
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
          child: Row(
            children: [
              const SizedBox(width: 20),
              Icon(widget.icon, color: Colors.white, size: 32),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      widget.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11.5,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomHint extends StatelessWidget {
  const _BottomHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 10),
      decoration: const BoxDecoration(
        color: Color(0xAA0A0A18),
        border: Border(top: BorderSide(color: Colors.white10)),
      ),
      child: Text(
        S.of(context).t('settings.hint'),
        style: const TextStyle(
          color: kDim,
          fontSize: 12,
          letterSpacing: .8,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}
