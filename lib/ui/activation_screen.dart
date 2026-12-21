import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../data/license_service.dart';
import '../theme.dart';
import 'app_backdrop.dart';
import 'tv_focus.dart';

/// WhatsApp contact of the application owner. The activation screen shows it as
/// a QR code so the customer can reach the owner from a phone.
const String kOwnerWhatsAppUrl = 'https://wa.me/212670965351';
const String kOwnerWhatsAppNumber = '+212 670 965 351';

/// Shown when the device is not authorised in Supabase.
///
/// The customer scans the QR code to contact the owner, and the device
/// identifier stays visible so it can be sent along with the request.
/// The whole screen uses the same backdrop, red gradient card and accent
/// colours as the Home screen.
class ActivationScreen extends StatelessWidget {
  final DeviceIdentity identity;
  final List<String> candidates;
  final String? error;
  final Future<void> Function() onRetry;

  const ActivationScreen({
    super.key,
    required this.identity,
    required this.candidates,
    required this.onRetry,
    this.error,
  });

  @override
  Widget build(BuildContext context) {
    final deviceLabel = [
      if (identity.manufacturer.isNotEmpty) identity.manufacturer,
      if (identity.model.isNotEmpty) identity.model,
    ].join(' ');

    return Scaffold(
      backgroundColor: kBg,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const AppBackdrop(),
          SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 820;
                    final card = Container(
                      padding: const EdgeInsets.all(26),
                      decoration: BoxDecoration(
                        gradient: kTileGradient,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.22),
                        ),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(
                            color: Colors.black38,
                            blurRadius: 24,
                            offset: Offset(0, 10),
                          ),
                        ],
                      ),
                      child: wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: <Widget>[
                                Expanded(
                                  child: _buildInfo(context, deviceLabel),
                                ),
                                const SizedBox(width: 30),
                                _buildQrCode(),
                              ],
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                _buildInfo(context, deviceLabel),
                                const SizedBox(height: 22),
                                _buildQrCode(),
                              ],
                            ),
                    );

                    // The content is scaled down instead of overflowing on
                    // small TV / phone screens; there is nothing to scroll
                    // with a remote.
                    return FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: wide ? 980 : constraints.maxWidth,
                        child: card,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfo(BuildContext context, String deviceLabel) {
    final deviceKey = LicenseService.I.deviceKey(identity);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Image.asset(
                'assets/branding/streamplayer_logo.png',
                width: 46,
                height: 46,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.high,
              ),
              const SizedBox(width: 12),
              const Text(
                'Stream',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -1.2,
                ),
              ),
              const Text(
                'player',
                style: TextStyle(
                  color: Color(0xFF59E0FF),
                  fontSize: 32,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -1.2,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: kAccent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Text(
            'ACTIVATION REQUISE',
            style: TextStyle(
              color: Color(0xFF2A0A10),
              fontSize: 13,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Cette application n’est pas gratuite.',
          style: TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Scannez le QR code affiché à l’écran avec votre téléphone pour '
          'contacter le propriétaire de l’application et activer votre boîtier.',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            height: 1.4,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 18),
        Text(
          deviceLabel.isEmpty
              ? 'Identifiant du boîtier :'
              : 'Boîtier : $deviceLabel',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 14,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 8),
        if (candidates.isEmpty)
          const Text(
            'Aucun identifiant détecté. Vérifiez la connexion réseau du boîtier.',
            style: TextStyle(
              color: kAccent,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          )
        else
          // Only the derived MAC is shown. It is the identifier that changes
          // after a factory reset, so a wiped box cannot reuse an old
          // activation. Real MACs stay in [candidates] as server-side
          // fallbacks for devices licensed before this rule existed.
          _FingerprintTile(
            value: candidates.first,
            label: 'Identifiant du boîtier (change après formatage)',
          ),
        if (deviceKey != null) _DeviceKeyRow(value: deviceKey),
        if (error != null) ...<Widget>[
          const SizedBox(height: 10),
          Text(
            error!,
            style: const TextStyle(
              color: Color(0xFFFFC9C9),
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
        const SizedBox(height: 18),
        _RetryButton(onTap: onRetry),
      ],
    );
  }

  Widget _buildQrCode() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: kAccent, width: 3),
          ),
          child: QrImageView(
            data: kOwnerWhatsAppUrl,
            size: 190,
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
          'WhatsApp',
          style: TextStyle(
            color: kAccent,
            fontSize: 14,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 2),
        SelectableText(
          kOwnerWhatsAppNumber,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    );
  }
}

/// Purple button, identical to the primary buttons of the playlist screen.
class _RetryButton extends StatefulWidget {
  final Future<void> Function() onTap;

  const _RetryButton({required this.onTap});

  @override
  State<_RetryButton> createState() => _RetryButtonState();
}

class _RetryButtonState extends State<_RetryButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      onActivate: () => widget.onTap(),
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: GestureDetector(
        onTap: () => widget.onTap(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          height: 50,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _focused ? const Color(0xFF8577F0) : kPurple,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _focused ? Colors.white : Colors.transparent,
              width: 2,
            ),
          ),
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.refresh, color: Colors.white, size: 20),
                SizedBox(width: 8),
                Text(
                  'Vérifier l’activation',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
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

/// Short numeric key the administrator types on the web panel together with
/// the MAC to push a playlist remotely.
class _DeviceKeyRow extends StatelessWidget {
  final String value;

  const _DeviceKeyRow({required this.value});

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            'Clé appareil : ',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.8),
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          SelectableText(
            value,
            style: const TextStyle(
              color: kAccent,
              fontSize: 16,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w900,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Copier la clé',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.copy, color: kAccent, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: value));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Clé appareil copiée')),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _FingerprintTile extends StatelessWidget {
  final String value;
  final String label;

  const _FingerprintTile({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kAccent.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.8),
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Expanded(
                child: SelectableText(
                  value,
                  style: const TextStyle(
                    color: kAccent,
                    fontSize: 18,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Copier',
                icon: const Icon(Icons.copy, color: kAccent, size: 22),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: value));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Identifiant copié')),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
