import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_localizations.dart';
import '../theme.dart';
import 'app_backdrop.dart';
import 'app_motion.dart';
import 'back_guard.dart';
import 'player_screen.dart';
import 'top_nav.dart';
import 'tv_focus.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  final FocusNode _searchFocus = FocusNode(debugLabel: 'search');
  final List<FocusNode> _kindFocus = [
    for (final kind in MediaKind.values)
      FocusNode(debugLabel: 'search-${kind.name}'),
  ];
  Timer? _debounce;
  MediaKind _kind = MediaKind.live;
  List<MediaItem> _results = const [];
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _searchFocus.dispose();
    for (final node in _kindFocus) {
      node.dispose();
    }
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _search);
  }

  Future<void> _search() async {
    final query = _controller.text.trim();
    if (query.isEmpty) {
      setState(() => _results = const []);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Repository.I.search(_kind, query);
      if (!mounted) return;
      setState(() {
        _results = results;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _setKind(MediaKind kind) {
    if (_kind == kind) return;
    setState(() => _kind = kind);
    _search();
  }

  /// D-pad DOWN leaves the keyboard and highlights the active filter chip.
  void _focusKindChip([MediaKind? kind]) {
    final index = (kind ?? _kind).index.clamp(0, _kindFocus.length - 1);
    _kindFocus[index].requestFocus();
  }

  void _moveKindFocus(int index, int delta) {
    final target = index + delta;
    if (target < 0) {
      _searchFocus.requestFocus();
      return;
    }
    if (target >= _kindFocus.length) return;
    _kindFocus[target].requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return GuardedBack(
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            const AppBackdrop(),
            Column(
              children: [
                const TopNav(current: 'search'),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Focus(
                          canRequestFocus: false,
                          skipTraversal: true,
                          onKeyEvent: (node, event) {
                            if (event is KeyDownEvent &&
                                (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown ||
                                    event.logicalKey ==
                                        LogicalKeyboardKey.arrowUp)) {
                              _focusKindChip();
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          child: TextField(
                            controller: _controller,
                            focusNode: _searchFocus,
                            autofocus: true,
                            onChanged: _onChanged,
                            onSubmitted: (_) => _search(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                            ),
                            decoration: InputDecoration(
                              hintText: S.of(context).t('search.hint'),
                              hintStyle: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                              ),
                              prefixIcon: const Icon(
                                Icons.search,
                                color: Colors.white,
                                size: 22,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 14,
                              ),
                              filled: true,
                              fillColor: const Color(0xFF151329),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      for (final kind in MediaKind.values) ...[
                        _KindChip(
                          label: switch (kind) {
                            MediaKind.live => S.of(context).t('nav.live'),
                            MediaKind.movie => S.of(context).t('nav.movies'),
                            MediaKind.series => S.of(context).t('nav.series'),
                          },
                          selected: _kind == kind,
                          focusNode: _kindFocus[kind.index],
                          onTap: () => _setKind(kind),
                          onUp: _searchFocus.requestFocus,
                          onLeft: () => _moveKindFocus(kind.index, -1),
                          onRight: () => _moveKindFocus(kind.index, 1),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: FadeSlideIn(
                    key: ValueKey(
                      'search-${_kind.name}-${_error != null
                          ? 'error'
                          : _loading
                          ? 'loading'
                          : _results.isEmpty
                          ? 'empty'
                          : 'results-${_results.length}-${_results.first.id}'}',
                    ),
                    begin: const Offset(0, 12),
                    child: _error != null
                        ? Center(
                            child: Text(
                              _error!,
                              style: const TextStyle(color: Colors.white),
                            ),
                          )
                        : _loading
                        ? const Center(
                            child: CircularProgressIndicator(color: kAccent),
                          )
                        : _results.isEmpty
                        ? Center(
                            child: Text(
                              S.of(context).t('search.type'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                            itemCount: _results.length,
                            itemBuilder: (ctx, i) {
                              final item = _results[i];
                              return _ResultTile(
                                item: item,
                                onTap: () => _play(i),
                              );
                            },
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _play(int index) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          items: List<MediaItem>.of(_results),
          initialIndex: index,
          kind: _kind,
        ),
      ),
    );
  }
}

class _ResultTile extends StatefulWidget {
  final MediaItem item;
  final VoidCallback onTap;

  const _ResultTile({required this.item, required this.onTap});

  @override
  State<_ResultTile> createState() => _ResultTileState();
}

class _ResultTileState extends State<_ResultTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return TvFocus(
      onActivate: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          height: 50,
          margin: const EdgeInsets.only(bottom: 3),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: _focused ? 0.14 : 0.03),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: _focused ? kAccent : Colors.transparent,
              width: 1.2,
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: 28,
                child: item.logo.isNotEmpty
                    ? Image.network(
                        item.logo,
                        fit: BoxFit.contain,
                        cacheWidth: 72,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                ),
              ),
              Icon(
                Icons.play_arrow_rounded,
                color: _focused ? kAccent : Colors.white,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KindChip extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final VoidCallback? onUp;
  final VoidCallback? onLeft;
  final VoidCallback? onRight;

  const _KindChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.focusNode,
    this.onUp,
    this.onLeft,
    this.onRight,
  });

  @override
  State<_KindChip> createState() => _KindChipState();
}

class _KindChipState extends State<_KindChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final highlighted = widget.selected || _focused;
    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (node, event) {
        if (isTvActivateKey(event)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent) {
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowUp) {
            widget.onUp?.call();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowLeft) {
            widget.onLeft?.call();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowRight) {
            widget.onRight?.call();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            color: widget.selected ? kPurple : const Color(0xFF151329),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: _focused
                  ? kAccent
                  : (highlighted ? kAccent : Colors.white24),
              width: _focused ? 2 : 1,
            ),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              color: widget.selected ? Colors.white : Colors.white,
              fontSize: 14,
            ),
          ),
        ),
      ),
    );
  }
}
