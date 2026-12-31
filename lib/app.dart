import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'pairing.dart';
import 'session.dart';

const accent = Color(0xFF1677E8);

class TextLinkApp extends StatelessWidget {
  const TextLinkApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'TextLink',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: accent), useMaterial3: true),
    builder: (_, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
    home: const HomePage(),
  );
}

TextDirection _direction(String text) =>
    RegExp(r'^[^A-Za-z\u0600-\u06FF]*[A-Za-z]').hasMatch(text) ? TextDirection.ltr : TextDirection.rtl;

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _text = TextEditingController();
  final _received = ScrollController();
  final _code = TextEditingController();
  final _ip = TextEditingController();
  late final TextLinkSession _session;
  Timer? _refresh;
  List<DiscoveredHost> _hosts = [];
  String _inbox = '';
  String? _qr, _hostCode, _error, _lastCode, _lastQr;
  bool _host = false, _join = false, _connected = false, _busy = false;
  bool get _phone => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    _session = TextLinkSession(
      deviceName: Platform.localHostname,
      onText: (value) { if (mounted) setState(() => _inbox = value); },
      onLinkChanged: (value) { if (mounted) setState(() => _connected = value); },
      onApprovalRequest: _approval,
    );
    _text.addListener(() {
      if (_connected) _session.sendText(_text.text);
      if (mounted) setState(() {});
    });
  }

  Future<bool> _approval(String name, String number) async {
    if (!mounted) return false;
    return await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text('$name می‌خواهد وصل شود'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('فقط در صورت یکسان‌بودن عدد در هر دو دستگاه اجازه دهید.'),
          const SizedBox(height: 16),
          SelectableText(number, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold, letterSpacing: 5)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رد')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اجازه')),
        ],
      ),
    ) ?? false;
  }

  Future<void> _startHost() async {
    setState(() { _busy = true; _error = null; });
    try {
      await _session.startHost();
      if (!mounted) return;
      setState(() { _host = true; _join = false; _qr = _session.hostQr; _hostCode = _session.pairingCode; });
    } catch (e) { if (mounted) setState(() => _error = 'ساخت اتصال ناموفق بود: $e'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  void _openJoin() {
    setState(() { _join = true; _host = false; _error = null; });
    _scanHosts();
    _refresh?.cancel();
    _refresh = Timer.periodic(const Duration(seconds: 3), (_) => _scanHosts());
  }

  Future<void> _scanHosts() async {
    if (!_join || _busy) return;
    try {
      final result = await _session.discover();
      if (mounted && _join) setState(() => _hosts = result);
    } catch (_) {}
  }

  Future<void> _joinCode({String? qr}) async {
    setState(() { _busy = true; _error = null; });
    try {
      _lastCode = _code.text;
      _lastQr = qr;
      await _session.joinWithCode(
        _code.text,
        qr: qr,
        manualHost: _ip.text.trim().isEmpty ? null : _ip.text.trim(),
        initialText: _text.text,
      );
      if (mounted) setState(() => _join = false);
    } catch (e) { if (mounted) setState(() => _error = _friendly(e)); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _joinPermission(DiscoveredHost host) async {
    setState(() { _busy = true; _error = null; });
    try {
      await _session.requestPermission(host, initialText: _text.text);
      if (mounted) setState(() => _join = false);
    } catch (e) { if (mounted) setState(() => _error = _friendly(e)); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  String _friendly(Object error) {
    final s = error.toString();
    if (s.startsWith('FormatException: ')) return s.substring(17);
    if (s.contains('SocketException')) return 'اتصال برقرار نشد؛ شبکه و نشانی میزبان را بررسی کنید.';
    return s;
  }

  Future<void> _scanQr() async {
    final raw = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const ScanPage()));
    if (raw == null || !mounted) return;
    try {
      final data = parseQrData(raw);
      _code.text = data['c'] as String;
      await _joinCode(qr: raw);
    } catch (e) { setState(() => _error = _friendly(e)); }
  }

  Future<void> _leave() async {
    _refresh?.cancel();
    await _session.stopHost();
    if (!mounted) return;
    setState(() {
      _host = false; _join = false; _connected = false;
      _qr = null; _hostCode = null; _hosts = []; _error = null;
    });
  }

  Future<void> _retry() async {
    if (_host) { await _session.stopHost(); await _startHost(); }
    else if (_lastQr != null) { _code.text = _lastCode ?? ''; await _joinCode(qr: _lastQr); }
    else if (_lastCode != null) { _code.text = _lastCode!; await _joinCode(); }
    else { _openJoin(); }
  }

  Widget _panel(Widget child) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(22),
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );

  Widget _status() => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
    Icon(Icons.circle, size: 9, color: _connected ? Colors.green : Colors.grey),
    const SizedBox(width: 7), Text(_connected ? 'متصل' : 'قطع'),
  ]);

  Widget _start() => Center(child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 440),
    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Icon(Icons.sync_alt, size: 64, color: accent),
      const Text('TextLink', textAlign: TextAlign.center, style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text('انتقال زنده و رمزنگاری‌شده متن بین دو دستگاه', textAlign: TextAlign.center),
      const SizedBox(height: 28),
      FilledButton.icon(onPressed: _busy ? null : _startHost, icon: const Icon(Icons.qr_code_2), label: const Padding(padding: EdgeInsets.all(12), child: Text('ساخت اتصال'))),
      const SizedBox(height: 12),
      OutlinedButton.icon(onPressed: _busy ? null : _openJoin, icon: const Icon(Icons.link), label: const Padding(padding: EdgeInsets.all(12), child: Text('پیوستن'))),
      if (_error != null) Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
    ]),
  ));

  Widget _hostPage() => ListView(children: [
    Row(children: [
      IconButton(onPressed: _leave, icon: const Icon(Icons.arrow_back)),
      const Expanded(child: Text('ساخت اتصال', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold))),
      _status(),
    ]),
    _panel(Column(children: [
      const Text('QR را با دستگاه دیگر اسکن کنید.'),
      const SizedBox(height: 12),
      if (_qr != null) Container(color: Colors.white, padding: const EdgeInsets.all(10), child: QrImageView(data: _qr!, size: 220)),
      const SizedBox(height: 14),
      const Text('یا کد زیر را وارد کنید'),
      const SizedBox(height: 8),
      SelectableText(_hostCode == null ? '' : formatPairingCode(_hostCode!), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, letterSpacing: 2)),
      IconButton(onPressed: _hostCode == null ? null : () => Clipboard.setData(ClipboardData(text: formatPairingCode(_hostCode!))), icon: const Icon(Icons.copy)),
    ])),
    const SizedBox(height: 12),
    _panel(const Text('در انتظار اتصال؛ دو دستگاه باید به یک شبکه محلی متصل باشند.')),
  ]);

  Widget _joinPage() => ListView(children: [
    Row(children: [
      IconButton(onPressed: _leave, icon: const Icon(Icons.arrow_back)),
      const Expanded(child: Text('پیوستن', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold))),
      IconButton(onPressed: _scanHosts, icon: const Icon(Icons.refresh)),
    ]),
    _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('اتصال با QR یا کد'),
      if (_phone) OutlinedButton.icon(onPressed: _busy ? null : _scanQr, icon: const Icon(Icons.qr_code_scanner), label: const Text('اسکن QR')),
      TextField(controller: _code, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'کد ۱۶ کاراکتری', hintText: 'XXXX-XXXX-XXXX-XXXX')),
      const SizedBox(height: 8),
      TextField(controller: _ip, keyboardType: TextInputType.url, decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'IP (اختیاری)')),
      const SizedBox(height: 8),
      FilledButton(onPressed: _busy ? null : () => _joinCode(), child: Text(_busy ? 'در حال اتصال…' : 'اتصال با کد')),
    ])),
    const SizedBox(height: 12),
    _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('دستگاه‌های منتظر؛ بدون کد'),
      const Text('یک دستگاه را انتخاب کنید تا درخواست اجازه ارسال شود.'),
      if (_hosts.isEmpty) const Padding(padding: EdgeInsets.all(14), child: Text('در حال جست‌وجو…', textAlign: TextAlign.center)),
      for (final host in _hosts) ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const CircleAvatar(child: Icon(Icons.devices)),
        title: Text(host.name),
        subtitle: Text(host.address.address),
        trailing: const Icon(Icons.chevron_left),
        onTap: _busy ? null : () => _joinPermission(host),
      ),
    ])),
    if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red))),
  ]);

  Widget _inbox() => _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Expanded(child: SingleChildScrollView(child: SelectableText(
      _inbox.isEmpty ? 'متن دریافتی اینجا نمایش داده می‌شود' : _inbox,
      textDirection: _direction(_inbox),
      style: const TextStyle(fontSize: 17),
    ))),
    Align(alignment: AlignmentDirectional.centerEnd, child: TextButton.icon(
      onPressed: _inbox.isEmpty ? null : () => Clipboard.setData(ClipboardData(text: _inbox)),
      icon: const Icon(Icons.copy, size: 18), label: const Text('کپی'),
    )),
  ]));

  Widget _input({bool expands = false}) => TextField(
    controller: _text,
    textDirection: _direction(_text.text),
    minLines: expands ? null : 1,
    maxLines: expands ? null : 5,
    expands: expands,
    textAlignVertical: TextAlignVertical.top,
    style: const TextStyle(fontSize: 17),
    decoration: const InputDecoration.collapsed(hintText: 'اینجا بنویسید'),
  );

  void _enlarge() => Navigator.push(context, MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('نوشتن')),
      body: SafeArea(child: Padding(padding: const EdgeInsets.all(16), child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _text, builder: (_, __, ___) => _input(expands: true),
      ))),
    ),
  ));

  Widget _composer() => _panel(LayoutBuilder(builder: (context, c) {
    final painter = TextPainter(
      text: TextSpan(text: _text.text, style: const TextStyle(fontSize: 17)),
      textDirection: _direction(_text.text),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: c.maxWidth - 48);
    final large = painter.computeLineMetrics().length > 5;
    painter.dispose();
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: _input()),
      SizedBox(width: 44, child: large ? IconButton(onPressed: _enlarge, tooltip: 'بزرگ‌نمایی', icon: const Icon(Icons.open_in_full)) : null),
    ]);
  }));

  Widget _chat() {
    if (_phone) return Column(children: [
      const Text('TextLink', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
      _status(),
      const SizedBox(height: 8),
      Expanded(child: _inbox()),
      const SizedBox(height: 8),
      _composer(),
    ]);
    return Column(children: [
      Row(children: [
        const Expanded(child: Text('TextLink', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold))),
        _status(),
        TextButton(onPressed: _leave, child: const Text('قطع اتصال')),
      ]),
      const SizedBox(height: 8),
      Expanded(child: Row(children: [
        Expanded(child: _inbox()),
        const SizedBox(width: 12),
        Expanded(child: _panel(_input(expands: true))),
      ])),
    ]);
  }

  @override
  void dispose() {
    _refresh?.cancel();
    _text.dispose(); _code.dispose(); _ip.dispose(); _received.dispose();
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Padding(padding: const EdgeInsets.all(12), child:
      _connected ? _chat() : _host ? _hostPage() : _join ? _joinPage() : _start(),
    )),
    floatingActionButton: _connected && _phone ? FloatingActionButton.small(onPressed: _leave, child: const Icon(Icons.link_off)) : null,
  );
}

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}
class _ScanPageState extends State<ScanPage> {
  bool _done = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('اسکن QR')),
    body: MobileScanner(onDetect: (capture) {
      final value = capture.barcodes.firstOrNull?.rawValue;
      if (_done || value == null) return;
      _done = true;
      Navigator.pop(context, value);
    }),
  );
}
