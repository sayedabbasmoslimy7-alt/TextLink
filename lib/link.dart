import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';

typedef LinkText = void Function(String text);
typedef LinkState = void Function(Link link);

/// AES-GCM channel using newline-delimited encrypted JSON frames.
class Link {
  Link(this.socket, this.key, {required this.onText, required this.onAuthenticated, required this.onClosed}) {
    _subscription = socket.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter())
        .listen(_receive, onError: (_) => close(), onDone: close);
    _armTimeout();
    _heartbeat = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_authenticated && !closed) sendControl('ping');
    });
  }

  static final AesGcm _cipher = AesGcm.with256bits();
  final Socket socket;
  final SecretKey key;
  final LinkText onText;
  final LinkState onAuthenticated;
  final LinkState onClosed;
  late final StreamSubscription<String> _subscription;
  Timer? _heartbeat, _timeout;
  Future<void> _writeQueue = Future<void>.value();
  bool _authenticated = false, closed = false;
  bool get authenticated => _authenticated;

  void _armTimeout() {
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 10), close);
  }

  Future<void> _receive(String line) async {
    if (closed || line.isEmpty) return;
    try {
      final box = SecretBox.fromConcatenation(base64Decode(line), nonceLength: 12, macLength: 16);
      final clear = await _cipher.decrypt(box, secretKey: key);
      final message = jsonDecode(utf8.decode(clear));
      if (message is! Map<String, dynamic> || message['type'] is! String) {
        throw const FormatException('Invalid frame');
      }
      _armTimeout();
      if (!_authenticated) {
        _authenticated = true;
        onAuthenticated(this);
      }
      switch (message['type']) {
        case 'text':
          onText(message['value'] as String? ?? '');
          break;
        case 'ping':
          sendControl('pong');
          break;
        case 'pong':
          break;
        default:
          throw const FormatException('Unknown frame');
      }
    } catch (_) {
      close();
    }
  }

  void sendText(String text) => _send({'type': 'text', 'value': text});
  void sendControl(String type) => _send({'type': type});

  void _send(Map<String, Object?> value) {
    _writeQueue = _writeQueue.then((_) async {
      if (closed) return;
      final box = await _cipher.encrypt(utf8.encode(jsonEncode(value)), secretKey: key);
      if (!closed) socket.write(base64Encode(box.concatenation()) + '\n');
    }).catchError((_) => close());
  }

  void close() {
    if (closed) return;
    closed = true;
    _heartbeat?.cancel();
    _timeout?.cancel();
    _subscription.cancel();
    socket.destroy();
    onClosed(this);
  }
}
