import 'dart:convert';
import 'dart:math';
import 'dart:io';
import 'package:cryptography/cryptography.dart';

const pairingTcpPort = 45455;
const pairingUdpPort = 45456;
const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

String generatePairingCode({Random? random}) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(10, (_) => rng.nextInt(256));
  final out = StringBuffer();
  var buffer = 0, bits = 0;
  for (final byte in bytes) {
    buffer = (buffer << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      out.write(_alphabet[(buffer >> bits) & 31]);
    }
  }
  return out.toString();
}

String normalizePairingCode(String input) {
  final normalized = input.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  if (normalized.length != 16 ||
      normalized.split('').any((c) => !_alphabet.contains(c))) {
    throw const FormatException('کد اتصال معتبر نیست.');
  }
  return normalized;
}

Future<SecretKey> derivePairingKey(String code) async {
  final digest = await Sha256().hash(utf8.encode(normalizePairingCode(code)));
  return SecretKey(digest.bytes);
}

String formatPairingCode(String code) {
  final value = normalizePairingCode(code);
  return value.substring(0, 4) + '-' + value.substring(4, 8) + '-'
      + value.substring(8, 12) + '-' + value.substring(12, 16);
}

String encodePairingQr({
  required List<String> hosts,
  required int port,
  required String code,
}) => jsonEncode({'v': 2, 'h': hosts, 'p': port, 'c': normalizePairingCode(code)});

class PairingQr {
  const PairingQr({required this.hosts, required this.port, required this.code});
  final List<String> hosts;
  final int port;
  final String code;

  static PairingQr parse(String raw) {
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        value['v'] != 2 || value['h'] is! List ||
        value['p'] is! int || value['c'] is! String) {
      throw const FormatException('QR مربوط به نسخه دوم TextLink نیست.');
    }
    final hosts = (value['h'] as List).whereType<String>().toList();
    final port = value['p'] as int;
    if (hosts.isEmpty || port < 1 || port > 65535) {
      throw const FormatException('اطلاعات اتصال در QR ناقص است.');
    }
    return PairingQr(
      hosts: hosts, port: port,
      code: normalizePairingCode(value['c'] as String),
    );
  }
}

/// Broadcast discovery. The pairing secret is never transmitted.
class PairingDiscovery {
  RawDatagramSocket? _socket;

  Future<void> startHost({
    required int tcpPort,
    required void Function(InternetAddress address, int port) onJoinerFound,
  }) async {
    await stop();
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4, pairingUdpPort, reuseAddress: true,
    );
    _socket = socket;
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = socket.receive();
      if (datagram == null ||
          utf8.decode(datagram.data, allowMalformed: true) != 'TEXTLINK2?') return;
      onJoinerFound(datagram.address, datagram.port);
      socket.send(utf8.encode('TEXTLINK2:$tcpPort'),
          datagram.address, datagram.port);
    });
  }

  Future<List<InternetAddress>> findHosts({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    await stop();
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _socket = socket;
    socket.broadcastEnabled = true;
    final found = <String, InternetAddress>{};
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = socket.receive();
      if (datagram == null) return;
      final message = utf8.decode(datagram.data, allowMalformed: true);
      if (message.startsWith('TEXTLINK2:')) {
        found[datagram.address.address] = datagram.address;
      }
    });
    socket.send(utf8.encode('TEXTLINK2?'),
        InternetAddress('255.255.255.255'), pairingUdpPort);
    await Future<void>.delayed(timeout);
    await stop();
    return found.values.toList(growable: false);
  }

  Future<void> stop() async {
    _socket?.close();
    _socket = null;
  }
}
