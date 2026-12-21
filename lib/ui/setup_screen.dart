import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';

import '../data/license_service.dart';
import '../data/refresh_service.dart';
import '../data/repository.dart';
import '../data/stalker_api.dart';
import '../data/web_admin.dart';
import '../data/xtream_api.dart';
import '../l10n/app_localizations.dart';
import '../theme.dart';
import 'app_backdrop.dart';
import 'app_motion.dart';
import 'back_guard.dart';
import 'bouquet_screen.dart';
import 'tv_focus.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _urlCtrl = TextEditingController();
  final _serverCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _macCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();

  // Explicit focus nodes let the TV remote move from one text field to the
  // next with UP/DOWN, and let the keyboard's "Next" action do the same.
  late final FocusNode _nameFocus;
  late final FocusNode _m3uFocus;
  late final FocusNode _serverFocus;
  late final FocusNode _userFocus;
  late final FocusNode _passFocus;
  late final FocusNode _macFocus;
  late final FocusNode _saveFocus;
  final ScrollController _formScroll = ScrollController();

  List<FocusNode> get _activeFieldNodes => switch (_mode) {
    'xtream' => [_nameFocus, _serverFocus, _userFocus, _passFocus],
    'stalker' => [_nameFocus, _serverFocus, _macFocus],
    _ => [_nameFocus, _m3uFocus],
  };

  FocusNode _fieldFocus() => FocusNode(
    onKeyEvent: (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      final nodes = _activeFieldNodes;
      final index = nodes.indexOf(node);
      if (index < 0) return KeyEventResult.ignored;
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        if (index + 1 < nodes.length) {
          nodes[index + 1].requestFocus();
          return KeyEventResult.handled;
        }
        // The last field must be able to reach the Save / Connect button.
        _saveFocus.requestFocus();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp && index > 0) {
        nodes[index - 1].requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
  );

  String _mode = 'm3u';
  bool get _xtreamMode => _mode == 'xtream';
  bool get _stalkerMode => _mode == 'stalker';
  bool _formVisible = false;
  bool _busy = false;
  bool _activation = false;
  double _progress = 0;
  String _status = '';
  String? _error;
  String? _editId;
  LicenseSnapshot? _license;
  late final Future<DeviceIdentity> _identityFuture;

  bool get _editing => _editId != null;

  @override
  void initState() {
    super.initState();
    _saveFocus = FocusNode();
    _saveFocus.addListener(() {
      if (!_saveFocus.hasFocus) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_formScroll.hasClients) return;
        _formScroll.animateTo(
          _formScroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      });
    });
    _nameFocus = _fieldFocus();
    _m3uFocus = _fieldFocus();
    _serverFocus = _fieldFocus();
    _userFocus = _fieldFocus();
    _passFocus = _fieldFocus();
    _macFocus = _fieldFocus();
    _formVisible = Repository.I.playlists.isEmpty;
    _identityFuture = LicenseService.I.identity();
    Repository.I.playlistsVersion.addListener(_onVersion);
    _loadLicense();
  }

  Future<void> _loadLicense() async {
    final snapshot = await LicenseService.I.cached();
    if (mounted) setState(() => _license = snapshot);
  }

  @override
  void dispose() {
    Repository.I.playlistsVersion.removeListener(_onVersion);
    _urlCtrl.dispose();
    _serverCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _macCtrl.dispose();
    _nameCtrl.dispose();
    _nameFocus.dispose();
    _m3uFocus.dispose();
    _serverFocus.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    _macFocus.dispose();
    _saveFocus.dispose();
    _formScroll.dispose();
    super.dispose();
  }

  void _onVersion() {
    if (mounted) setState(() {});
  }

  void _showForm({String mode = 'm3u'}) {
    _urlCtrl.clear();
    _serverCtrl.clear();
    _userCtrl.clear();
    _passCtrl.clear();
    _macCtrl.clear();
    _nameCtrl.clear();
    setState(() {
      _formVisible = true;
      _mode = mode;
      _error = null;
      _editId = null;
    });
  }

  void _startEdit(PlaylistConfig playlist) {
    setState(() {
      _formVisible = true;
      _editId = playlist.id;
      _mode = playlist.type == 'xtream'
          ? 'xtream'
          : (playlist.type == 'stalker' || playlist.type == 'mag')
          ? 'stalker'
          : 'm3u';
      _nameCtrl.text = playlist.name;
      _serverCtrl.text = playlist.url;
      _userCtrl.text = playlist.username;
      _passCtrl.text = playlist.password;
      _macCtrl.text = playlist.mac;
      _urlCtrl.text = playlist.url;
      _error = null;
    });
  }

  void _cancelForm() {
    setState(() {
      _formVisible = false;
      _editId = null;
      _error = null;
    });
  }

  Future<void> _playlistActions(PlaylistConfig playlist) async {
    if (_busy) return;
    final action = await showDialog<String>(
      context: context,
      builder: (_) => _PlaylistActionsDialog(
        playlist: playlist,
        active: Repository.I.config?.id == playlist.id,
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'play') {
      await _activate(playlist);
    } else if (action == 'edit') {
      _startEdit(playlist);
    } else if (action == 'bouquets') {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => BouquetScreen(playlist: playlist)),
      );
      if (mounted) setState(() {});
    } else if (action == 'delete') {
      await _deletePlaylist(playlist);
    }
  }

  Future<void> _deletePlaylist(PlaylistConfig playlist) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _DeletePlaylistDialog(playlist: playlist),
    );
    if (!mounted || confirmed != true) return;
    await Repository.I.deletePlaylist(playlist.id);
    if (!mounted) return;
    setState(() {
      if (_editId == playlist.id) _editId = null;
      _formVisible = Repository.I.playlists.isEmpty;
    });
  }

  // ---------------------------------------------------------------------------
  // Connecting / importing
  // ---------------------------------------------------------------------------

  Future<void> _start() async {
    if (_busy) return;
    final editId = _editId;
    setState(() {
      _error = null;
      _busy = true;
      _progress = 0;
      _status = editId == null ? 'Starting...' : 'Saving...';
    });
    try {
      if (editId != null) {
        await _updatePlaylist(editId);
      } else if (_stalkerMode) {
        await _connectStalker(
          _serverCtrl.text.trim(),
          _macCtrl.text.trim(),
          _nameCtrl.text.trim(),
        );
      } else if (_xtreamMode) {
        await _connectXtream(
          _serverCtrl.text.trim(),
          _userCtrl.text.trim(),
          _passCtrl.text.trim(),
          _nameCtrl.text.trim(),
        );
      } else {
        await _connectLink(_urlCtrl.text.trim());
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _progress = 0;
        _formVisible = false;
        _editId = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _prettyError(e);
      });
    }
  }

  Future<void> _updatePlaylist(String id) async {
    PlaylistConfig? old;
    for (final playlist in Repository.I.playlists) {
      if (playlist.id == id) old = playlist;
    }
    if (old == null) throw Exception('Playlist not found');

    if (old.type == 'stalker' || old.type == 'mag') {
      final portal = StalkerApi.normalizePortal(_serverCtrl.text.trim());
      final mac = StalkerApi.normalizeMac(_macCtrl.text.trim());
      final name = _nameCtrl.text.trim();
      if (portal.isEmpty) throw Exception('Portal URL is required');
      if (!StalkerApi.isValidMac(mac)) {
        throw Exception('Invalid MAC address');
      }
      setState(() => _status = 'Connecting to portal...');
      final api = StalkerApi(portal, mac);
      await api.connect();
      final expiry = await api.accountExpiry();
      final host = Uri.tryParse(portal)?.host ?? portal;
      final cfg = PlaylistConfig(
        id: id,
        type: 'stalker',
        name: name.isEmpty ? host : name,
        url: portal,
        mac: mac,
        expiry: expiry,
        visibleCategories: old.visibleCategories,
      );
      await Repository.I.savePlaylist(cfg, activate: false);
      if (Repository.I.config?.id == id) {
        await Repository.I.setPlaylist(cfg);
        await Repository.I.reload();
      }
      return;
    }

    if (old.type == 'xtream') {
      var server = _serverCtrl.text.trim();
      final username = _userCtrl.text.trim();
      final password = _passCtrl.text.trim();
      final name = _nameCtrl.text.trim();
      if (server.isEmpty || username.isEmpty || password.isEmpty) {
        throw Exception('Server, username and password are required');
      }
      if (!server.startsWith('http://') && !server.startsWith('https://')) {
        server = 'http://$server';
      }
      while (server.endsWith('/')) {
        server = server.substring(0, server.length - 1);
      }
      setState(() => _status = 'Checking account...');
      final info = await XtreamApi(server, username, password).serverInfo();
      final userInfo = (info['user_info'] as Map?) ?? {};
      final auth = userInfo['auth'];
      if (auth != 1 && auth != '1') {
        throw Exception('Authentication failed');
      }
      var expiry = '';
      final seconds = int.tryParse(userInfo['exp_date']?.toString() ?? '');
      if (seconds != null && seconds > 0) {
        final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
        expiry =
            '${date.day.toString().padLeft(2, '0')}/'
            '${date.month.toString().padLeft(2, '0')}/${date.year}';
      }
      final host = Uri.tryParse(server)?.host ?? server;
      final cfg = PlaylistConfig(
        id: id,
        type: 'xtream',
        name: name.isEmpty ? host : name,
        url: server,
        username: username,
        password: password,
        expiry: expiry,
        visibleCategories: old.visibleCategories,
      );
      await Repository.I.savePlaylist(cfg, activate: false);
      if (Repository.I.config?.id == id) {
        await Repository.I.setPlaylist(cfg);
        await Repository.I.reload();
      }
      return;
    }

    final url = _urlCtrl.text.trim();
    if (url.isEmpty) throw Exception('Enter a playlist URL');
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) throw Exception('Invalid URL');
    final name = _nameCtrl.text.trim();
    final cfg = PlaylistConfig(
      id: id,
      type: 'm3u',
      name: name.isEmpty ? (uri.host.isNotEmpty ? uri.host : old.name) : name,
      url: url,
      username: old.username,
      password: old.password,
      expiry: old.expiry,
    );
    final wasActive = Repository.I.config?.id == id;
    final urlChanged = old.url.trim() != url;
    await Repository.I.savePlaylist(cfg, activate: false);
    if (wasActive) {
      if (urlChanged || !await Repository.I.isM3uImported(id)) {
        setState(() {
          _status = 'Preparing...';
          _progress = 0;
        });
        await Repository.I.importM3u(
          url,
          playlistId: id,
          onProgress: (progress, status) {
            if (!mounted) return;
            setState(() {
              _progress = progress.clamp(0.0, 1.0);
              _status = status;
            });
          },
        );
      }
      await Repository.I.setPlaylist(cfg);
      await Repository.I.reload();
    }
  }

  Future<void> _connectLink(String input) async {
    if (input.isEmpty) {
      throw Exception('Enter a playlist URL');
    }
    final detected = PlaylistConfig.fromXtreamUrl(input);
    if (detected != null) {
      setState(() => _status = 'Connecting to server...');
      await _connectXtream(
        detected.url,
        detected.username,
        detected.password,
        _nameCtrl.text.trim(),
      );
      return;
    }

    final uri = Uri.tryParse(input);
    if (uri == null || !uri.hasScheme) {
      throw Exception('Invalid URL');
    }

    setState(() => _status = 'Preparing...');
    final saved = await Repository.I.savePlaylist(
      PlaylistConfig(
        type: 'm3u',
        name: _nameCtrl.text.trim().isEmpty ? uri.host : _nameCtrl.text.trim(),
        url: input,
      ),
      activate: false,
    );
    await Repository.I.importM3u(
      input,
      playlistId: saved.id,
      onProgress: (progress, status) {
        if (!mounted) return;
        setState(() {
          _progress = progress.clamp(0.0, 1.0);
          _status = status;
        });
      },
    );
    await Repository.I.activatePlaylist(saved.id);
  }

  Future<void> _connectXtream(
    String server,
    String username,
    String password,
    String name,
  ) async {
    if (server.isEmpty || username.isEmpty || password.isEmpty) {
      throw Exception('Server, username and password are required');
    }
    var base = server.trim();
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      base = 'http://$base';
    }
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final api = XtreamApi(base, username, password);
    setState(() => _status = 'Checking account...');
    final info = await api.serverInfo();
    final userInfo = (info['user_info'] as Map?) ?? {};
    final auth = userInfo['auth'];
    if (auth != 1 && auth != '1') {
      throw Exception('Authentication failed');
    }

    var expiry = '';
    final rawExp = userInfo['exp_date'];
    final seconds = int.tryParse(rawExp?.toString() ?? '');
    if (seconds != null && seconds > 0) {
      final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
      expiry =
          '${date.day.toString().padLeft(2, '0')}/'
          '${date.month.toString().padLeft(2, '0')}/${date.year}';
    }

    final host = Uri.tryParse(base)?.host ?? base;
    await Repository.I.savePlaylist(
      PlaylistConfig(
        type: 'xtream',
        name: name.isEmpty ? host : name,
        url: base,
        username: username,
        password: password,
        expiry: expiry,
      ),
    );

    setState(() {
      _progress = 1;
      _status = 'Connected';
    });
  }

  Future<void> _connectStalker(
    String portalInput,
    String macInput,
    String name,
  ) async {
    if (portalInput.isEmpty) throw Exception('Portal URL is required');
    if (!StalkerApi.isValidMac(macInput)) {
      throw Exception('Invalid MAC address');
    }
    final portal = StalkerApi.normalizePortal(portalInput);
    final mac = StalkerApi.normalizeMac(macInput);
    setState(() => _status = 'Connecting to portal...');
    final api = StalkerApi(portal, mac);
    await api.connect();
    final expiry = await api.accountExpiry();
    final host = Uri.tryParse(portal)?.host ?? portal;
    await Repository.I.savePlaylist(
      PlaylistConfig(
        type: 'stalker',
        name: name.isEmpty ? host : name,
        url: portal,
        mac: mac,
        expiry: expiry,
      ),
    );
    setState(() {
      _progress = 1;
      _status = 'Connected';
    });
  }

  Future<void> _activate(PlaylistConfig playlist) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _activation = true;
      _progress = 0;
      _status = S.current.t('setup.checking');
      _error = null;
    });
    try {
      // 1. Check the server and the subscription before switching: a dead or
      // expired account must leave the current playlist untouched.
      final checked = await _checkPlaylist(playlist);
      if (checked.expiry != playlist.expiry) {
        await Repository.I.savePlaylist(checked, activate: false);
      }
      // 2. Switch immediately. The channel list is already cached on disk (or
      // is loaded by the Live screen on demand); the full catalogue refresh
      // runs in the background and never blocks navigation.
      RefreshService.I.cancel();
      await Repository.I.activatePlaylist(playlist.id);
      await Repository.I.reload();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _activation = false;
      });
      unawaited(_refreshAfterSwitch(playlist));
      Navigator.pushNamedAndRemoveUntil(context, '/home', (_) => false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _activation = false;
        _error = _prettyError(e);
      });
      await _showActivationError(e);
    }
  }

  /// Starts the catalogue refresh after a playlist switch without keeping the
  /// user on the activation screen.
  Future<void> _refreshAfterSwitch(PlaylistConfig playlist) async {
    // An imported M3U list already lives in its local database; re-downloading
    // it on every switch would make switching slow again.
    if (playlist.type == 'm3u' &&
        await Repository.I.isM3uImported(playlist.id)) {
      return;
    }
    // Let a refresh started for the previous playlist stop at its next safe
    // point, then refresh the newly active one.
    await RefreshService.I.waitStopped();
    if (Repository.I.config?.id != playlist.id) return;
    await RefreshService.I.runNow();
  }

  /// Verifies the remote account without changing the active playlist.
  Future<PlaylistConfig> _checkPlaylist(PlaylistConfig playlist) async {
    final t = S.current;
    if (playlist.type == 'xtream') {
      final api = XtreamApi(playlist.url, playlist.username, playlist.password);
      Map<String, dynamic> info;
      try {
        info = await api.accountInfo();
        if (info['user_info'] is! Map) info = await api.serverInfo();
      } catch (_) {
        info = await api.serverInfo();
      }
      final userInfo = (info['user_info'] as Map?) ?? {};
      final auth = userInfo['auth'];
      if (auth != 1 && auth != '1') {
        throw _PlaylistError(t.t('setup.authFailed'));
      }
      final state = (userInfo['status']?.toString() ?? '').toLowerCase();
      if (state == 'expired' || state == 'banned' || state == 'disabled') {
        throw _PlaylistError(
          t.t('setup.expired', {
            'date': playlist.expiry.isEmpty ? '—' : playlist.expiry,
          }),
        );
      }
      final seconds = int.tryParse(userInfo['exp_date']?.toString() ?? '');
      if (seconds != null && seconds > 0) {
        final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
        if (_expired(date)) {
          throw _PlaylistError(
            t.t('setup.expired', {'date': _formatDate(date)}),
          );
        }
        return playlist.copyWith(expiry: _formatDate(date));
      }
      return playlist;
    }

    if (playlist.type == 'stalker' || playlist.type == 'mag') {
      final api = StalkerApi(playlist.url, playlist.mac);
      try {
        await api.connect();
      } on Exception catch (e) {
        final text = e.toString().toLowerCase();
        if (text.contains('refus') ||
            text.contains('auth') ||
            text.contains('mac')) {
          throw _PlaylistError(t.t('setup.authFailed'));
        }
        rethrow;
      }
      final expiry = await api.accountExpiry();
      if (expiry.isNotEmpty) {
        final date = _parseDate(expiry);
        if (date != null && _expired(date)) {
          throw _PlaylistError(t.t('setup.expired', {'date': expiry}));
        }
        return playlist.copyWith(expiry: expiry);
      }
      return playlist;
    }

    // M3U: there is no account, only the list itself. Read its first bytes to
    // make sure the link answers and really serves an M3U playlist.
    await _checkM3u(playlist.url);
    return playlist;
  }

  Future<void> _checkM3u(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) {
      throw _PlaylistError(S.current.t('setup.badM3u'));
    }
    final client = http.Client();
    try {
      final request = http.Request('GET', uri);
      request.headers['User-Agent'] = 'VLC/3.0.20 LibVLC/3.0.20';
      request.headers['Accept'] = '*/*';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 25));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw _PlaylistError(S.current.t('setup.serverDown'));
      }
      final head = BytesBuilder();
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 25),
      )) {
        head.add(chunk);
        if (head.length >= 8192) break;
      }
      final text = utf8.decode(head.takeBytes(), allowMalformed: true);
      if (!text.contains('#EXTM3U') && !text.contains('#EXTINF')) {
        throw _PlaylistError(S.current.t('setup.badM3u'));
      }
    } finally {
      client.close();
    }
  }

  bool _expired(DateTime date) {
    final now = DateTime.now();
    return DateTime(
      date.year,
      date.month,
      date.day,
    ).isBefore(DateTime(now.year, now.month, now.day));
  }

  String _formatDate(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';

  DateTime? _parseDate(String text) {
    final match = RegExp(r'(\d{1,2})/(\d{1,2})/(\d{4})').firstMatch(text);
    if (match == null) return null;
    return DateTime(
      int.parse(match.group(3)!),
      int.parse(match.group(2)!),
      int.parse(match.group(1)!),
    );
  }

  String _activationMessage(Object e) {
    if (e is _PlaylistError) return e.message;
    final text = e.toString();
    if (text.contains('SocketException') ||
        text.contains('Failed host lookup') ||
        text.contains('TimeoutException') ||
        text.contains('Connection refused') ||
        text.contains('Connection reset') ||
        text.contains('Connection closed') ||
        text.contains('ClientException') ||
        text.contains('HandshakeException')) {
      return S.current.t('setup.serverDown');
    }
    return S.current.t('setup.activationFailed', {'error': _prettyError(e)});
  }

  Future<void> _showActivationError(Object e) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _ActivationErrorDialog(message: _activationMessage(e)),
    );
  }

  String _prettyError(Object e) {
    final text = e.toString();
    if (text.contains('SocketException') ||
        text.contains('Failed host lookup')) {
      return 'Cannot reach the server. Check the URL and your connection.';
    }
    if (text.contains('TimeoutException')) {
      return 'The server took too long to answer.';
    }
    return text.replaceFirst('Exception: ', '');
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final hasPlaylist = Repository.I.hasPlaylist;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // The activation overlay blocks every action until it completes.
        if (_busy) return;
        if (!BackGuard.allow()) return;
        if (_formVisible) {
          _cancelForm();
          return;
        }
        Navigator.of(context).pop();
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            const AppBackdrop(),
            SafeArea(
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildHeader(hasPlaylist),
                        const SizedBox(height: 14),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: FadeSlideIn(
                                  key: ValueKey(
                                    _formVisible ? 'setup-form' : 'setup-grid',
                                  ),
                                  child: _formVisible
                                      ? _buildForm(hasPlaylist)
                                      : _buildGrid(),
                                ),
                              ),
                              const SizedBox(width: 16),
                              _buildSidePanel(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_busy)
                    _activation
                        ? _ActivationOverlay(status: _status)
                        : _buildBusyOverlay(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(bool hasPlaylist) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: kRed,
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(
            Icons.play_arrow_rounded,
            color: Colors.white,
            size: 26,
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'Playlist',
          style: TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w900,
          ),
        ),
        const Spacer(),
        if (_license != null) ...<Widget>[
          _LicenseChip(snapshot: _license!),
          const SizedBox(width: 12),
        ],
        if (hasPlaylist && _formVisible)
          _HeaderButton(
            label: 'Back',
            icon: Icons.arrow_back,
            onTap: _cancelForm,
          ),
        if (hasPlaylist)
          _HeaderButton(
            label: 'Home',
            icon: Icons.home_outlined,
            onTap: () => Navigator.pushNamedAndRemoveUntil(
              context,
              '/home',
              (_) => false,
            ),
          ),
      ],
    );
  }

  Widget _buildGrid() {
    final playlists = Repository.I.playlists;
    return GridView.builder(
      padding: const EdgeInsets.only(right: 4, bottom: 8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        // Three rows of three cards fit a 1080p TV screen. Scrolling then
        // brings the next row in from the bottom as the top row moves up.
        childAspectRatio: 1.75,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: playlists.length + 1,
      itemBuilder: (context, index) {
        if (index == playlists.length) {
          return _AddTile(
            autofocus: playlists.isEmpty,
            onTap: () => _showForm(),
          );
        }
        final playlist = playlists[index];
        return _PlaylistTile(
          playlist: playlist,
          active: Repository.I.config?.id == playlist.id,
          autofocus: index == 0,
          onTap: () => _playlistActions(playlist),
        );
      },
    );
  }

  Widget _buildForm(bool hasPlaylist) {
    return SingleChildScrollView(
      controller: _formScroll,
      padding: const EdgeInsets.only(right: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _editing ? 'Edit Playlist' : 'Add Playlist',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Xtream account, M3U link or MAG portal',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 14),
          if (_editing)
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: kAccent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: kAccent.withValues(alpha: 0.55)),
                ),
                child: Text(
                  switch (_mode) {
                    'xtream' => 'Xtream account',
                    'stalker' => 'MAG portal',
                    _ => 'M3U link',
                  },
                  style: const TextStyle(
                    color: kAccent,
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            )
          else
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _ModeButton(
                  label: 'M3U Link',
                  selected: !_xtreamMode && !_stalkerMode,
                  autofocus: true,
                  onTap: () => setState(() => _mode = 'm3u'),
                  onDownIntoForm: () =>
                      FocusScope.of(context).requestFocus(_nameFocus),
                ),
                _ModeButton(
                  label: 'Xtream Account',
                  selected: _xtreamMode,
                  onTap: () => setState(() => _mode = 'xtream'),
                  onDownIntoForm: () =>
                      FocusScope.of(context).requestFocus(_nameFocus),
                ),
                _ModeButton(
                  label: 'MAG Portal',
                  selected: _stalkerMode,
                  onTap: () => setState(() => _mode = 'stalker'),
                  onDownIntoForm: () =>
                      FocusScope.of(context).requestFocus(_nameFocus),
                ),
              ],
            ),
          const SizedBox(height: 14),
          _field(
            _nameCtrl,
            'Name (optional)',
            'My provider',
            focusNode: _nameFocus,
            next: _stalkerMode
                ? _serverFocus
                : (_xtreamMode ? _serverFocus : _m3uFocus),
          ),
          const SizedBox(height: 10),
          if (_stalkerMode) ...[
            _field(
              _serverCtrl,
              'Portal URL',
              'http://example.com:8080/c/',
              focusNode: _serverFocus,
              next: _macFocus,
            ),
            const SizedBox(height: 10),
            _field(
              _macCtrl,
              'MAC address',
              '00:1A:79:12:34:56',
              focusNode: _macFocus,
            ),
            const SizedBox(height: 8),
            const Text(
              'Use the MAG address registered with the portal. '
              'The /c/ path is added automatically.',
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w900,
              ),
            ),
          ] else if (_xtreamMode) ...[
            _field(
              _serverCtrl,
              'Server URL',
              'http://example.com:8080',
              focusNode: _serverFocus,
              next: _userFocus,
            ),
            const SizedBox(height: 10),
            _field(
              _userCtrl,
              'Username',
              '',
              focusNode: _userFocus,
              next: _passFocus,
            ),
            const SizedBox(height: 10),
            _field(
              _passCtrl,
              'Password',
              '',
              obscure: true,
              focusNode: _passFocus,
            ),
          ] else ...[
            _field(
              _urlCtrl,
              'M3U link',
              'http://example.com/get.php?username=...&password=...',
              focusNode: _m3uFocus,
            ),
            const SizedBox(height: 8),
            const Text(
              'Tip: an Xtream get.php link is detected automatically.',
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: kRed, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              _PrimaryButton(
                label: 'Enregistrer',
                focusNode: _saveFocus,
                onTap: _start,
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    _activeFieldNodes.last.requestFocus();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
              ),
              if (hasPlaylist) ...[
                const SizedBox(width: 10),
                _SecondaryButton(label: 'Cancel', onTap: _cancelForm),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSidePanel() {
    final address = WebAdmin.I.address;
    final current = Repository.I.config;
    return Container(
      width: 300,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      decoration: BoxDecoration(
        color: kPanel.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (address.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
              ),
              child: QrImageView(
                data: address,
                size: 96,
                backgroundColor: Colors.white,
                padding: EdgeInsets.zero,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: Colors.black,
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: Colors.black,
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Scan QR to add or manage playlists',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: kAccent,
                fontSize: 13,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 6),
            SelectableText(
              address,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
            const SizedBox(height: 8),
            FutureBuilder<DeviceIdentity>(
              future: _identityFuture,
              builder: (context, snapshot) {
                final id = snapshot.data ?? const DeviceIdentity();
                final fingerprint = LicenseService.I.candidates(id);
                final mac = fingerprint.isEmpty ? '' : fingerprint.first;
                final key = LicenseService.I.deviceKey(id) ?? '';
                if (mac.isEmpty && key.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(height: 1, color: Colors.white12),
                    const SizedBox(height: 8),
                    if (mac.isNotEmpty) _IdentityLine(label: 'MAC', value: mac),
                    if (key.isNotEmpty)
                      _IdentityLine(label: 'Device Key', value: key),
                  ],
                );
              },
            ),
            const SizedBox(height: 4),
            const Text(
              'Streamplayer doesn\'t sell playlists or subscriptions. '
              'Streamplayer is a general media player and it doesn\'t include '
              'any content or playlists.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white70,
                fontSize: 11,
                height: 1.35,
                fontWeight: FontWeight.w800,
              ),
            ),
          ] else
            const Text(
              'Web manager unavailable.\nCheck the network connection.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 12),
            ),
          const SizedBox(height: 12),
          Container(height: 1, color: Colors.white12),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text(
                'Current playlist',
                style: TextStyle(color: Colors.white, fontSize: 11),
              ),
              const Spacer(),
              if (current != null)
                Text(
                  current.type.toUpperCase(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    letterSpacing: 1,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              current == null
                  ? 'None'
                  : (current.name.isEmpty ? current.url : current.name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              current == null
                  ? 'Add a playlist to start'
                  : current.expiry.isEmpty
                  ? 'Expiry unknown'
                  : 'Expires ${current.expiry}',
              style: TextStyle(
                color: current?.expiry.isNotEmpty == true
                    ? kAccent
                    : Colors.white,
                fontSize: 12,
              ),
            ),
          ),
          const Spacer(),
          const Text(
            'Streamplayer v$kAppVersion',
            style: TextStyle(color: Colors.white24, fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget _buildBusyOverlay() {
    return Positioned.fill(
      child: Container(
        color: Colors.black54,
        child: Center(
          child: Container(
            width: 460,
            padding: const EdgeInsets.fromLTRB(26, 22, 26, 20),
            decoration: BoxDecoration(
              color: kPanel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _status.isEmpty ? 'Please wait...' : _status,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: _progress > 0 ? _progress : null,
                    minHeight: 8,
                    backgroundColor: Colors.white12,
                    valueColor: const AlwaysStoppedAnimation(kAccent),
                  ),
                ),
                if (_progress > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${(_progress * 100).toStringAsFixed(0)}%',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  // The last field finishes the entry with the keyboard action (Done / OK).
  // The framework would normally *unfocus* there, which leaves the TV remote
  // without a field to travel from and the next DOWN lands on the first widget
  // in the tree (the header Back button). Instead we keep the focus on the
  // field and close the soft keyboard ourselves, so the remote can simply
  // press DOWN to move on to the "Enregistrer" button.
  void _finalizeField(FocusNode? next) {
    if (next != null) {
      next.requestFocus();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SystemChannels.textInput.invokeMethod('TextInput.hide');
    });
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String hint, {
    bool obscure = false,
    required FocusNode focusNode,
    FocusNode? next,
  }) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      textInputAction: next == null
          ? TextInputAction.done
          : TextInputAction.next,
      onEditingComplete: () => _finalizeField(next),
      onSubmitted: next == null ? null : (_) => next.requestFocus(),
      obscureText: obscure,
      style: const TextStyle(color: Colors.white, fontSize: 15),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: Colors.white, fontSize: 13),
        hintStyle: const TextStyle(color: Colors.white24, fontSize: 13),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 13,
        ),
        filled: true,
        fillColor: const Color(0xFF151329),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: kAccent),
        ),
      ),
    );
  }
}

class _PlaylistTile extends StatefulWidget {
  final PlaylistConfig playlist;
  final bool active;
  final bool autofocus;
  final VoidCallback onTap;

  const _PlaylistTile({
    required this.playlist,
    required this.active,
    required this.onTap,
    this.autofocus = false,
  });

  @override
  State<_PlaylistTile> createState() => _PlaylistTileState();
}

class _PlaylistTileState extends State<_PlaylistTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.playlist;
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: _focused ? const Color(0xFF2A1F3D) : const Color(0xFF141327),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: widget.active
                  ? kAccent
                  : (_focused ? Colors.white : Colors.white10),
              width: widget.active || _focused ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                p.name.isEmpty ? p.url : p.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                p.type == 'xtream'
                    ? 'XTREAM · ${p.username}'
                    : (p.type == 'stalker' || p.type == 'mag')
                    ? 'MAG · ${p.mac}'
                    : 'M3U',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (p.type == 'm3u') ...[
                const SizedBox(height: 4),
                _ImportBadge(id: p.id),
              ],
              const Spacer(),
              Row(
                children: [
                  if (widget.active)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: kAccent,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: const Text(
                        'ACTIVE',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                  const Spacer(),
                  if (p.expiry.isNotEmpty)
                    Text(
                      p.expiry,
                      style: const TextStyle(color: Colors.white, fontSize: 11),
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

class _ImportBadge extends StatefulWidget {
  final String id;
  const _ImportBadge({required this.id});

  @override
  State<_ImportBadge> createState() => _ImportBadgeState();
}

class _ImportBadgeState extends State<_ImportBadge> {
  bool? _ready;
  int _count = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ready = await Repository.I.isM3uImported(widget.id);
    final count = await Repository.I.m3uCount(widget.id);
    if (!mounted) return;
    setState(() {
      _ready = ready;
      _count = count;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ready = _ready;
    final text = ready == null
        ? 'CHECKING...'
        : ready
        ? (_count > 0 ? 'READY · $_count items' : 'READY')
        : 'NOT DOWNLOADED';
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: ready == null
            ? Colors.white24
            : ready
            ? const Color(0xFF8EF0A8)
            : const Color(0xFFFFB74D),
        fontSize: 10,
        letterSpacing: 0.3,
      ),
    );
  }
}

class _AddTile extends StatefulWidget {
  final bool autofocus;
  final VoidCallback onTap;

  const _AddTile({required this.onTap, this.autofocus = false});

  @override
  State<_AddTile> createState() => _AddTileState();
}

class _AddTileState extends State<_AddTile> {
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
          decoration: BoxDecoration(
            color: _focused ? const Color(0xFF2A1F3D) : Colors.white10,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: _focused ? Colors.white : Colors.white24,
              width: _focused ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(17),
                ),
                child: const Icon(Icons.add, color: Colors.white, size: 24),
              ),
              const SizedBox(height: 8),
              const Text(
                'Add Playlist',
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeButton extends StatefulWidget {
  final String label;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;
  final VoidCallback? onDownIntoForm;

  const _ModeButton({
    required this.label,
    required this.selected,
    required this.onTap,
    this.autofocus = false,
    this.onDownIntoForm,
  });

  @override
  State<_ModeButton> createState() => _ModeButtonState();
}

class _ModeButtonState extends State<_ModeButton> {
  bool _focused = false;
  bool _autofocusUsed = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      // Only claim focus when the form first opens. Rebuilding after a mode
      // change must not pull the cursor back to the first button.
      autofocus: widget.autofocus && !_autofocusUsed,
      onFocusChange: (focused) {
        if (focused) _autofocusUsed = true;
        setState(() => _focused = focused);
        // On Android TV the remote is the only input. Moving the cursor onto
        // a mode should switch the form immediately instead of requiring an
        // extra OK press; OK / touch still call onTap as before.
        if (focused) widget.onTap();
      },
      onActivate: widget.onTap,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            // Down from a mode selector must drop into the first text field of
            // that mode, never wander around the rest of the form.
            widget.onDownIntoForm?.call();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      underline: true,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: widget.selected ? kPurple : const Color(0xFF151329),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _focused
                  ? Colors.white
                  : (widget.selected ? kPurple : Colors.white24),
              width: _focused ? 2 : 1,
            ),
          ),
          child: Text(
            widget.label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatefulWidget {
  final String label;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final FocusOnKeyEventCallback? onKeyEvent;

  const _PrimaryButton({
    required this.label,
    required this.onTap,
    this.focusNode,
    this.onKeyEvent,
  });

  @override
  State<_PrimaryButton> createState() => _PrimaryButtonState();
}

class _PrimaryButtonState extends State<_PrimaryButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      focusNode: widget.focusNode,
      onActivate: widget.onTap,
      onKeyEvent: widget.onKeyEvent,
      onFocusChange: (f) => setState(() => _focused = f),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          width: 170,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _focused ? const Color(0xFF8577F0) : kPurple,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _focused ? Colors.white : Colors.transparent,
              width: 2,
            ),
          ),
          child: Text(
            widget.label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ),
    );
  }
}

class _SecondaryButton extends StatefulWidget {
  final String label;
  final VoidCallback onTap;

  const _SecondaryButton({required this.label, required this.onTap});

  @override
  State<_SecondaryButton> createState() => _SecondaryButtonState();
}

class _SecondaryButtonState extends State<_SecondaryButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      onActivate: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          width: 120,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _focused ? Colors.white12 : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white24),
          ),
          child: Text(
            widget.label,
            style: TextStyle(color: Colors.white, fontSize: 14),
          ),
        ),
      ),
    );
  }
}

/// Remaining licence days, shown in the playlist header.
class _IdentityLine extends StatelessWidget {
  final String label;
  final String value;

  const _IdentityLine({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(
            '$label : ',
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: kAccent,
                fontSize: 12,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          InkWell(
            onTap: () => Clipboard.setData(ClipboardData(text: value)),
            child: const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(Icons.copy, size: 14, color: kAccent),
            ),
          ),
        ],
      ),
    );
  }
}

class _LicenseChip extends StatelessWidget {
  final LicenseSnapshot snapshot;

  const _LicenseChip({required this.snapshot});

  @override
  Widget build(BuildContext context) {
    final expired = snapshot.active && (snapshot.daysLeft ?? 1) <= 0;
    final ok = snapshot.active && !expired;
    final color = ok ? kAccent : const Color(0xFFFFB4B4);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            ok ? Icons.verified_user_outlined : Icons.lock_outline,
            color: color,
            size: 16,
          ),
          const SizedBox(width: 6),
          Text(
            snapshot.label,
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderButton extends StatefulWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _HeaderButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  State<_HeaderButton> createState() => _HeaderButtonState();
}

class _HeaderButtonState extends State<_HeaderButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      onActivate: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      underline: true,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          margin: const EdgeInsets.only(left: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: _focused ? Colors.white12 : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 18, color: Colors.white),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(color: Colors.white, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small action sheet shown when a playlist is pressed on the TV / phone.
class _PlaylistActionsDialog extends StatelessWidget {
  final PlaylistConfig playlist;
  final bool active;

  const _PlaylistActionsDialog({required this.playlist, required this.active});

  @override
  Widget build(BuildContext context) {
    final title = playlist.name.isEmpty ? playlist.url : playlist.name;
    final subtitle = playlist.type == 'xtream'
        ? 'XTREAM · ${playlist.username}'
        : (playlist.type == 'stalker' || playlist.type == 'mag')
        ? 'MAG · ${playlist.mac}'
        : 'M3U';
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        width: 430,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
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
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                if (active)
                  Container(
                    margin: const EdgeInsets.only(left: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: kAccent,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: const Text(
                      'ACTIVE',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 11.5),
            ),
            const SizedBox(height: 14),
            _PlaylistActionRow(
              icon: Icons.play_arrow_rounded,
              label: S.of(context).t('setup.play'),
              autofocus: true,
              onTap: () => Navigator.of(context).pop('play'),
            ),
            const SizedBox(height: 7),
            _PlaylistActionRow(
              icon: Icons.edit_outlined,
              label: S.of(context).t('setup.modify'),
              onTap: () => Navigator.of(context).pop('edit'),
            ),
            if (playlist.type == 'xtream' ||
                playlist.type == 'stalker' ||
                playlist.type == 'mag') ...[
              const SizedBox(height: 7),
              _PlaylistActionRow(
                icon: Icons.checklist_rounded,
                label: S.of(context).t('setup.bouquets'),
                onTap: () => Navigator.of(context).pop('bouquets'),
              ),
            ],
            const SizedBox(height: 7),
            _PlaylistActionRow(
              icon: Icons.delete_outline_rounded,
              label: S.of(context).t('setup.delete'),
              danger: true,
              onTap: () => Navigator.of(context).pop('delete'),
            ),
            const SizedBox(height: 7),
            _PlaylistActionRow(
              icon: Icons.close_rounded,
              label: S.of(context).t('setup.cancel'),
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistActionRow extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool danger;
  final bool autofocus;
  final VoidCallback onTap;

  const _PlaylistActionRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
    this.autofocus = false,
  });

  @override
  State<_PlaylistActionRow> createState() => _PlaylistActionRowState();
}

class _PlaylistActionRowState extends State<_PlaylistActionRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final accent = widget.danger ? kRed : kAccent;
    return TvFocus(
      autofocus: widget.autofocus,
      onActivate: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: _focused ? 0.18 : 0.06),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: _focused ? accent : Colors.transparent),
          ),
          child: Row(
            children: [
              Icon(
                widget.icon,
                size: 20,
                color: widget.danger ? kRed : (Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    color: widget.danger ? Colors.white : (Colors.white),
                    fontSize: 14.5,
                    fontWeight: _focused ? FontWeight.w900 : FontWeight.w900,
                  ),
                ),
              ),
              if (_focused)
                Icon(Icons.chevron_right_rounded, size: 18, color: accent),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeletePlaylistDialog extends StatelessWidget {
  final PlaylistConfig playlist;

  const _DeletePlaylistDialog({required this.playlist});

  @override
  Widget build(BuildContext context) {
    final title = playlist.name.isEmpty ? playlist.url : playlist.name;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        width: 430,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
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
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              S.of(context).t('setup.deleteTitle'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            const SizedBox(height: 4),
            Text(
              S.of(context).t('setup.deleteBody'),
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
            const SizedBox(height: 14),
            _PlaylistActionRow(
              icon: Icons.delete_forever_rounded,
              label: S.of(context).t('setup.delete'),
              danger: true,
              onTap: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: 7),
            _PlaylistActionRow(
              icon: Icons.close_rounded,
              label: S.of(context).t('setup.cancel'),
              autofocus: true,
              onTap: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      ),
    );
  }
}

/// Raised when a playlist cannot be activated; [message] is already localized.
class _PlaylistError implements Exception {
  final String message;

  const _PlaylistError(this.message);

  @override
  String toString() => message;
}

/// Full-screen wait shown while a playlist is checked and its channels are
/// refreshed. It mirrors the "En direct" wait screen (rotating logo + spinner).
class _ActivationOverlay extends StatefulWidget {
  final String status;

  const _ActivationOverlay({required this.status});

  @override
  State<_ActivationOverlay> createState() => _ActivationOverlayState();
}

class _ActivationOverlayState extends State<_ActivationOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      // Consumes every remote/keyboard event so focus cannot slip back to the
      // playlist cards hidden behind the wait screen.
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) => KeyEventResult.handled,
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            color: Colors.black.withValues(alpha: 0.86),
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
                    widget.status,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    S.of(context).t('setup.activationHint'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivationErrorDialog extends StatelessWidget {
  final String message;

  const _ActivationErrorDialog({required this.message});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        width: 460,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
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
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: kAccent,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    S.of(context).t('setup.checkTitle'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              message,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            _PlaylistActionRow(
              icon: Icons.check_rounded,
              label: S.of(context).t('setup.ok'),
              autofocus: true,
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
