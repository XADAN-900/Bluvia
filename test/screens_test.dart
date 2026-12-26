import 'dart:async';
import 'dart:io';

import 'package:bluvia/core/engine.dart';
import 'package:bluvia/core/models.dart';
import 'package:bluvia/core/store.dart';
import 'package:bluvia/l10n/s.dart';
import 'package:bluvia/main.dart';
import 'package:bluvia/services/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sim.dart';

const ada = 'aaaaaaaaaaaaaaaaaaaaaaaa', emre = 'bbbbbbbbbbbbbbbbbbbbbbb1';

void main() {
  late Directory dir;

  setUpAll(() async {
    final fonts =
        '${Platform.environment['FLUTTER_ROOT']}'
        '/bin/cache/artifacts/material_fonts';
    final roboto = FontLoader('Roboto');
    for (final w in ['Regular', 'Medium', 'Bold', 'Black']) {
      final f = File('$fonts/Roboto-$w.ttf');
      if (f.existsSync()) {
        roboto.addFont(Future.value(f.readAsBytesSync().buffer.asByteData()));
      }
    }
    await roboto.load();
    final icons = File('$fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      final l = FontLoader('MaterialIcons')
        ..addFont(Future.value(icons.readAsBytesSync().buffer.asByteData()));
      await l.load();
    }
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('bluvia'));
  tearDown(() => dir.deleteSync(recursive: true));

  App make({bool fresh = false}) {
    final store = Store(dir);
    final at = DateTime(2026, 12, 26, 14, 5);
    var n = 0;
    Msg m(
      Kind k,
      bool mine,
      String x, {
      int s = 0,
      Tick t = Tick.read,
      bool missed = false,
      int d = 0,
      String p = '/none',
    }) => Msg(
      id: '${n++}'.padLeft(24, 'c'),
      mine: mine,
      kind: k,
      text: x,
      size: s,
      tick: t,
      missed: missed,
      seconds: d,
      path: p,
      at: at.add(Duration(minutes: n)),
    );
    final chat = [
      m(Kind.text, false, 'Hey! Are you on the train too?'),
      m(Kind.text, true, 'Yes, carriage 4. No signal here at all'),
      m(Kind.text, false, 'Same. Good thing we have Bluvia'),
      m(Kind.photo, false, 'view.jpg', s: 2400000),
      m(Kind.voice, false, 'voice.m4a', s: 9000, d: 14),
      m(Kind.call, true, '', d: 204),
      m(Kind.video, false, 'holiday.mp4', s: 48000000),
      m(
        Kind.file,
        true,
        'tickets and hotel booking.pdf',
        s: 380000,
        t: Tick.sent,
      ),
      m(Kind.text, true, 'Sending you the tickets now', t: Tick.delivered),
    ];
    if (!fresh) {
      for (final x in chat) {
        store.saveMsg(ada, x);
      }
      store.writeState({
        'id': 'dddddddddddddddddddddddd',
        'name': 'Deniz',
        'peers': [
          Peer(id: ada, name: 'Ada', last: chat.last),
          Peer(
            id: emre,
            name: 'Emre',
            unread: 2,
            last: m(Kind.call, false, '', missed: true),
          ),
        ].map((p) => p.toJson()).toList(),
      });
    }
    return App(Engine(store, FakeRadio(Air(), 'me')))..ready = Ready.on;
  }

  Future<void> show(WidgetTester t, App app, String lang) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(BluviaApp(app, key: UniqueKey(), locale: Locale(lang)));
    await t.runAsync(() async {
      for (final a in t.widgetList<Image>(find.byType(Image))) {
        await precacheImage(a.image, t.element(find.byType(MaterialApp)));
      }
      final m = await AssetManifest.loadFromAssetBundle(rootBundle);
      for (final a in m.listAssets().where((a) => a.endsWith('.png'))) {
        await precacheImage(AssetImage(a), t.element(find.byType(MaterialApp)));
      }
    });
    await t.pump(const Duration(milliseconds: 900));
  }

  Future<void> shot(WidgetTester t, String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('shots/$name.png'),
  );

  testWidgets('welcome', (t) async {
    final app = make(fresh: true);
    await show(t, app, 'en');
    expect(find.text('Your name'), findsOneWidget);
    await shot(t, 'welcome');
    app.engine.dispose();
  });

  testWidgets('a taken name is refused, a free one lets you in', (t) async {
    final app = make(fresh: true);
    await show(t, app, 'en');
    app.engine.found('x', '$ada|Ada');
    await t.enterText(find.byType(TextField), 'ada');
    await t.pump();
    await t.tap(find.byType(FilledButton));
    await t.pump(const Duration(seconds: 7));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('This name is already taken.'), findsOneWidget);
    await shot(t, 'taken');
    app.engine.dispose();
  });

  testWidgets('a chosen photo becomes a small square and shows', (t) async {
    final app = make();
    await t.runAsync(() async {
      final png = await App.squareFace(
        File('assets/icons/photo.png').readAsBytesSync(),
      );
      expect(ByteData.sublistView(png).getUint32(16), 224);
      expect(ByteData.sublistView(png).getUint32(20), 224);
      app.engine.setFace(
        await App.squareFace(
          File(
            'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
          ).readAsBytesSync(),
        ),
      );
      // Load it before the fake clock takes over, or it never finishes.
      final loaded = Completer<void>();
      FileImage(File(app.engine.myFace!))
          .resolve(ImageConfiguration.empty)
          .addListener(ImageStreamListener((_, _) => loaded.complete()));
      await loaded.future;
    });
    expect(File(app.engine.myFace!).lengthSync(), lessThan(400000));
    await show(t, app, 'en');
    await shot(t, 'photo');
    app.engine.dispose();
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('settings preview a photo before saving it', (t) async {
    final app = make();
    late Uint8List png;
    await t.runAsync(() async {
      png = await App.squareFace(
        File(
          'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
        ).readAsBytesSync(),
      );
      final loaded = Completer<void>();
      MemoryImage(png)
          .resolve(ImageConfiguration.empty)
          .addListener(ImageStreamListener((_, _) => loaded.complete()));
      await loaded.future;
    });
    var asked = 0;
    app.choosePhoto = () async {
      asked++;
      return png;
    };
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await show(t, app, 'en');
    await t.tap(find.byTooltip('Settings'));
    await settle();
    expect(asked, 0);
    expect(find.text('Deniz'), findsOneWidget);
    await shot(t, 'profile');
    await t.tap(find.text('Photo'));
    await settle();
    expect(app.engine.face, '');
    await shot(t, 'preview');
    await t.tap(find.text('Cancel'));
    await settle();
    expect(app.engine.face, '');
    expect(find.text('Save'), findsNothing);
    await t.tap(find.text('Photo'));
    await settle();
    await t.tap(find.text('Save'));
    await settle();
    expect(File(app.engine.myFace!).readAsBytesSync(), png);
    await t.tap(find.text('Ringtone'));
    await settle();
    expect(app.engine.isOn(Option.ringtone), false);
    expect(app.engine.isOn(Option.messageSound), true);
    await shot(t, 'settings');
    final again = Engine(Store(dir), FakeRadio(Air(), 'z'));
    expect(again.isOn(Option.ringtone), false);
    again.dispose();
    app.engine.dispose();
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('chats, nearby, chat and call', (t) async {
    final app = make();
    await show(t, app, 'en');
    expect(find.text('Ada'), findsOneWidget);
    expect(find.text('Missed call'), findsOneWidget);
    await shot(t, 'chats');
    await t.tap(find.text('Nearby').last);
    await t.pump(const Duration(milliseconds: 900));
    expect(find.text('Tap to scan'), findsOneWidget);
    await shot(t, 'idle');
    await app.engine.setScanning(true);
    await t.pump(const Duration(milliseconds: 900));
    expect(find.text('Stop scanning'), findsOneWidget);
    await t.pump(const Duration(seconds: 58));
    expect(find.text('No one found'), findsNothing);
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(find.text('No one found'), findsOneWidget);
    expect(find.text('Tap to scan'), findsOneWidget);
    await shot(t, 'nobody');
    await app.engine.setScanning(true);
    app.engine.found('x', '$ada|Ada');
    app.engine.found('y', '$emre|Emre');
    await t.pump();
    await shot(t, 'nearby');
    await t.tap(find.text('Ada'));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Sending you the tickets now'), findsOneWidget);
    await shot(t, 'chat');
    await t.longPress(find.text('Sending you the tickets now'));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Delete for everyone'), findsOneWidget);
    await shot(t, 'options');
    await t.tap(find.text('Reply'));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await shot(t, 'reply');
    await t.enterText(find.byType(TextField), 'See you there');
    await t.pump();
    await t.tap(find.byTooltip('Message').last);
    await t.pump();
    expect(app.engine.messages(ada).last.text, 'See you there');
    expect(app.engine.messages(ada).last.quote, 'Sending you the tickets now');
    Future<void> choose(String item) async {
      await t.tap(find.byType(PopupMenuButton<String>));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      if (item == 'Block') await shot(t, 'menu');
      await t.tap(find.text(item).last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
    }

    await choose('Block');
    await t.tap(find.widgetWithText(TextButton, 'Block'));
    await t.pump(const Duration(milliseconds: 500));
    expect(app.engine.isBlocked(ada), true);
    expect(find.byType(TextField), findsNothing);
    await t.tap(find.text('Unblock'));
    await t.pump();
    expect(app.engine.isBlocked(ada), false);
    await choose('Clear chat');
    await t.tap(find.widgetWithText(TextButton, 'Clear chat'));
    await t.pump(const Duration(milliseconds: 500));
    expect(app.engine.messages(ada), isEmpty);
    app.engine.call = Call(ada, 'c', CallState.incoming, mine: false);
    app.engine.onChange();
    await t.pump();
    await shot(t, 'ringing');
    app.engine.call!
      ..state = CallState.active
      ..since = DateTime.now().subtract(const Duration(seconds: 73));
    await t.pump(const Duration(seconds: 1));
    await shot(t, 'call');
    app.engine.call = null;
    app.engine.dispose();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 20));
  });

  testWidgets('bluetooth off says how to turn it on', (t) async {
    final app = make()..ready = Ready.bluetoothOff;
    await show(t, app, 'tr');
    expect(find.text('Bluetooth kapalı'), findsOneWidget);
    expect(find.text('Bluetooth’u açmak için tıkla'), findsOneWidget);
    await shot(t, 'bluetooth');
    app.engine.dispose();
  });

  testWidgets('SOS asks first, sends, and shows others', (t) async {
    final app = make();
    app.checkBluetooth = false;
    await show(t, app, 'en');
    await t.tap(find.text('Nearby').last);
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.widgetWithText(OutlinedButton, 'SOS'));
    await t.pump(const Duration(milliseconds: 500));
    expect(app.engine.sos, false);
    await shot(t, 'sos_ask');
    await t.tap(find.widgetWithText(TextButton, 'SOS'));
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 500));
    expect(app.engine.sos, true);
    final other = Engine(
      Store(Directory('${dir.path}/o')),
      FakeRadio(Air(), 'o'),
    )..claimName('Zeynep');
    app.engine.heardSos(other.sosData(), -70);
    await t.pump();
    expect(find.text('SOS: Zeynep'), findsOneWidget);
    await shot(t, 'sos');
    await t.tap(find.text('Cancel'));
    await t.pump();
    expect(app.engine.sos, false);
    other.dispose();
    app.engine.dispose();
  });

  testWidgets('right to left', (t) async {
    final app = make();
    await show(t, app, 'ar');
    expect(
      Directionality.of(t.element(find.byType(ListView))),
      TextDirection.rtl,
    );
    app.engine.dispose();
  });

  test('the sounds are in the app', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final n in ['ring', 'ringback', 'message']) {
      final d = await rootBundle.load('assets/sounds/$n.ogg');
      expect(d.lengthInBytes, greaterThan(3000));
    }
  });

  testWidgets('every language fits on a small phone', (t) async {
    final app = make();
    final empty = Directory('${dir.path}/new');
    final fresh = App(Engine(Store(empty), FakeRadio(Air(), 'n')));
    for (final l in S.supported) {
      t.view.physicalSize = const Size(720, 1280);
      t.view.devicePixelRatio = 2;
      await t.pumpWidget(BluviaApp(fresh, key: UniqueKey(), locale: l));
      await t.pump();
      expect(find.text(S.forLocale(l).nameFixed), findsOneWidget, reason: '$l');
      expect(t.takeException(), null, reason: '$l');
      for (final ready in [
        Ready.on,
        Ready.needsPermission,
        Ready.bluetoothOff,
      ]) {
        app.ready = ready;
        t.view.physicalSize = const Size(720, 1280);
        t.view.devicePixelRatio = 2;
        await t.pumpWidget(BluviaApp(app, key: UniqueKey(), locale: l));
        await t.pump();
        expect(find.text(S.forLocale(l).chats), findsWidgets, reason: '$l');
        expect(t.takeException(), null, reason: '$l');
        await t.tap(find.byType(NavigationDestination).last);
        await t.pump();
        expect(
          find.text(S.forLocale(l).tapToScan),
          findsOneWidget,
          reason: '$l',
        );
        expect(t.takeException(), null, reason: '$l');
      }
    }
    t.view.reset();
    for (final l in S.supported) {
      await t.pumpWidget(BluviaApp(app, key: UniqueKey(), locale: l));
      await t.pump();
      await t.tap(find.byTooltip(S.forLocale(l).settings));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.text(S.forLocale(l).vibration), findsOneWidget, reason: '$l');
      expect(t.takeException(), null, reason: '$l');
    }
    fresh.engine.dispose();
    app.engine.dispose();
  });

  test('the phone decides the language', () {
    String pick(List<Locale> l) => S.resolve(l).toLanguageTag();
    expect(pick([const Locale('tr', 'TR')]), 'tr');
    expect(pick([const Locale('zh', 'TW')]), 'zh-Hant');
    expect(pick([const Locale('zh', 'CN')]), 'zh');
    expect(pick([const Locale('xx'), const Locale('de')]), 'de');
    expect(pick([const Locale('xx')]), 'en');
    expect(
      S.forLocale(const Locale('no')).chats,
      S.forLocale(const Locale('nb')).chats,
    );
  });
}
