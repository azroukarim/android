import 'dart:async';

import 'package:flutter/material.dart';

import '../data/license_service.dart';
import '../data/remote_playlist_service.dart';
import '../theme.dart';
import 'activation_screen.dart';

/// Blocks the player until Supabase confirms that this device is licensed.
/// The whole app is built only after a successful check (or during the 7-day
/// offline grace period following a successful check).
class LicenseGate extends StatefulWidget {
  final Widget Function() childBuilder;

  const LicenseGate({super.key, required this.childBuilder});

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  bool _checking = true;
  bool _activated = false;
  DeviceIdentity _identity = const DeviceIdentity();
  List<String> _candidates = const <String>[];
  String? _error;

  @override
  void initState() {
    super.initState();
    _verify();
  }

  Future<void> _verify() async {
    setState(() {
      _checking = true;
      _error = null;
    });

    DeviceIdentity identity;
    try {
      identity = await LicenseService.I.identity();
    } on Object {
      identity = const DeviceIdentity();
    }

    bool activated;
    try {
      final status = await LicenseService.I.checkOnline();
      activated = status.active;
      await LicenseService.I.cacheStatus(
        activated,
        expiresAt: status.expiresAt,
      );
    } on LicenseException catch (error) {
      activated = await LicenseService.I.isActivated();
      _error = error.toString();
    }

    if (!mounted) return;
    setState(() {
      _identity = identity;
      _candidates = LicenseService.I.candidates(identity);
      _activated = activated;
      _checking = false;
      if (!activated && _error == null) {
        _error =
            'Ce boîtier n’est pas encore autorisé, ou le serveur est injoignable.';
      }
    });
    if (activated) {
      // Fetch a playlist pushed from the web panel, then publish the servers
      // configured locally so device.html can display them.
      unawaited(() async {
        await RemotePlaylistService.I.sync();
        await RemotePlaylistService.I.report();
      }());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_activated) return widget.childBuilder();

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: _checking
          ? Scaffold(
              backgroundColor: kBg,
              body: DecoratedBox(
                decoration: kBackgroundDecoration(),
                child: const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      CircularProgressIndicator(color: kAccent),
                      SizedBox(height: 20),
                      Text(
                        'Vérification de la licence…',
                        style: TextStyle(color: kDim, fontSize: 18),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : ActivationScreen(
              identity: _identity,
              candidates: _candidates,
              error: _error,
              onRetry: _verify,
            ),
    );
  }
}
