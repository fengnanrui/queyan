import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_studio/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => Directory.systemTemp.path,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('queyan/capture'),
          (call) async => null,
        );
  });
  testWidgets('stop hides overlay even if native capture stop fails', (
    tester,
  ) async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('queyan/capture'), (
          call,
        ) async {
          calls.add(call.method);
          if (call.method == 'stopCapture') {
            throw PlatformException(code: 'STOP');
          }
          return null;
        });
    await tester.pumpWidget(const Studio());
    final dynamic state = tester.state(find.byType(TablePage));
    state.live = true;
    state.overlay = true;
    await state.stop();
    expect(calls, containsAllInOrder(['stopCapture', 'hideOverlay']));
  });

  testWidgets(
    'new round retains live sharing and invalidates previous advice',
    (tester) async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('queyan/capture'), (
            call,
          ) async {
            calls.add(call);
            return null;
          });
      await tester.pumpWidget(const Studio());
      final dynamic state = tester.state(find.byType(TablePage));
      state.live = true;
      state.overlay = true;
      state.roundMissingSuit = 1;
      state.hand = <int>[0, 1];
      state.lastLiveSnapshot = 'old';
      final generation = state.captureGeneration;
      await state.newRound();
      await tester.pump();
      expect(state.live, isTrue);
      expect(state.overlay, isTrue);
      expect(state.hand, isEmpty);
      expect(state.roundMissingSuit, isNull);
      expect(state.lastLiveSnapshot, isNull);
      expect(state.captureGeneration, greaterThan(generation));
      expect(calls.map((c) => c.method), ['showOverlay']);
      expect(calls.single.arguments['text'], '等待新一局牌面');
    },
  );

  testWidgets(
    'changed hand clears obsolete overlay and retries failed delivery',
    (tester) async {
      final messages = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('queyan/capture'), (
            call,
          ) async {
            if (call.method == 'showOverlay') {
              messages.add(call.arguments['text'] as String);
              if (messages.length == 2) {
                throw PlatformException(code: 'OVERLAY_FAILED');
              }
            }
            return null;
          });
      await tester.pumpWidget(const Studio());
      final dynamic state = tester.state(find.byType(TablePage));
      state.live = true;
      state.overlay = true;
      state.profiles.selected = state.profiles.items.length - 1;
      state.analysis = <String, dynamic>{
        'options': [
          <String, dynamic>{'tile': '1万'},
        ],
      };
      await state.analyze();
      expect(messages.first, '正在核对新牌面');
      expect(messages.last, contains('定缺'));
      expect(state.lastLiveSnapshot, isNull);
      await state.analyze();
      await state.analyze();
      expect(messages, hasLength(3));
      expect(state.lastLiveSnapshot, isNotNull);
    },
  );

  testWidgets(
    'only identical successfully processed live frames bypass recognition',
    (tester) async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('queyan/capture'),
            (call) async => call.method == 'captureFrame' ? bytes : null,
          );
      await tester.pumpWidget(const Studio());
      final dynamic state = tester.state(find.byType(TablePage));
      state.profiles.selected = state.profiles.items.length - 1;
      state.live = true;
      state.preview = Uint8List.fromList(bytes);
      state.lastLiveSnapshot = 'delivered';
      state.sinceRecognition.start();
      await state.captureTick();
      expect(state.lastLiveSnapshot, 'delivered');
      bytes[2] = 4;
      expect(state.canReuseFrame(bytes), isFalse);
      bytes[2] = 3;
      expect(state.canReuseFrame(bytes), isTrue);
      state.lastLiveSnapshot = null;
      expect(state.canReuseFrame(bytes), isFalse);
    },
  );

  testWidgets('unchanged empty table retries failed overlay only', (
    tester,
  ) async {
    final bytes = File('test/fixtures/vision_0.png').readAsBytesSync();
    var sent = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('queyan/capture'), (
          call,
        ) async {
          if (call.method == 'captureFrame') return bytes;
          if (call.method == 'showOverlay' && ++sent == 1) {
            throw PlatformException(code: 'OVERLAY_FAILED');
          }
          return null;
        });
    await tester.pumpWidget(const Studio());
    final dynamic state = tester.state(find.byType(TablePage));
    state.profiles.selected = state.profiles.items.length - 1;
    state.live = true;
    state.overlay = true;
    await tester.runAsync(() async {
      state.imageQueue = Future<void>.value();
      await state.captureTick().timeout(const Duration(seconds: 4));
      expect(state.hand, isEmpty);
      expect(state.lastLiveSnapshot, isNull);
      await state.captureTick();
      await state.captureTick();
    });
    expect(sent, 2);
    expect(state.analysis['state'], 'waiting');
  });

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(844, 390),
    const Size(1180, 820),
  ]) {
    testWidgets('Layout at $size supports starting a manual hand', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const Studio());
      await tester.pump();
      expect(find.text('连接牌桌'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('试试示例牌局'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('试试示例牌局'));
      await tester.pumpAndSettle();
      expect(find.text('手牌 14 张'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
