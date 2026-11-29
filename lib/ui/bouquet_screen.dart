import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_localizations.dart';
import '../theme.dart';
import 'app_backdrop.dart';
import 'back_guard.dart';
import 'tv_focus.dart';

/// Bouquet (category) visibility editor for Xtream and MAG playlists.
///
/// Three columns show the Live TV, Movies and Series bouquets. Only the
/// checked ones are listed by the corresponding screens once saved.
class BouquetScreen extends StatefulWidget {
  final PlaylistConfig playlist;

  const BouquetScreen({super.key, required this.playlist});

  @override
  State<BouquetScreen> createState() => _BouquetScreenState();
}

class _BouquetScreenState extends State<BouquetScreen> {
  final Map<MediaKind, List<MediaCategory>> _categories = {};
  final Map<MediaKind, Set<String>> _selected = {};
  final Map<MediaKind, bool> _loading = {};
  final Map<MediaKind, String> _errors = {};

  // One focus node per visible bouquet row, plus the two action buttons, so
  // LEFT/RIGHT can jump between the three columns instead of walking the
  // whole list before reaching Annuler/Enregistrer.
  final Map<MediaKind, Map<int, FocusNode>> _rowNodes = {};
  final Map<MediaKind, ScrollController> _scrolls = {
    for (final kind in MediaKind.values) kind: ScrollController(),
  };
  final FocusNode _cancelFocus = FocusNode(debugLabel: 'bouquets-cancel');
  final FocusNode _saveFocus = FocusNode(debugLabel: 'bouquets-save');
  bool _compact = false;

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    for (final kind in MediaKind.values) {
      _categories[kind] = const [];
      _selected[kind] = <String>{};
      _loading[kind] = true;
      _errors[kind] = '';
      _loadKind(kind);
    }
  }

  @override
  void dispose() {
    for (final nodes in _rowNodes.values) {
      for (final node in nodes.values) {
        node.dispose();
      }
    }
    for (final controller in _scrolls.values) {
      controller.dispose();
    }
    _cancelFocus.dispose();
    _saveFocus.dispose();
    super.dispose();
  }

  FocusNode _rowNode(MediaKind kind, int index) {
    final nodes = _rowNodes.putIfAbsent(kind, () => <int, FocusNode>{});
    return nodes.putIfAbsent(
      index,
      () => FocusNode(debugLabel: 'bouquet-${kind.key}-$index'),
    );
  }

  double _rowExtent(bool compact) => (compact ? 30.0 : 36.0) + 3.0;

  /// Moves the focus to [index] in [kind], scrolling that column first when
  /// the target row is outside the widgets currently built by the ListView.
  void _focusRow(MediaKind kind, int index) {
    final categories = _categories[kind]!;
    if (categories.isEmpty || _loading[kind]! || _errors[kind]!.isNotEmpty) {
      return;
    }
    final target = index.clamp(0, categories.length - 1);
    final node = _rowNode(kind, target);
    if (node.context != null) {
      node.requestFocus();
      return;
    }
    final controller = _scrolls[kind]!;
    if (controller.hasClients) {
      final offset = (target * _rowExtent(_compact)).clamp(
        0.0,
        controller.position.maxScrollExtent,
      );
      controller.jumpTo(offset);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _rowNode(kind, target).requestFocus();
    });
  }

  /// Moves to the nearest loaded column in [step] direction. Returns false
  /// when there is none, so the caller can fall back to the action buttons.
  bool _moveColumn(MediaKind from, int index, int step) {
    final order = MediaKind.values;
    var position = order.indexOf(from) + step;
    while (position >= 0 && position < order.length) {
      final target = order[position];
      final ready =
          !_loading[target]! &&
          _errors[target]!.isEmpty &&
          _categories[target]!.isNotEmpty;
      if (ready) {
        _focusRow(target, index);
        return true;
      }
      position += step;
    }
    return false;
  }

  /// Handles LEFT/RIGHT from the row at [index] in [kind]. The row itself
  /// calls this from its focus node so the key is handled before the
  /// ListView's own scrolling shortcuts.
  void _moveFrom(MediaKind kind, int index, int step) {
    if (step < 0 && kind == MediaKind.live) {
      _cancelFocus.requestFocus();
      return;
    }
    if (step > 0 && kind == MediaKind.series) {
      _saveFocus.requestFocus();
      return;
    }
    if (_moveColumn(kind, index, step)) return;
    // No other loaded list in that direction: go to the matching action.
    if (step > 0) {
      _saveFocus.requestFocus();
    } else {
      _cancelFocus.requestFocus();
    }
  }

  Future<void> _loadKind(MediaKind kind) async {
    setState(() {
      _loading[kind] = true;
      _errors[kind] = '';
    });
    try {
      final list = await Repository.I.allCategoriesFor(widget.playlist, kind);
      if (!mounted) return;
      final stored = widget.playlist.visibleCategories[kind.key];
      setState(() {
        _categories[kind] = list;
        _selected[kind] = stored == null
            ? list.map((category) => category.id).toSet()
            : stored.toSet();
        _loading[kind] = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading[kind] = false;
        _errors[kind] = '$e';
      });
    }
  }

  void _toggle(MediaKind kind, String id) {
    setState(() {
      final selected = _selected[kind]!;
      if (!selected.remove(id)) selected.add(id);
    });
  }

  void _toggleAll(MediaKind kind) {
    setState(() {
      final all = _categories[kind]!.map((category) => category.id).toSet();
      final selected = _selected[kind]!;
      if (selected.length == all.length && selected.containsAll(all)) {
        selected.clear();
      } else {
        selected
          ..clear()
          ..addAll(all);
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final visible = Map<String, List<String>>.from(
      widget.playlist.visibleCategories,
    );
    for (final kind in MediaKind.values) {
      // A column that failed to load keeps its previous selection instead of
      // hiding every bouquet of that kind.
      if (_errors[kind]!.isNotEmpty) continue;
      final selected = _selected[kind]!;
      visible[kind.key] = _categories[kind]!
          .where((category) => selected.contains(category.id))
          .map((category) => category.id)
          .toList();
    }
    await Repository.I.saveCategoryVisibility(widget.playlist.id, visible);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final title = widget.playlist.name.isEmpty
        ? widget.playlist.url
        : widget.playlist.name;
    return GuardedBack(
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            const AppBackdrop(),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: kRed,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.checklist_rounded,
                            color: Colors.white,
                            size: 23,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          s.t('bouquets.title'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                s.t('bouquets.subtitle'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final compact = constraints.maxWidth < 760;
                          // Remembered for _focusRow(): OUTSIDE the
                          // LayoutBuilder it still needs the same row extent.
                          _compact = compact;
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < MediaKind.values.length; i++)
                                Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.only(
                                      right: i == MediaKind.values.length - 1
                                          ? 0
                                          : (compact ? 4 : 10),
                                    ),
                                    child: _buildColumn(
                                      MediaKind.values[i],
                                      compact: compact,
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _ActionButton(
                          focusNode: _cancelFocus,
                          label: s.t('setup.cancel'),
                          onTap: () => Navigator.of(context).pop(false),
                        ),
                        const SizedBox(width: 10),
                        _ActionButton(
                          focusNode: _saveFocus,
                          label: s.t('bouquets.save'),
                          primary: true,
                          busy: _saving,
                          onTap: _save,
                        ),
                      ],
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

  Widget _buildColumn(MediaKind kind, {required bool compact}) {
    final s = S.of(context);
    final categories = _categories[kind]!;
    final selected = _selected[kind]!;
    final allSelected =
        categories.isNotEmpty &&
        selected.length == categories.length &&
        selected.containsAll(categories.map((category) => category.id));
    return Container(
      decoration: BoxDecoration(
        color: kPanel.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 14,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: const BoxDecoration(
              gradient: kTileGradient,
              borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    kind.label.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: compact ? 12.5 : 14.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                if (!_loading[kind]! &&
                    _errors[kind]!.isEmpty &&
                    categories.isNotEmpty)
                  Text(
                    '${selected.length}/${categories.length}',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                const SizedBox(width: 4),
                if (!_loading[kind]! && _errors[kind]!.isEmpty)
                  _AllChip(
                    label: s.t('bouquets.all'),
                    checked: allSelected,
                    compact: compact,
                    onTap: () => _toggleAll(kind),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _loading[kind]!
                ? const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        color: kAccent,
                        strokeWidth: 2,
                      ),
                    ),
                  )
                : _errors[kind]!.isNotEmpty
                ? _buildError(kind)
                : categories.isEmpty
                ? Center(
                    child: Text(
                      s.t('bouquets.empty'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrolls[kind],
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    // Fixed extent keeps the same row aligned when LEFT/RIGHT
                    // jumps to another column, and lets _focusRow() scroll
                    // directly to an item that is not built yet.
                    itemExtent: _rowExtent(compact),
                    itemCount: categories.length,
                    itemBuilder: (context, index) {
                      final category = categories[index];
                      return _BouquetRow(
                        label: category.name,
                        checked: selected.contains(category.id),
                        compact: compact,
                        height: compact ? 30.0 : 36.0,
                        autofocus: kind == MediaKind.live && index == 0,
                        focusNode: _rowNode(kind, index),
                        onFocusChange: null,
                        onLeft: () => _moveFrom(kind, index, -1),
                        onRight: () => _moveFrom(kind, index, 1),
                        onTap: () => _toggle(kind, category.id),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildError(MediaKind kind) {
    final s = S.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              s.t('bouquets.error'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            _AllChip(
              label: s.t('bouquets.retry'),
              checked: false,
              compact: true,
              showCheck: false,
              onTap: () => _loadKind(kind),
            ),
          ],
        ),
      ),
    );
  }
}

class _BouquetRow extends StatefulWidget {
  final String label;
  final bool checked;
  final bool compact;
  final double height;
  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;
  final VoidCallback onLeft;
  final VoidCallback onRight;
  final VoidCallback onTap;

  const _BouquetRow({
    required this.label,
    required this.checked,
    required this.compact,
    required this.height,
    required this.autofocus,
    required this.focusNode,
    required this.onFocusChange,
    required this.onLeft,
    required this.onRight,
    required this.onTap,
  });

  @override
  State<_BouquetRow> createState() => _BouquetRowState();
}

class _BouquetRowState extends State<_BouquetRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 3 : 5,
        vertical: 1.5,
      ),
      child: TvFocus(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        onActivate: widget.onTap,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              widget.onLeft();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              widget.onRight();
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        onFocusChange: (focused) {
          setState(() => _focused = focused);
          widget.onFocusChange?.call(focused);
          if (focused) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              Scrollable.ensureVisible(
                context,
                alignment: 0.5,
                duration: const Duration(milliseconds: 120),
              );
            });
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            height: widget.height,
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 4 : 7,
              vertical: widget.compact ? 6 : 8,
            ),
            decoration: BoxDecoration(
              color: _focused
                  ? Colors.white.withValues(alpha: 0.16)
                  : widget.checked
                  ? kPurple.withValues(alpha: 0.30)
                  : Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: _focused
                    ? Colors.white
                    : widget.checked
                    ? kPurple.withValues(alpha: 0.75)
                    : Colors.transparent,
                width: 1.4,
              ),
            ),
            child: Row(
              children: [
                _CheckBox(checked: widget.checked),
                SizedBox(width: widget.compact ? 5 : 7),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: widget.compact ? 10.5 : 12.0,
                      fontWeight: widget.checked
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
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

class _CheckBox extends StatelessWidget {
  final bool checked;

  const _CheckBox({required this.checked});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: checked ? kAccent : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: checked ? kAccent : Colors.white54,
          width: 1.6,
        ),
      ),
      child: checked
          ? const Icon(Icons.check_rounded, color: kTileBottom, size: 14)
          : null,
    );
  }
}

class _AllChip extends StatefulWidget {
  final String label;
  final bool checked;
  final bool compact;
  final bool showCheck;
  final VoidCallback onTap;

  const _AllChip({
    required this.label,
    required this.checked,
    required this.compact,
    required this.onTap,
    this.showCheck = true,
  });

  @override
  State<_AllChip> createState() => _AllChipState();
}

class _AllChipState extends State<_AllChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      onActivate: widget.onTap,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? 4 : 6,
            vertical: 3,
          ),
          decoration: BoxDecoration(
            color: _focused
                ? Colors.white.withValues(alpha: 0.25)
                : Colors.black.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: _focused ? Colors.white : Colors.white24,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.showCheck) ...[
                Icon(
                  widget.checked
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  color: widget.checked ? kAccent : Colors.white70,
                  size: 13,
                ),
                const SizedBox(width: 3),
              ],
              Text(
                widget.label,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: widget.compact ? 9 : 10.5,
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

class _ActionButton extends StatefulWidget {
  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool busy;
  final FocusNode? focusNode;

  const _ActionButton({
    required this.label,
    required this.onTap,
    this.primary = false,
    this.busy = false,
    this.focusNode,
  });

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      focusNode: widget.focusNode,
      onActivate: widget.busy ? null : widget.onTap,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: GestureDetector(
        onTap: widget.busy ? null : widget.onTap,
        child: Container(
          width: 150,
          height: 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.primary
                ? (_focused ? const Color(0xFF8577F0) : kPurple)
                : (_focused ? kPanelAlt : kPanel),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _focused ? Colors.white : Colors.white24,
              width: _focused ? 2 : 1,
            ),
          ),
          child: widget.busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                )
              : Text(
                  widget.label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      ),
    );
  }
}
