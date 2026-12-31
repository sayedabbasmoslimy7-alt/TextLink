import 'dart:io';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../session.dart';
import 'chat.dart';
import 'scan.dart';

class StartPage extends StatefulWidget {
  const StartPage({super.key});
  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  late final SessionController session;
  final codeController = TextEditingController();
  SessionStatus status = SessionStatus.idle;
  String? error;
  bool busy = false;
  bool chatOpened = false;

  @override
  void initState() {
    super.initState();
    session = SessionController(
      onStatus: (value, {message}) {
        if (!mounted) return;
        setState(() { status = value; error = message; });
      },
      onIncomingText: (value) {},
    );
  }

  @override
  void dispose() {
    codeController.dispose();
    session.dispose();
    super.dispose();
  }

  Future<void> _host() async {
    setState(() { busy = true; error = null; });
    await session.host();
    if (mounted) setState(() => busy = false);
  }

  Future<void> _join() async {
    setState(() { busy = true; error = null; });
    await session.joinWithCode(codeController.text);
    if (mounted) setState(() => busy = false);
  }

  Future<void> _scan() async {
    final raw = await Navigator.push<String>(
      context, MaterialPageRoute(builder: (_) => const ScanPage()),
    );
    if (raw == null || !mounted) return;
    setState(() { busy = true; error = null; });
    await session.joinWithQr(raw);
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (status == SessionStatus.connected) {
      return ChatPage(session: session, onDisconnect: () async {
        await session.stop();
        if (mounted) setState(() { chatOpened = false; });
      });
    }
    final isHost = session.role == SessionRole.host;
    return Scaffold(
      appBar: AppBar(title: const Text('TextLink'), centerTitle: true),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const SizedBox(height: 24),
                const Icon(Icons.devices_rounded, size: 64),
                const SizedBox(height: 12),
                const Text('اتصال مستقیم دو دستگاه',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text('بدون اینترنت؛ از طریق Hotspot یا شبکه محلی',
                  textAlign: TextAlign.center),
                const SizedBox(height: 32),
                if (status == SessionStatus.waiting) ...[
                  const Text('کد را در دستگاه دوم وارد کنید یا QR را اسکن کنید.',
                    textAlign: TextAlign.center),
                  const SizedBox(height: 18),
                  if (session.qrPayload != null)
                    Center(child: QrImageView(
                      data: session.qrPayload!, size: 230,
                      backgroundColor: Colors.white)),
                  const SizedBox(height: 12),
                  SelectableText(session.code ?? '',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 24, letterSpacing: 3,
                      fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text(session.addresses.join('   •   '),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 18),
                  OutlinedButton.icon(
                    onPressed: () async => session.stop(),
                    icon: const Icon(Icons.close), label: const Text('لغو انتظار')),
                ] else if (status == SessionStatus.connecting) ...[
                  const Center(child: CircularProgressIndicator()),
                  const SizedBox(height: 12),
                  const Text('در حال پیدا کردن دستگاه و اتصال امن…',
                    textAlign: TextAlign.center),
                ] else ...[
                  FilledButton.icon(
                    onPressed: busy ? null : _host,
                    icon: const Icon(Icons.add_link),
                    label: const Text('ساخت اتصال'),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: codeController,
                    textCapitalization: TextCapitalization.characters,
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(
                      labelText: 'کد ۱۶ کاراکتری اتصال',
                      hintText: 'XXXX-XXXX-XXXX-XXXX',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: busy ? null : _join,
                    icon: const Icon(Icons.login),
                    label: const Text('پیوستن با کد'),
                  ),
                  if (Platform.isAndroid) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: busy ? null : _scan,
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('اسکن QR'),
                    ),
                  ],
                ],
                if (error != null) ...[
                  const SizedBox(height: 18),
                  Text(error!, textAlign: TextAlign.center,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
                if (busy) const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Center(child: CircularProgressIndicator())),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
