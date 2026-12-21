import 'package:flutter/material.dart';

import '../data/catalog_service.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_localizations.dart';
import '../theme.dart';
import 'app_backdrop.dart';
import 'app_motion.dart';
import 'back_guard.dart';
import 'marquee_text.dart';
import 'player_screen.dart';
import 'top_nav.dart';
import 'tv_focus.dart';

class PosterScreen extends StatefulWidget {
  final MediaKind kind;
  const PosterScreen({super.key, required this.kind});

  @override
  State<PosterScreen> createState() => _PosterScreenState();
}

class _PosterScreenState extends State<PosterScreen> {
  static const _pageSize = 50;

  final List<MediaCategory> _categories = [];
  final List<MediaItem> _items = [];

  /// The focused poster. Its complete name replaces the bouquet name above
  /// the grid; the bouquet name itself lives in the top header now.
  MediaItem? _selectedItem;

  final ScrollController _scroll = ScrollController();
  final FocusNode _firstPosterFocus = FocusNode(debugLabel: 'poster-first');
  bool _focusGridAfterLoad = false;

  String? _categoryId;
  bool _loadingCategories = true;
  bool _loadingItems = false;
  bool _hasMore = true;
  int _offset = 0;
  int _itemsToken = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
    _loadCategories();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _firstPosterFocus.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 600) {
      _loadMore();
    }
  }

  Future<void> _loadCategories() async {
    try {
      final categories = await Repository.I.categories(widget.kind);
      if (!mounted) return;
      setState(() {
        _categories
          ..clear()
          ..addAll(categories);
        _loadingCategories = false;
      });
      if (categories.isNotEmpty) {
        // The two smart bouquets are shown first but the screen still opens
        // on the provider's first real bouquet, as before.
        final initial = categories.firstWhere(
          (category) => !isVirtualCategory(category.id),
          orElse: () => categories.first,
        );
        _categoryId = initial.id;
        await _loadItems(initial.id);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loadingCategories = false;
      });
    }
  }

  Future<void> _loadItems(String categoryId, {bool append = false}) async {
    // A newer selection supersedes any request still in flight; its result is
    // discarded through the token instead of blocking the new category.
    final token = ++_itemsToken;
    if (!append) {
      setState(() {
        _items.clear();
        _selectedItem = null;
        _offset = 0;
        _hasMore = true;
      });
    }
    setState(() => _loadingItems = true);
    try {
      final page = await Repository.I.items(
        widget.kind,
        categoryId,
        limit: _pageSize,
        offset: _offset,
      );
      if (!mounted || token != _itemsToken) return;
      setState(() {
        _items.addAll(page);
        // Keep the bar filled even before the remote focuses a poster.
        if (_selectedItem == null && page.isNotEmpty) {
          _selectedItem = page.first;
        }
        _offset += page.length;
        _hasMore = page.length == _pageSize;
        _loadingItems = false;
      });
      if (_focusGridAfterLoad) {
        _focusGridAfterLoad = false;
        _focusFirstPoster();
      }
    } catch (e) {
      if (!mounted || token != _itemsToken) return;
      _focusGridAfterLoad = false;
      setState(() {
        _error = '$e';
        _loadingItems = false;
      });
    }
  }

  Future<void> _loadMore() async {
    final id = _categoryId;
    if (id == null || !_hasMore || _loadingItems) return;
    await _loadItems(id, append: true);
  }

  void _selectCategory(String id, {bool focusGrid = false}) {
    if (_categoryId == id) {
      if (_items.isNotEmpty) {
        if (focusGrid) _focusFirstPoster();
        return;
      }
      if (_loadingItems) {
        // The category is already loading; focus when it arrives.
        if (focusGrid) _focusGridAfterLoad = true;
        return;
      }
      _focusGridAfterLoad = false;
      return;
    }
    _focusGridAfterLoad = focusGrid;
    setState(() => _categoryId = id);
    _loadItems(id);
  }

  void _focusFirstPoster() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      // The first card is built during the next frame after the jump, so the
      // FocusNode is only attachable then.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _firstPosterFocus.requestFocus();
      });
    });
  }

  Future<void> _open(int index) async {
    final item = _items[index];
    if (widget.kind == MediaKind.series &&
        (Repository.I.isXtream || Repository.I.isStalker)) {
      await showDialog(
        context: context,
        builder: (_) => _EpisodesDialog(series: item),
      );
      return;
    }
    _play(index, _items);
  }

  void _play(int index, List<MediaItem> items) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          items: List<MediaItem>.of(items),
          initialIndex: index,
          kind: widget.kind,
          groupName: _currentCategory?.name ?? '',
        ),
      ),
    );
  }

  MediaCategory? get _currentCategory {
    for (final c in _categories) {
      if (c.id == _categoryId) return c;
    }
    return null;
  }

  String get _emptyMessage {
    if (_categoryId == kNewCategoryId) return S.current.t('category.noNew');
    if (_categoryId == kRecentCategoryId) {
      return S.current.t('category.noRecent');
    }
    return S.current.t('poster.noItems');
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
                TopNav(
                  current: widget.kind == MediaKind.movie ? 'movies' : 'series',
                  background: kTileGradient,
                  trailingLabel: _currentCategory?.name,
                ),
                Expanded(
                  child: _error != null && _categories.isEmpty
                      ? Center(
                          child: Text(
                            _error!,
                            style: const TextStyle(color: Colors.white),
                          ),
                        )
                      : Row(
                          children: [
                            Expanded(flex: 27, child: _buildLeftPanel()),
                            Expanded(flex: 73, child: _buildGrid()),
                          ],
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLeftPanel() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 0, 12),
      decoration: BoxDecoration(
        gradient: kTileGradient,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: _loadingCategories
          ? const Center(child: CircularProgressIndicator(color: kAccent))
          : FadeSlideIn(
              key: ValueKey('poster-categories-${_categories.length}'),
              begin: const Offset(0, 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // 16 categories visible per page.
                  final extent = ((constraints.maxHeight - 16) / 16).clamp(
                    22.0,
                    48.0,
                  );
                  return ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemExtent: extent,
                    itemCount: _categories.length,
                    itemBuilder: (ctx, i) {
                      final category = _categories[i];
                      return _CategoryTile(
                        category: category,
                        selected: category.id == _categoryId,
                        autofocus: i == 0,
                        // Moving focus must not load a new category; only OK
                        // selects it and brings the first poster into focus.
                        onFocus: () {},
                        onTap: () =>
                            _selectCategory(category.id, focusGrid: true),
                      );
                    },
                  );
                },
              ),
            ),
    );
  }

  Widget _buildGrid() {
    final category = _currentCategory;
    final total = category != null && category.count > 0
        ? category.count
        : _items.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 18, 6),
          child: Row(
            children: [
              Expanded(
                child: FadeSlideIn(
                  key: ValueKey(
                    'poster-title-${_selectedItem?.id ?? _categoryId ?? ''}',
                  ),
                  begin: const Offset(0, 6),
                  duration: const Duration(milliseconds: 180),
                  child: MarqueeText(
                    text: _selectedItem?.name ?? category?.name ?? '',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              Text(
                S.of(context).t('poster.all', {'total': '$total'}),
                style: const TextStyle(color: Colors.white, fontSize: 19),
              ),
            ],
          ),
        ),
        Expanded(
          child: FadeSlideIn(
            key: ValueKey(
              'poster-body-${_categoryId ?? ''}-${_loadingItems && _items.isEmpty
                  ? 'loading'
                  : _items.isEmpty
                  ? 'empty'
                  : 'ready'}',
            ),
            child: _loadingItems && _items.isEmpty
                ? const Center(child: CircularProgressIndicator(color: kAccent))
                : _items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _emptyMessage,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: kDim,
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  )
                : GridView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 2, 18, 16),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          childAspectRatio: 0.66,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                        ),
                    itemCount: _items.length + (_hasMore ? 1 : 0),
                    itemBuilder: (ctx, i) {
                      if (i >= _items.length) {
                        return const Center(
                          child: SizedBox(
                            width: 30,
                            height: 30,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: kAccent,
                            ),
                          ),
                        );
                      }
                      return _PosterCard(
                        item: _items[i],
                        focusNode: i == 0 ? _firstPosterFocus : null,
                        onFocus: () =>
                            setState(() => _selectedItem = _items[i]),
                        onTap: () => _open(i),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class _CategoryTile extends StatefulWidget {
  final MediaCategory category;
  final bool selected;
  final bool autofocus;
  final VoidCallback onFocus;
  final VoidCallback onTap;

  const _CategoryTile({
    required this.category,
    required this.selected,
    required this.onFocus,
    required this.onTap,
    this.autofocus = false,
  });

  @override
  State<_CategoryTile> createState() => _CategoryTileState();
}

class _CategoryTileState extends State<_CategoryTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) widget.onFocus();
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _focused
                ? Colors.white.withValues(alpha: 0.22)
                : widget.selected
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: _focused ? kAccent : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.category.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12.0,
                    fontWeight: _focused || widget.selected
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ),
              if (widget.category.count > 0)
                Text(
                  '${widget.category.count}',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(color: Colors.white, fontSize: 11),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PosterCard extends StatefulWidget {
  final MediaItem item;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  /// Lifts the focused item to the screen so its full name can be shown in the
  /// bar above the grid.
  final VoidCallback? onFocus;

  const _PosterCard({
    required this.item,
    required this.onTap,
    this.focusNode,
    this.onFocus,
  });

  @override
  State<_PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<_PosterCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      focusNode: widget.focusNode,
      onActivate: widget.onTap,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) widget.onFocus?.call();
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: _focused ? Colors.white : Colors.transparent,
              width: 3,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  color: const Color(0xFF141225),
                  child: widget.item.logo.isNotEmpty
                      ? Image.network(
                          widget.item.logo,
                          fit: BoxFit.cover,
                          cacheWidth: 420,
                          errorBuilder: (_, __, ___) => _placeholder(),
                        )
                      : _placeholder(),
                ),
              ),
              if (widget.item.rating > 0)
                Positioned(
                  left: 6,
                  bottom: 60,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2E6FD8),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      widget.item.rating.toStringAsFixed(
                        widget.item.rating.truncateToDouble() ==
                                widget.item.rating
                            ? 0
                            : 1,
                      ),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  height: 54,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.66),
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(4),
                    ),
                  ),
                  child: Text(
                    widget.item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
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

  Widget _placeholder() {
    return Container(
      color: const Color(0xFF1B1830),
      child: const Icon(
        Icons.movie_creation_outlined,
        color: Colors.white24,
        size: 46,
      ),
    );
  }
}

class _EpisodesDialog extends StatefulWidget {
  final MediaItem series;
  const _EpisodesDialog({required this.series});

  @override
  State<_EpisodesDialog> createState() => _EpisodesDialogState();
}

class _EpisodesDialogState extends State<_EpisodesDialog> {
  List<MediaItem>? _episodes;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final episodes = await Repository.I.episodes(widget.series);
      if (!mounted) return;
      setState(() => _episodes = episodes);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  void _playEpisode(int index) {
    final navigator = Navigator.of(context, rootNavigator: true);
    navigator.pop();
    navigator.push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          items: List<MediaItem>.of(_episodes!),
          initialIndex: index,
          kind: MediaKind.series,
          groupName: widget.series.name,
          historyItem: widget.series,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        width: size.width * 0.82,
        height: size.height * 0.84,
        decoration: BoxDecoration(
          gradient: kTileGradient,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                ),
              ),
              child: Text(
                widget.series.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            Expanded(
              child: _error != null
                  ? Center(
                      child: Text(
                        _error!,
                        style: const TextStyle(color: Colors.white),
                      ),
                    )
                  : _episodes == null
                  ? const Center(
                      child: CircularProgressIndicator(color: kAccent),
                    )
                  : _episodes!.isEmpty
                  ? Center(
                      child: Text(
                        S.of(context).t('poster.noEpisodes'),
                        style: const TextStyle(color: Colors.white),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: _episodes!.length,
                      itemBuilder: (ctx, i) {
                        final episode = _episodes![i];
                        return _EpisodeTile(
                          episode: episode,
                          autofocus: i == 0,
                          onTap: () => _playEpisode(i),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EpisodeTile extends StatefulWidget {
  final MediaItem episode;
  final bool autofocus;
  final VoidCallback onTap;

  const _EpisodeTile({
    required this.episode,
    required this.onTap,
    this.autofocus = false,
  });

  @override
  State<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends State<_EpisodeTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: 52,
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: _focused
                ? Colors.white.withValues(alpha: 0.18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: Border(
              bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.play_arrow, size: 20, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.episode.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white, fontSize: 14.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
