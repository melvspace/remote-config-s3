import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'playground/screen.dart';

void main() => runApp(const ProviderScope(child: Playground()));

const _blue = Color(0xff2856de);
const _ink = Color(0xff252729);
const _border = Color(0xffdedfe4);

class Playground extends StatelessWidget {
  const Playground({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Remote Config Playground',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _blue).copyWith(
          primary: _blue,
          onSurface: _ink,
          surface: Colors.white,
        ),
        scaffoldBackgroundColor: const Color(0xfff5f6f8),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _border),
          ),
        ),
      ),
      home: const PlaygroundScreen(),
    );
  }
}
