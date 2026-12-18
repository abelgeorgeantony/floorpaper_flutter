import 'dart:ui';

import 'package:flutter/material.dart';

import 'services/app_settings_store.dart';
import 'ui/theme/app_theme.dart';
import 'ui/tile_grid_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Global Flutter-framework errors (widget build, layout, paint).
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
  };

  // Errors outside the Flutter framework (async, isolates, platform).
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    debugPrint('Uncaught platform error: $error\n$stack');
    return true;
  };

  await AppSettings.instance.load();

  runApp(const FloorpaperApp());
}

class FloorpaperApp extends StatelessWidget {
  const FloorpaperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings.instance,
      builder: (context, _) {
        return MaterialApp(
          title: 'Floorpaper',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(Brightness.light),
          darkTheme: AppTheme.build(Brightness.dark),
          themeMode: AppSettings.instance.themeMode,
          home: const TileGridScreen(),
        );
      },
    );
  }
}
