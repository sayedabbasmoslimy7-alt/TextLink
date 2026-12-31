import 'package:flutter/material.dart';
import 'ui/start.dart';

void main() => runApp(const TextLinkApp());

class TextLinkApp extends StatelessWidget {
  const TextLinkApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'TextLink',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF087CF0)),
      useMaterial3: true,
    ),
    darkTheme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF087CF0), brightness: Brightness.dark,
      ),
      useMaterial3: true,
    ),
    home: const StartPage(),
  );
}
