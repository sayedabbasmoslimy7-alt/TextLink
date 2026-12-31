import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'link.dart';
import 'pairing.dart';

enum SessionRole { host, join }
enum SessionStatus { idle, waiting, connecting, connected, disconnected, error }

class SessionController {
  SessionController({required this.onStatus, required this.onIncomingText});
  final void Function(SessionStatus status, {String? message}) onStatus;
  final void Function(String text) onIncomingText;
  ServerSocket? _server;
  final PairingDiscovery _discovery = PairingDiscovery();
  final Set<Link> _pending = {};
  Link? _active;
  SecretKey? _key;
  String? code;
  String incomingText = '';
  List<String> addresses = const [];
  SessionRole? role;
  bool _disposed = false;

  bool get connected => _active?.authenticated == true;

  void _receiveText(String value) {
    incomingText = value;
    onIncomingText(value);
  }

  Future<void> host() async {
    await stop();
    role = SessionRole.host;
    code = generatePairingCode();
    _key = await derivePairingKey(code!);
    try {
      _server = await ServerSocket.bind(InternetAddress.anyIPv4, pairingTcpPort);
      _server!.listen(_accept, onError: (_) => _fail('خطا در راه‌اندازی میزبان'));
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4, includeLoopback: false,
      );
      addresses = [
        for (final network in interfaces)
          for (final address in network.addresses)
            if (!address.isLoopback && address.address != '0.0.0.0') address.address,
      ];
      await _discovery.startHost(tcpPort: pairingTcpPort, onJoinerFound: (_, __) {});
      onStatus(SessionStatus.waiting);
    } catch (error) {
      _fail('راه‌اندازی اتصال ناموفق بود: $error');
    }
  }

  void _accept(Socket socket) {
    final key = _key;
    if (key == null || _disposed) { socket.destroy(); return; }
    late Link candidate;
    candidate = Link(socket, key,
      onText: _receiveText,
      onAuthenticated: (link) {
        if (_disposed) return;
        final old = _active;
        _active = link;
        if (old != null && old != link) old.close();
        for (final other in _pending.toList()) {
          if (other != link) other.close();
        }
        _pending.clear();
        onStatus(SessionStatus.connected);
      },
      onClosed: (link) {
        _pending.remove(link);
        if (_active == link) {
          _active = null;
          if (!_disposed) onStatus(SessionStatus.disconnected);
        }
      },
    );
    _pending.add(candidate);
  }

  Future<void> joinWithCode(String input) async {
    await _closeCurrent();
    role = SessionRole.join;
    onStatus(SessionStatus.connecting);
    try {
      final key = await derivePairingKey(input);
      final hosts = await _discovery.findHosts();
      if (hosts.isEmpty) {
        _fail('میزبان پیدا نشد؛ هر دو دستگاه باید به یک Hotspot یا شبکه وصل باشند.');
        return;
      }
      Object? lastError;
      for (final host in hosts) {
        try {
          final socket = await Socket.connect(host, pairingTcpPort, timeout: const Duration(seconds: 3));
          _key = key;
          _attachJoiner(socket, key);
          return;
        } catch (error) { lastError = error; }
      }
      _fail('اتصال به میزبان ناموفق بود: $lastError');
    } on FormatException catch (error) {
      _fail(error.message);
    } catch (error) {
      _fail('اتصال برقرار نشد: $error');
    }
  }

  Future<void> joinWithQr(String raw) async {
    await _closeCurrent();
    role = SessionRole.join;
    onStatus(SessionStatus.connecting);
    try {
      final qr = PairingQr.parse(raw);
      final key = await derivePairingKey(qr.code);
      Object? lastError;
      for (final host in qr.hosts) {
        try {
          final socket = await Socket.connect(host, qr.port, timeout: const Duration(seconds: 3));
          _key = key;
          _attachJoiner(socket, key);
          return;
        } catch (error) { lastError = error; }
      }
      _fail('اتصال به میزبان ناموفق بود: $lastError');
    } catch (error) {
      _fail('QR معتبر نیست: $error');
    }
  }

  void _attachJoiner(Socket socket, SecretKey key) {
    _active?.close();
    _active = Link(socket, key,
      onText: onIncomingText,
      onAuthenticated: (_) { if (!_disposed) onStatus(SessionStatus.connected); },
      onClosed: (link) {
        if (_active == link) {
          _active = null;
          if (!_disposed) onStatus(SessionStatus.disconnected);
        }
      },
    );
    _active!.sendControl('ping');
  }

  void sendText(String text) => _active?.sendText(text);

  String? get qrPayload {
    if (code == null || addresses.isEmpty) return null;
    return encodePairingQr(hosts: addresses, port: pairingTcpPort, code: code!);
  }

  Future<void> _closeCurrent() async {
    _active?.close();
    _active = null;
    for (final link in _pending.toList()) { link.close(); }
    _pending.clear();
    await _server?.close();
    _server = null;
    await _discovery.stop();
  }

  Future<void> stop() async {
    await _closeCurrent();
    code = null;
    _key = null;
    role = null;
    if (!_disposed) onStatus(SessionStatus.idle);
  }

  void _fail(String message) {
    if (!_disposed) onStatus(SessionStatus.error, message: message);
  }

  Future<void> dispose() async {
    _disposed = true;
    await _closeCurrent();
  }
}
