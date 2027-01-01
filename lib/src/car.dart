import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppLifecycleState, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import 'player/player_log.dart';

/// Whether the app is on a car's screen (Android Auto), where it's always
/// dark and fullscreen. Android Auto runs the app's own screen on the car's
/// display, and it moves between the phone and the car without restarting.
final ValueNotifier<bool> onCarScreen = ValueNotifier<bool>(false);

/// Goes up when the player's video view has to be made afresh: the app is on
/// another screen, or has settled at its size there. Never for a rotation,
/// picture-in-picture or anything else on the screen it's already on.
final ValueNotifier<int> screenMoves = ValueNotifier<int>(0);

const MethodChannel _channel = MethodChannel('car');

Future<void> loadCarScreen() async {
  if (!Platform.isAndroid) return;
  _channel.setMethodCallHandler((MethodCall call) async => onScreenCall(call));
  try {
    _set(await _channel.invokeMethod<bool>('isOnCar') ?? false);
  } on PlatformException {
    // Older builds without the channel: the phone.
  }
}

@visibleForTesting
void onScreenCall(MethodCall call) {
  final bool car = call.arguments == true;
  // attached: a new window has the app, even if it's on a car like the last
  // one (Android Auto can open it twice in a row). onCarChanged also comes
  // with a window's first rotation, when nothing has moved.
  final bool moved = call.method == 'attached' || (call.method == 'onCarChanged' && car != onCarScreen.value);
  _set(car);
  if (!moved) return;
  screenMoves.value++;
  _settle();
}

Timer? _settling;

/// A new window gets the app before it has a size, or is even showing, so the
/// view is made once more when the size there holds still. Only for a few
/// seconds after a move, and only for a size it wasn't already made at.
void _settle() {
  _settling?.cancel();
  Size? last, madeAt;
  int still = 0, ticks = 0;
  _settling = Timer.periodic(const Duration(milliseconds: 250), (Timer t) {
    if (++ticks >= 20) t.cancel();
    final WidgetsBinding binding = WidgetsBinding.instance;
    final Size size = binding.platformDispatcher.views.firstOrNull?.physicalSize ?? Size.zero;
    still = size == last ? still + 1 : 0;
    last = size;
    if (still < 2 || size.isEmpty || size == madeAt || binding.lifecycleState != AppLifecycleState.resumed) return;
    madeAt = size;
    PlayerLog.add('[app] on the ${onCarScreen.value ? "car's" : "phone's"} screen, ${size.width.round()}x${size.height.round()}');
    screenMoves.value++;
  });
}

void _set(bool car) {
  onCarScreen.value = car;
  applySystemUi();
}

/// On a car's screen, fullscreen: Android Auto's own bar (back, apps) sat over
/// the bottom of the video, and doubled the app's back buttons. Each screen
/// has the app's own back instead (Home's leaves the app); a swipe from the
/// edge still shows Android Auto's bar. On the phone, edge to edge as before.
/// Applied again whenever the app moves, since each move is a new window.
void applySystemUi() {
  if (!Platform.isAndroid) return;
  SystemChrome.setEnabledSystemUIMode(onCarScreen.value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
}
