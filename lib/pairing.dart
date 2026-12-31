import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

const pairingAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const tcpPort = 45455;
const udpPort = 45456;

String createPairingCode() {
  final random = Random.secure();
  return List.generate(16, (_) => pairingAlphabet[random.nextInt(pairingAlphabet.length)]).join();
}

String normalizePairingCode(String value) {
  final code = value.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  if (code.length != 16 || !RegExp('^[$pairingAlphabet]{16}\$').hasMatch(code)) {
    throw const FormatException('کد اتصال معتبر نیست.');
  }
  return code;
}

Future<SecretKey> derivePairingKey(String value) async {
  final code = normalizePairingCode(value);
  final digest = await Sha256().hash(utf8.encode(code));
  return SecretKey(digest.bytes);
}

String formatPairingCode(String value) {
  final code = normalizePairingCode(value);
  return '\${code.substring(0, 4)}-\${code.substring(4, 8)}-\${code.substring(8, 12)}-\${code.substring(12)}';
}

Map<String, Object> createQrData(List<String> addresses, String code) => {
  'v': 2,
  'h': addresses,
  'p': tcpPort,
  'c': normalizePairingCode(code),
};

Map<String, dynamic> parseQrData(String raw) {
  final value = jsonDecode(raw);
  if (value is! Map<String, dynamic> || value['v'] != 2 ||
      value['h'] is! List || value['p'] != tcpPort || value['c'] is! String) {
    throw const FormatException('QR مربوط به نسخه دوم TextLink نیست.');
  }
  normalizePairingCode(value['c'] as String);
  final hosts = (value['h'] as List).whereType<String>().toList();
  if (hosts.isEmpty) throw const FormatException('نشانی میزبان در QR پیدا نشد.');
  return value;
}

Future<List<int>> hmacBytes(SecretKey key, List<int> data) async =>
    (await Hmac.sha256().calculateMac(data, secretKey: key)).bytes;

Future<bool> verifyHmac(SecretKey key, List<int> data, List<int> expected) async {
  final actual = await hmacBytes(key, data);
  if (actual.length != expected.length) return false;
  var diff = 0;
  for (var i = 0; i < actual.length; i++) {
    diff |= actual[i] ^ expected[i];
  }
  return diff == 0;
}

String randomId([int bytes = 8]) {
  final random = Random.secure();
  return base64UrlEncode(List.generate(bytes, (_) => random.nextInt(256))).replaceAll('=', '');
}
