import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

class SocketLines {
  SocketLines(Socket socket)
      : _iterator = StreamIterator<String>(
          socket.transform(utf8.decoder).transform(const LineSplitter()),
        );

  final StreamIterator<String> _iterator;

  Future<String?> next() async =>
      await _iterator.moveNext() ? _iterator.current : null;

  Future<void> cancel() => _iterator.cancel();
}

class Link {
  Link(
    this.socket,
    this.key, {
    required this.onText,
    required this.onUp,
    required this.onDown,
    SocketLines? lines,
  }) : _lines = lines ?? SocketLines(socket) {
    _lastSeen = DateTime.now();
    _heartbeat = Timer.periodic(const Duration(seconds: 3), (_) {
      if (closed) return;
      if (DateTime.now().difference(_lastSeen).inSeconds >= 10) {
        close();
      } else {
        _sendPacket({'t': 'ping'});
      }
    });
    _readLoop();
  }

  static final _algorithm = AesGcm.with256bits();
  final Socket socket;
  final SecretKey key;
  final void Function(String) onText;
  final void Function(Link) onUp;
  final void Function(Link) onDown;
  final SocketLines _lines;
  Timer? _heartbeat;
  DateTime _lastSeen = DateTime.now();
  Future<void> _queue = Future.value();
  bool up = false;
  bool closed = false;

  Future<void> _sendPacket(Map<String, Object?> packet) {
    _queue = _queue.then((_) async {
      if (closed) return;
      final box = await _algorithm.encrypt(
        utf8.encode(jsonEncode(packet)),
        secretKey: key,
      );
      if (!closed) {
        socket.add(utf8.encode('\${base64Encode(box.concatenation())}\n'));
        await socket.flush();
      }
    }).catchError((_) => close());
    return _queue;
  }

  Future<void> sendText(String text) => _sendPacket({'t': 'text', 'v': text});

  Future<void> _readLoop() async {
    try {
      while (!closed) {
        final line = await _lines.next();
        if (line == null) break;
        final box = SecretBox.fromConcatenation(
          base64Decode(line),
          nonceLength: 12,
          macLength: 16,
        );
        final clear = await _algorithm.decrypt(box, secretKey: key);
        final packet = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
        _lastSeen = DateTime.now();
        if (!up) {
          up = true;
          onUp(this);
        }
        switch (packet['t']) {
          case 'text':
            onText(packet['v'] as String? ?? '');
          case 'ping':
            await _sendPacket({'t': 'pong'});
          case 'pong':
            break;
          default:
            throw const FormatException('Unknown TextLink packet');
        }
      }
    } catch (_) {
      // Authentication, framing and transport failures all terminate this link.
    } finally {
      close();
    }
  }

  void close() {
    if (closed) return;
    closed = true;
    _heartbeat?.cancel();
    _lines.cancel();
    socket.destroy();
    onDown(this);
  }
}
