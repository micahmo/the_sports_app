import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'src/car.dart';
import 'src/deep_link.dart';
import 'src/desktop/updater.dart';
import 'src/desktop/window_scale.dart';
import 'src/desktop/window_state.dart';
import 'src/screens/sports_screen.dart';
import 'src/widgets/keep_fresh.dart';
import 'src/theme.dart';
import 'src/tv.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Lets the player take the window fullscreen, and the window come back the
  // way it was left.
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    await WindowState.restore();
  }
  await loadThemeMode();
  await loadCarScreen();
  await loadTv();
  runApp(const SportsApp());
  // Started with a link into a stream (see DeepLink): open it once Home is up.
  final String? link = await DeepLink.initial(args);
  if (link != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final NavigatorState? nav = _navigatorKey.currentState;
      if (nav != null) DeepLink.open(nav, link);
    });
  }
  // Desktop: a newer release? Asked once the first screen is up (the ask
  // doesn't hold it up), then again later on Home (see Updater.checkAutomatically).
  // It was 3 s on, and the offer came after the user had started clicking
  // around (2026-11-01). Not when starting into a stream (a link): asked once
  // back on Home.
  if (Updater.available) {
    WidgetsBinding.instance.addPostFrameCallback((_) => Updater.checkAutomatically(_navigatorKey, now: link == null));
  }
}

final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

class SportsApp extends StatelessWidget {
  const SportsApp({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[themeModeNotifier, onCarScreen]),
      builder: (BuildContext context, Widget? _) {
        // Always dark on a car's screen, whatever the phone is set to, and on
        // a TV, as on the Roku.
        final ThemeMode mode = onCarScreen.value || onTv ? ThemeMode.dark : themeModeNotifier.value;
        return MaterialApp(
          title: 'sports',
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: mode,
          home: const SportsScreen(),
          navigatorKey: _navigatorKey,
          navigatorObservers: <NavigatorObserver>[keepFreshRoutes, Updater.observer],
          // Esc goes back from any screen, for desktop. Screens that need Esc
          // for something else first (the player's fullscreen) handle it
          // themselves before it gets here.
          // A TV has a Back button instead, and a focus out here would keep
          // the screens' own first focus from being taken.
          builder: (BuildContext context, Widget? child) => onTv
              ? TvMargins(child: child!)
              : CallbackShortcuts(
                  bindings: <ShortcutActivator, VoidCallback>{const SingleActivator(LogicalKeyboardKey.escape): () => _navigatorKey.currentState?.maybePop()},
                  child: Focus(autofocus: true, child: Platform.isWindows ? WindowScale(child: child!) : child!),
                ),
          debugShowCheckedModeBanner: false,
        );
      },
    );
  }
}
