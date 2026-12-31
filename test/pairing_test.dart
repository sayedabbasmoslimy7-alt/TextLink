import 'package:flutter_test/flutter_test.dart';
import 'package:text_link/pairing.dart';

void main() {
  group('pairing code', () {
    test('generates a 16-character unambiguous code', () {
      final code = generatePairingCode();
      expect(code, hasLength(16));
      expect(() => normalizePairingCode(code), returnsNormally);
      expect(code, isNot(contains('0')));
      expect(code, isNot(contains('1')));
      expect(code, isNot(contains('I')));
      expect(code, isNot(contains('O')));
    });

    test('normalizes case, spaces and dashes', () {
      const code = 'ABCDEFGHJKLMNPQR';
      expect(normalizePairingCode('abcd-efgh jklm-npqr'), code);
      expect(formatPairingCode(code), 'ABCD-EFGH-JKLM-NPQR');
    });

    test('rejects invalid codes', () {
      expect(() => normalizePairingCode('ABCD-0000-JKLM-NPQR'),
          throwsFormatException);
      expect(() => normalizePairingCode('too-short'), throwsFormatException);
    });

    test('derives same key from equivalent formatting', () async {
      final a = await derivePairingKey('ABCDEFGHJKLMNPQR');
      final b = await derivePairingKey('abcd-efgh-jklm-npqr');
      expect(await a.extractBytes(), await b.extractBytes());
    });

    test('round trips version 2 QR payload', () {
      const code = 'ABCDEFGHJKLMNPQR';
      final qr = encodePairingQr(
        hosts: ['192.168.43.1'], port: pairingTcpPort, code: code,
      );
      final parsed = PairingQr.parse(qr);
      expect(parsed.hosts, ['192.168.43.1']);
      expect(parsed.port, pairingTcpPort);
      expect(parsed.code, code);
    });
  });
}
