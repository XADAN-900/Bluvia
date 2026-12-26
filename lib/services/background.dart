import 'dart:typed_data';

import 'package:flutter/material.dart' show Color;
import 'package:flutter_foreground_task/flutter_foreground_task.dart' as fg;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../l10n/s.dart';

/// Keeps the link alive behind other apps and raises notifications.
class Background {
  final _notes = FlutterLocalNotificationsPlugin();
  static const _callNote = 1;
  static const _blue = Color(0xFF2F7BFF);

  Future<void> init(void Function(String peer) onTap) async {
    fg.FlutterForegroundTask.init(
      androidNotificationOptions: fg.AndroidNotificationOptions(
        channelId: 'link',
        channelName: 'Bluvia',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const fg.IOSNotificationOptions(),
      foregroundTaskOptions: fg.ForegroundTaskOptions(
        eventAction: fg.ForegroundTaskEventAction.nothing(),
        allowAutoRestart: false,
        stopWithTask: true,
      ),
    );
    await _notes.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_note'),
      ),
      onDidReceiveNotificationResponse: (r) {
        if (r.payload != null) onTap(r.payload!);
      },
    );
  }

  /// Channels of earlier versions, whose sound could not be switched off.
  Future<void> dropOldChannels() async {
    final android = _notes
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    for (final id in ['messages', 'calls']) {
      await android?.deleteNotificationChannel(channelId: id);
    }
  }

  /// The microphone may only be used behind other apps while a call is on.
  Future<void> keepAlive({bool inCall = false}) async {
    await fg.FlutterForegroundTask.stopService();
    await fg.FlutterForegroundTask.startService(
      serviceId: 7,
      serviceTypes: [
        fg.ForegroundServiceTypes.connectedDevice,
        if (inCall) fg.ForegroundServiceTypes.microphone,
      ],
      notificationTitle: 'Bluvia',
      notificationText: inCall ? S.current.voiceCall : S.current.nearby,
    );
  }

  Future<void> message(
    String peer,
    String name,
    String text, {
    required bool vibrate,
  }) => _notes.show(
    id: peer.hashCode & 0x7ffffff | 0x100,
    title: name,
    body: text,
    payload: peer,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        vibrate ? 'messages_buzz' : 'messages_still',
        S.current.chats,
        playSound: false, // Sounds takes care of that
        enableVibration: vibrate,
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        color: _blue,
      ),
    ),
  );

  Future<void> sos(String who, String name) => _notes.show(
    id: who.hashCode & 0x7ffffff | 0x100,
    title: 'SOS: $name',
    body: S.current.needsHelp,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'sos',
        'SOS',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        color: const Color(0xFFFF4D5E),
        vibrationPattern: Int64List.fromList([0, 600, 200, 600, 200, 600]),
      ),
    ),
  );

  Future<void> clear(String peer) =>
      _notes.cancel(id: peer.hashCode & 0x7ffffff | 0x100);

  Future<void> ring(String peer, String name, {required bool vibrate}) =>
      _notes.show(
        id: _callNote,
        title: name,
        body: S.current.incomingCall,
        payload: peer,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            vibrate ? 'calls_buzz' : 'calls_still',
            S.current.incomingCall,
            playSound: false,
            enableVibration: vibrate,
            vibrationPattern: vibrate
                ? Int64List.fromList([0, 900, 1100])
                : null,
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.call,
            ongoing: true,
            autoCancel: false,
            color: _blue,
            additionalFlags: Int32List.fromList([4]), // keep buzzing
          ),
        ),
      );

  Future<void> stopRing() => _notes.cancel(id: _callNote);
}
