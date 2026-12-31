import 'dart:async';
import 'package:flutter/material.dart';
import '../session.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.session, required this.onDisconnect});
  final SessionController session;
  final VoidCallback onDisconnect;
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final editor = TextEditingController();
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    editor.addListener(() => widget.session.sendText(editor.text));
    _refresh = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    editor.dispose();
    super.dispose();
  }

  TextDirection _direction(String value) =>
    RegExp(r'[A-Za-z]').hasMatch(value) && !RegExp(r'[\u0600-\u06FF]').hasMatch(value)
      ? TextDirection.ltr : TextDirection.rtl;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('TextLink'),
      actions: [IconButton(
        tooltip: 'قطع اتصال',
        onPressed: widget.onDisconnect,
        icon: const Icon(Icons.link_off))],
    ),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.circle, size: 10, color: Colors.green),
              const SizedBox(width: 8),
              const Text('متصل و رمزنگاری‌شده'),
            ]),
            const SizedBox(height: 12),
            Expanded(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(widget.session.incomingText.isEmpty
                    ? 'متن دریافتی اینجا نمایش داده می‌شود'
                    : widget.session.incomingText,
                    textDirection: _direction(widget.session.incomingText),
                    style: const TextStyle(fontSize: 17)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: TextField(
                  controller: editor,
                  minLines: 1,
                  maxLines: 5,
                  textDirection: _direction(editor.text),
                  textAlignVertical: TextAlignVertical.top,
                  decoration: const InputDecoration.collapsed(
                    hintText: 'اینجا بنویسید…'),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
