import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'link.dart';
import 'pairing.dart';

class DiscoveredHost {
  const DiscoveredHost({
    required this.id,
    required this.name,
    required this.address,
    required this.port,
  });

  final String id;
  final String name;
  final InternetAddress address;
  final int port;
}

class TextLinkSession {
  TextLinkSession({
    required this.onText,
    required this.onLinkChanged,
    required this.onApprovalRequest,
    required this.deviceName,
  });

  final void Function(String) onText;
  final void Function(bool) onLinkChanged;
  final Future<bool> Function(String name, String verificationNumber) onApprovalRequest;
  final String deviceName;

  ServerSocket? _server;
  RawDatagramSocket? _discovery;
  Link? _active;
  String? pairingCode;
  String? hostQr;
  bool _permissionBusy = false;
  bool _permissionActive = false;
  bool _closed = false;
  String _hostId = '';

  bool get connected => _active != null && !_active!.closed;

  Future<void> startHost() async {
    await stopHost();
    _closed = false;
    pairingCode = createPairingCode();
    _hostId = randomId();
    _server = await ServerSocket.bind(InternetAddress.anyIPv4, tcpPort, shared: true);
    _server!.listen(_accept, onError: (_) {});
    _discovery = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      udpPort,
      reuseAddress: true,
      reusePort: true,
    );
    _discovery!.broadcastEnabled = true;
    _discovery!.listen((event) {
      if (event != RawSocketEvent.read || _permissionActive) return;
      final datagram = _discovery!.receive();
      if (datagram == null) return;
      final request = utf8.decode(datagram.data, allowMalformed: true);
      if (request != 'TEXTLINK2?') return;
      final answer = jsonEncode({
        'id': _hostId,
        'name': deviceName,
        'port': tcpPort,
      });
      _discovery!.send(utf8.encode(answer), datagram.address, datagram.port);
    });
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final addresses = <String>{};
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        addresses.add(address.address);
      }
    }
    hostQr = jsonEncode(createQrData(addresses.toList(), pairingCode!));
  }

  Future<void> _accept(Socket socket) async {
    final lines = SocketLines(socket);
    try {
      final first = await lines.next().timeout(const Duration(seconds: 8));
      if (first == null || _closed) {
        socket.destroy();
        return;
      }
      final message = jsonDecode(first) as Map<String, dynamic>;
      if (message['type'] == 'code') {
        await _acceptCode(socket, lines, message);
      } else if (message['type'] == 'permission') {
        await _acceptPermission(socket, lines, message);
      } else {
        socket.destroy();
      }
    } catch (_) {
      await lines.cancel();
      socket.destroy();
    }
  }

  Future<void> _acceptCode(
    Socket socket,
    SocketLines lines,
    Map<String, dynamic> message,
  ) async {
    final code = pairingCode;
    if (code == null) {
      socket.destroy();
      return;
    }
    final key = await derivePairingKey(code);
    final nonce = base64Decode(message['nonce'] as String);
    final proof = base64Decode(message['proof'] as String);
    if (!await verifyHmac(key, nonce, proof)) {
      socket.write('{"ok":false}\n');
      socket.destroy();
      return;
    }
    final response = await hmacBytes(key, utf8.encode('host:${base64Encode(nonce)}'));
    socket.write('${jsonEncode({'ok': true, 'proof': base64Encode(response)})}\n');
    await socket.flush();
    _createLink(socket, key, lines);
  }

  Future<void> _acceptPermission(
    Socket socket,
    SocketLines lines,
    Map<String, dynamic> message,
  ) async {
    if (_permissionBusy || _permissionActive) {
      socket.write('{"allowed":false}\n');
      socket.destroy();
      return;
    }
    _permissionBusy = true;
    try {
      final name = (message['name'] as String? ?? 'دستگاه ناشناس').trim();
      final commit = base64Decode(message['commit'] as String);
      final algorithm = X25519();
      final hostPair = await algorithm.newKeyPair();
      final hostPublic = await hostPair.extractPublicKey();
      socket.write('${jsonEncode({'public': base64Encode(hostPublic.bytes)})}\n');
      await socket.flush();
      final revealLine = await lines.next().timeout(const Duration(seconds: 10));
      if (revealLine == null) throw const FormatException('Missing public key');
      final reveal = jsonDecode(revealLine) as Map<String, dynamic>;
      final joinPublicBytes = base64Decode(reveal['public'] as String);
      final digest = await Sha256().hash(joinPublicBytes);
      if (!_sameBytes(digest.bytes, commit)) throw const FormatException('Key commitment mismatch');
      final joinPublic = SimplePublicKey(joinPublicBytes, type: KeyPairType.x25519);
      final shared = await algorithm.sharedSecretKey(
        keyPair: hostPair,
        remotePublicKey: joinPublic,
      );
      final secret = await _derivePermissionKey(shared, joinPublicBytes, hostPublic.bytes);
      final number = await _verificationNumber(joinPublicBytes, hostPublic.bytes);
      socket.write('${jsonEncode({'number': number})}\n');
      await socket.flush();
      final allowed = await onApprovalRequest(name, number).timeout(
        const Duration(seconds: 30),
        onTimeout: () => false,
      );
      socket.write('${jsonEncode({'allowed': allowed, 'number': number})}\n');
      await socket.flush();
      if (!allowed) {
        socket.destroy();
        return;
      }
      _permissionActive = true;
      _createLink(socket, secret, lines, permission: true);
    } catch (_) {
      socket.destroy();
    } finally {
      _permissionBusy = false;
    }
  }

  void _createLink(
    Socket socket,
    SecretKey key,
    SocketLines lines, {
    bool permission = false,
  }) {
    Link? link;
    link = Link(
      socket,
      key,
      lines: lines,
      onText: onText,
      onUp: (ready) {
        if (_active != null && _active != ready) _active!.close();
        _active = ready;
        onLinkChanged(true);
      },
      onDown: (ended) {
        if (_active == ended) {
          _active = null;
          onLinkChanged(false);
        }
        if (permission) _permissionActive = false;
      },
    );
  }

  Future<List<DiscoveredHost>> discover() async {
    final found = <String, DiscoveredHost>{};
    final sockets = <RawDatagramSocket>[];
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        try {
          final socket = await RawDatagramSocket.bind(address, 0);
          socket.broadcastEnabled = true;
          socket.listen((event) {
            if (event != RawSocketEvent.read) return;
            final datagram = socket.receive();
            if (datagram == null) return;
            try {
              final data = jsonDecode(utf8.decode(datagram.data)) as Map<String, dynamic>;
              final id = data['id'] as String;
              found[id] = DiscoveredHost(
                id: id,
                name: data['name'] as String? ?? 'دستگاه',
                address: datagram.address,
                port: data['port'] as int? ?? tcpPort,
              );
            } catch (_) {}
          });
          socket.send(utf8.encode('TEXTLINK2?'), InternetAddress('255.255.255.255'), udpPort);
          sockets.add(socket);
        } catch (_) {}
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 1800));
    for (final socket in sockets) {
      socket.close();
    }
    return found.values.toList();
  }

  Future<Link> joinWithCode(
    String rawCode, {
    String? qr,
    required String initialText,
    String? manualHost,
  }) async {
    final code = normalizePairingCode(rawCode);
    final key = await derivePairingKey(code);
    final hosts = <InternetAddress>[];
    if (qr != null) {
      hosts.addAll(parseQrData(qr)['h'].map<InternetAddress>(
        (value) => InternetAddress(value as String),
      ));
    } else {
      if (manualHost != null && manualHost.trim().isNotEmpty) {
        hosts.add(InternetAddress(manualHost.trim()));
      } else {
        final discovered = await discover();
        hosts.addAll(discovered.map((host) => host.address));
      }
    }
    Object? lastError;
    for (final host in hosts.toSet()) {
      try {
        final socket = await Socket.connect(host, tcpPort, timeout: const Duration(seconds: 3));
        final lines = SocketLines(socket);
        final nonce = List<int>.generate(32, (_) => Random.secure().nextInt(256));
        final proof = await hmacBytes(key, nonce);
        socket.write('${jsonEncode({
          'type': 'code',
          'nonce': base64Encode(nonce),
          'proof': base64Encode(proof),
        })}\n');
        await socket.flush();
        final answerLine = await lines.next().timeout(const Duration(seconds: 4));
        if (answerLine == null) throw const SocketException('Host closed');
        final answer = jsonDecode(answerLine) as Map<String, dynamic>;
        if (answer['ok'] != true) throw const FormatException('کد اتصال نادرست است.');
        final expected = await hmacBytes(key, utf8.encode('host:${base64Encode(nonce)}'));
        if (!_sameBytes(expected, base64Decode(answer['proof'] as String))) {
          throw const FormatException('تأیید میزبان نامعتبر است.');
        }
        final link = _makeClientLink(socket, key, lines);
        await link.sendText(initialText);
        return link;
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? const SocketException('میزبان پیدا نشد.');
  }

  Future<Link> requestPermission(
    DiscoveredHost host, {
    required String initialText,
  }) async {
    final socket = await Socket.connect(
      host.address,
      host.port,
      timeout: const Duration(seconds: 4),
    );
    final lines = SocketLines(socket);
    final algorithm = X25519();
    final joinPair = await algorithm.newKeyPair();
    final joinPublic = await joinPair.extractPublicKey();
    final commit = await Sha256().hash(joinPublic.bytes);
    socket.write('${jsonEncode({
      'type': 'permission',
      'name': deviceName,
      'commit': base64Encode(commit.bytes),
    })}\n');
    await socket.flush();
    final hostLine = await lines.next().timeout(const Duration(seconds: 8));
    if (hostLine == null) throw const SocketException('Host closed');
    final hostData = jsonDecode(hostLine) as Map<String, dynamic>;
    if (hostData['public'] == null) throw const FormatException('درخواست رد شد.');
    final hostBytes = base64Decode(hostData['public'] as String);
    socket.write('${jsonEncode({'public': base64Encode(joinPublic.bytes)})}\n');
    await socket.flush();
    final hostPublic = SimplePublicKey(hostBytes, type: KeyPairType.x25519);
    final shared = await algorithm.sharedSecretKey(
      keyPair: joinPair,
      remotePublicKey: hostPublic,
    );
    final key = await _derivePermissionKey(shared, joinPublic.bytes, hostBytes);
    final number = await _verificationNumber(joinPublic.bytes, hostBytes);
    final numberLine = await lines.next().timeout(const Duration(seconds: 8));
    if (numberLine == null) throw const SocketException('Host closed');
    final numberData = jsonDecode(numberLine) as Map<String, dynamic>;
    if (numberData['number'] != number) throw const FormatException('کد تأیید دو دستگاه یکسان نیست.');
    final decisionLine = await lines.next().timeout(const Duration(seconds: 35));
    if (decisionLine == null) throw const SocketException('Host closed');
    final decision = jsonDecode(decisionLine) as Map<String, dynamic>;
    if (decision['allowed'] != true || decision['number'] != number) {
      throw const FormatException('درخواست اتصال رد شد.');
    }
    final link = _makeClientLink(socket, key, lines);
    await link.sendText(initialText);
    return link;
  }

  Link _makeClientLink(Socket socket, SecretKey key, SocketLines lines) {
    return Link(
      socket,
      key,
      lines: lines,
      onText: onText,
      onUp: (link) {
        if (_active != null && _active != link) _active!.close();
        _active = link;
        onLinkChanged(true);
      },
      onDown: (link) {
        if (_active == link) {
          _active = null;
          onLinkChanged(false);
        }
      },
    );
  }

  Future<SecretKey> _derivePermissionKey(
    SecretKey shared,
    List<int> joinPublic,
    List<int> hostPublic,
  ) async {
    final ordered = [joinPublic, hostPublic]..sort((a, b) => base64Encode(a).compareTo(base64Encode(b)));
    final salt = await Sha256().hash([...ordered[0], ...ordered[1]]);
    return Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    ).deriveKey(
      secretKey: shared,
      nonce: salt.bytes,
      info: utf8.encode('TextLink v2 permission pairing'),
    );
  }

  Future<String> _verificationNumber(List<int> a, List<int> b) async {
    final ordered = [a, b]..sort((x, y) => base64Encode(x).compareTo(base64Encode(y)));
    final digest = await Sha256().hash([...ordered[0], ...ordered[1]]);
    final value = ((digest.bytes[0] << 16) | (digest.bytes[1] << 8) | digest.bytes[2]) % 1000000;
    return value.toString().padLeft(6, '0');
  }

  bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }

  Future<void> sendText(String value) async => _active?.sendText(value);

  Future<void> stopHost() async {
    _closed = true;
    _discovery?.close();
    _discovery = null;
    await _server?.close();
    _server = null;
    _active?.close();
    _active = null;
    pairingCode = null;
    hostQr = null;
    _permissionActive = false;
  }

  void dispose() {
    stopHost();
    _active?.close();
  }
}
