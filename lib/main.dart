import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() => runApp(const App());

const blue = Color(0xFF0381FE);

ThemeData theme(Brightness b) {
  final dark = b == Brightness.dark;
  return ThemeData(
    brightness: b,
    colorScheme: ColorScheme.fromSeed(seedColor: blue, brightness: b)
        .copyWith(primary: blue, surface: dark ? const Color(0xFF1C1C1E) : Colors.white),
    scaffoldBackgroundColor: dark ? Colors.black : const Color(0xFFF2F2F5),
  );
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme(Brightness.light),
        darkTheme: theme(Brightness.dark),
        builder: (_, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
        home: const Home(),
      );
}

TextDirection dirOf(String s) =>
    RegExp(r'^[^A-Za-z\u0600-\u06FF]*[A-Za-z]').hasMatch(s) ? TextDirection.ltr : TextDirection.rtl;

/// اتصال رمزنگاری‌شده: هر خط یک متن کامل با AES-GCM است.
class Link {
  Link(this.socket, this.key, {required this.onText, required this.onUp, required this.onDown}) {
    socket.done.catchError((_) {});
    _sub = socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(const Duration(seconds: 10))
        .asyncMap(_open)
        .listen((text) {
      if (!up) {
        up = true;
        onUp(this);
      }
      onText(text);
    }, onError: (_) => close(), onDone: close, cancelOnError: true);
  }

  static final algo = AesGcm.with256bits();
  final Socket socket;
  final SecretKey key;
  final void Function(String) onText;
  final void Function(Link) onUp, onDown;
  late final StreamSubscription _sub;
  Future<void> _queue = Future.value();
  bool up = false, closed = false;

  Future<String> _open(String line) async {
    final box = SecretBox.fromConcatenation(base64Decode(line), nonceLength: 12, macLength: 16);
    return utf8.decode(await algo.decrypt(box, secretKey: key));
  }

  void send(String text) {
    _queue = _queue.then((_) async {
      if (closed) return;
      final box = await algo.encrypt(utf8.encode(text), secretKey: key);
      if (!closed) socket.writeln(base64Encode(box.concatenation()));
    }).catchError((_) => close());
  }

  void close() {
    if (closed) return;
    closed = true;
    _sub.cancel();
    socket.destroy();
    onDown(this);
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final out = TextEditingController();
  String incoming = '', lastSent = '';
  Link? link;
  ServerSocket? server;
  String? qr, error;
  bool busy = false;
  Timer? beat;

  @override
  void initState() {
    super.initState();
    out.addListener(() {
      if (out.text == lastSent) return;
      lastSent = out.text;
      link?.send(lastSent);
      setState(() {});
    });
    // ضربان: قطع شدن Hotspot را تشخیص می‌دهد
    beat = Timer.periodic(const Duration(seconds: 3), (_) => link?.send(out.text));
    if (Platform.isWindows) startServer();
  }

  @override
  void dispose() {
    beat?.cancel();
    link?.close();
    server?.close();
    out.dispose();
    super.dispose();
  }

  Link makeLink(Socket s, SecretKey key) => Link(s, key,
      onText: (t) {
        if (mounted) setState(() => incoming = t);
      },
      onUp: (l) {
        if (!mounted) return;
        if (link != l) link?.close();
        setState(() => link = l);
        l.send(out.text);
      },
      onDown: (l) {
        if (mounted && link == l) setState(() => link = null);
      });

  Future<void> startServer() async {
    final bytes = List<int>.generate(32, (_) => Random.secure().nextInt(256));
    final key = SecretKey(bytes);
    server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    server!.listen((s) => makeLink(s, key));
    final nets = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final ips = [for (final n in nets) for (final a in n.addresses) a.address];
    if (mounted) {
      setState(() => qr = jsonEncode({'h': ips, 'p': server!.port, 'k': base64Encode(bytes)}));
    }
  }

  Future<void> scan() async {
    final raw = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const Scan()));
    if (raw == null || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = jsonDecode(raw);
      final key = SecretKey(base64Decode(data['k']));
      for (final host in data['h']) {
        try {
          final s = await Socket.connect(host, data['p'], timeout: const Duration(seconds: 3));
          makeLink(s, key).send(out.text);
          return;
        } on SocketException {
          continue;
        }
      }
      error = 'اتصال برقرار نشد. کامپیوتر را به Hotspot گوشی وصل کنید و دوباره اسکن کنید.';
    } catch (_) {
      error = 'این QR مربوط به برنامه نیست. QR صفحه‌ی کامپیوتر را اسکن کنید.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget card(Widget child) => Material(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(26),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      );

  Widget inbox() => card(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: SingleChildScrollView(
            child: SelectableText(
              incoming.isEmpty ? 'متن دریافتی اینجا دیده می‌شود' : incoming,
              textDirection: dirOf(incoming),
              style: const TextStyle(fontSize: 17),
            ),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton.icon(
            onPressed: incoming.isEmpty ? null : () => Clipboard.setData(ClipboardData(text: incoming)),
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('کپی'),
          ),
        ),
      ]));

  Widget field({int? lines, bool fill = false}) => TextField(
        controller: out,
        textDirection: dirOf(out.text),
        minLines: fill ? null : 1,
        maxLines: lines,
        expands: fill,
        textAlignVertical: TextAlignVertical.top,
        style: const TextStyle(fontSize: 17),
        decoration: const InputDecoration.collapsed(hintText: 'اینجا بنویسید'),
      );

  void enlarge() => Navigator.push(
        context,
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('نوشتن')),
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                // برای به‌روز ماندن جهت متن
                child: ValueListenableBuilder(
                    valueListenable: out, builder: (_, __, ___) => field(fill: true)),
              ),
            ),
          ),
        ),
      );

  /// کادر پایین گوشی: تا ۵ خط بزرگ می‌شود، بعد دکمه‌ی بزرگنمایی.
  Widget composer() => card(LayoutBuilder(builder: (context, c) {
        final painter = TextPainter(
          text: TextSpan(text: out.text, style: const TextStyle(fontSize: 17)),
          textDirection: dirOf(out.text),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: c.maxWidth - 48);
        final long = painter.computeLineMetrics().length > 5;
        painter.dispose();
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: field(lines: 5)),
          SizedBox(
            width: 48,
            child: long
                ? IconButton(
                    tooltip: 'بزرگنمایی',
                    onPressed: enlarge,
                    icon: const Icon(Icons.open_in_full))
                : null,
          ),
        ]);
      }));

  @override
  Widget build(BuildContext context) {
    final connected = link != null;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final phone = Platform.isAndroid;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: EdgeInsets.symmetric(vertical: phone && !keyboard ? 40 : 4),
              child: Column(children: [
                Text('انتقال متن', style: TextStyle(fontSize: keyboard ? 20 : 34)),
                Text(connected ? 'متصل' : 'قطع', style: TextStyle(color: connected ? blue : Colors.grey)),
              ]),
            ),
            if (!connected)
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: Column(children: [
                      if (!phone) ...[
                        const Text('کامپیوتر را به Hotspot گوشی وصل کنید، سپس با گوشی اسکن کنید'),
                        const SizedBox(height: 16),
                        if (qr != null)
                          QrImageView(data: qr!, size: 280, backgroundColor: Colors.white),
                      ] else ...[
                        FilledButton.icon(
                          onPressed: busy ? null : scan,
                          icon: const Icon(Icons.qr_code_scanner),
                          label: Text(busy ? 'در حال اتصال…' : 'اسکن QR'),
                        ),
                        if (error != null)
                          Padding(padding: const EdgeInsets.all(16), child: Text(error!)),
                      ],
                    ]),
                  ),
                ),
              )
            else if (phone) ...[
              Expanded(child: inbox()),
              const SizedBox(height: 8),
              composer(),
            ] else
              Expanded(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: inbox()),
                  const SizedBox(width: 12),
                  Expanded(child: card(field(fill: true))),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

class Scan extends StatefulWidget {
  const Scan({super.key});
  @override
  State<Scan> createState() => _ScanState();
}

class _ScanState extends State<Scan> {
  bool done = false;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('اسکن QR')),
        body: MobileScanner(onDetect: (capture) {
          final value = capture.barcodes.firstOrNull?.rawValue;
          if (done || value == null) return;
          done = true;
          Navigator.pop(context, value);
        }),
      );
}
