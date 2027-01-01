import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sports/src/car.dart';

/// When the player's video view is made afresh (screenMoves): on a new screen
/// and once it has settled there, never for anything on the same screen.
void main() {
  const Size phone = Size(1080, 2404), phoneSide = Size(2404, 1080), car = Size(800, 400);

  Future<void> start(WidgetTester t, Size size) async {
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    onCarScreen.value = false;
    screenMoves.value = 0;
  }

  void attached(bool onCar) => onScreenCall(MethodCall('attached', onCar));
  void changed(bool onCar) => onScreenCall(MethodCall('onCarChanged', onCar));
  const Duration settled = Duration(seconds: 6);

  testWidgets('rotating and picture-in-picture do nothing', (WidgetTester t) async {
    await start(t, phone);
    for (int i = 0; i < 10; i++) {
      t.view.physicalSize = i.isEven ? phoneSide : phone;
      changed(false);
      await t.pump(const Duration(seconds: 1));
    }
    t.view.physicalSize = const Size(600, 338);
    changed(false);
    await t.pump(settled);
    expect(screenMoves.value, 0);
  });

  testWidgets('phone to car: at once, then at its size', (WidgetTester t) async {
    await start(t, phone);
    attached(true);
    expect(screenMoves.value, 1);
    t.view.physicalSize = car;
    await t.pump(const Duration(seconds: 1));
    expect(screenMoves.value, 2);
    await t.pump(settled);
    expect(screenMoves.value, 2);
  });

  testWidgets('a second window on the same car counts', (WidgetTester t) async {
    await start(t, phone);
    attached(true);
    t.view.physicalSize = car;
    await t.pump(const Duration(seconds: 3));
    final int before = screenMoves.value;
    attached(true);
    await t.pump(settled);
    expect(screenMoves.value, before + 2);
  });

  testWidgets('a size that comes late is caught', (WidgetTester t) async {
    await start(t, phone);
    attached(true);
    await t.pump(const Duration(seconds: 2));
    t.view.physicalSize = car;
    await t.pump(settled);
    expect(screenMoves.value, 3);
  });

  testWidgets('waits until the new screen is showing', (WidgetTester t) async {
    await start(t, car);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    attached(true);
    await t.pump(const Duration(seconds: 2));
    expect(screenMoves.value, 1);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(settled);
    expect(screenMoves.value, 2);
  });

  testWidgets('rotating after a move has settled does nothing', (WidgetTester t) async {
    await start(t, phone);
    onCarScreen.value = true;
    changed(false);
    await t.pump(settled);
    final int before = screenMoves.value;
    t.view.physicalSize = phoneSide;
    changed(false);
    await t.pump(settled);
    expect(before, 2);
    expect(screenMoves.value, before);
  });
}
