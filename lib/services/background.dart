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
        android: AndroidInitializationSettings('@drawable/ic_note'),
      ),
      onDidReceiveNotificationResponse: (r) {
        if (r.payload != null) onTap(r.payload!);
      },
    );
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

  Future<void> message(String peer, String name, String text) => _notes.show(
    id: peer.hashCode & 0x7ffffff | 0x100,
    title: name,
    body: text,
    payload: peer,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'messages',
        S.current.chats,
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        color: _blue,
      ),
    ),
  );

  Future<void> clear(String peer) =>
      _notes.cancel(id: peer.hashCode & 0x7ffffff | 0x100);

  Future<void> ring(String peer, String name) => _notes.show(
    id: _callNote,
    title: name,
    body: S.current.incomingCall,
    payload: peer,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'calls',
        S.current.incomingCall,
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        ongoing: true,
        autoCancel: false,
        color: _blue,
        sound: const UriAndroidNotificationSound(
          'content://settings/system/ringtone',
        ),
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
        additionalFlags: Int32List.fromList([4]), // keep ringing
      ),
    ),
  );

  Future<void> stopRing() => _notes.cancel(id: _callNote);
}
