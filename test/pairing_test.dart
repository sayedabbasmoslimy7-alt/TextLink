import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';
import 'package:text_link/pairing.dart';

void main() {
  group('TextLink v2 pairing', () {
    test('generates 16 secure Base32 characters', () {
      final code = createPairingCode();
      expect(code, hasLength(16));
      expect(RegExp('^[$pairingAlphabet]{16}\$').hasMatch(code), isTrue);
    });

    test('normalizes case, spaces and separators', () {
      expect(
        normalizePairingCode('abcd-efgh-jkmn-pqrs'.toLowerCase()),
        'ABCDEFGHJKMNPQRS',
      );
      expect(
        normalizePairingCode('ABCD EFGH JKMP QRST'),
        'ABCDEFGHJKMPQRST',
      );
    });

    test('rejects invalid length and ambiguous characters', () {
      expect(() => normalizePairingCode('ABC'), throwsFormatException);
      expect(() => normalizePairingCode('ABCD-EFGH-IJKL-MNOP'), throwsFormatException);
    });

    test('derives the same key from normalized forms', () async {
      final a = await derivePairingKey('ABCDEFGHJKMNPQRS');
      final b = await derivePairingKey('abcd-efgh-jkmn-pqrs');
      expect(await a.extractBytes(), await b.extractBytes());
    });

    test('creates and parses version 2 QR data', () {
      final qr = jsonEncode(createQrData(['192.168.1.2'], 'ABCDEFGHJKMNPQRS'));
      final parsed = parseQrData(qr);
      expect(parsed['v'], 2);
      expect(parsed['h'], ['192.168.1.2']);
      expect(parsed['p'], tcpPort);
      expect(parsed['c'], 'ABCDEFGHJKMNPQRS');
    });

    test('AES-GCM encrypted message round trip', () async {
      final key = await derivePairingKey('ABCDEFGHJKMNPQRS');
      final algorithm = AesGcm.with256bits();
      const message = 'سلام TextLink\nLine two — مرحباً';
      final box = await algorithm.encrypt(utf8.encode(message), secretKey: key);
      final clear = await algorithm.decrypt(box, secretKey: key);
      expect(utf8.decode(clear), message);
    });
  });
}
