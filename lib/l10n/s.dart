import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'strings.dart';

/// The app speaks the phone's language. Norwegian and Tagalog have two codes
/// each; anything we have no words for falls back to English.
class S {
  S._(this._s);
  final List<String> _s;

  static const _same = {'no': 'nb', 'tl': 'fil'};
  static S current = S._of('en');
  static S of(BuildContext context) => Localizations.of<S>(context, S)!;
  static S _of(String key) => S._(translations[key]!.split('|'));

  static const delegate = _Delegate();
  static final supported = [
    for (final k in [...translations.keys, ..._same.keys])
      k == 'zh_Hant'
          ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')
          : Locale(k),
  ];

  static Locale resolve(List<Locale>? wanted) {
    for (final l in wanted ?? const <Locale>[]) {
      if (l.languageCode == 'zh') {
        final hant =
            l.scriptCode == 'Hant' ||
            (l.scriptCode == null &&
                {'TW', 'HK', 'MO'}.contains(l.countryCode));
        return hant
            ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')
            : const Locale('zh');
      }
      final k = _same[l.languageCode] ?? l.languageCode;
      if (translations.containsKey(k)) return Locale(l.languageCode);
    }
    return const Locale('en');
  }

  static S forLocale(Locale l) => l.scriptCode == 'Hant'
      ? _of('zh_Hant')
      : _of(_same[l.languageCode] ?? l.languageCode);

  String get chats => _s[0];
  String get nearby => _s[1];
  String get message => _s[2];
  String get photo => _s[3];
  String get video => _s[4];
  String get file => _s[5];
  String get voiceCall => _s[6];
  String get missedCall => _s[7];
  String get calling => _s[8];
  String get incomingCall => _s[9];
  String get connected => _s[10];
  String get notNearby => _s[11];
  String get connecting => _s[12];
  String get searching => _s[13];
  String get searchingHint => _s[14];
  String get noChats => _s[15];
  String get noChatsHint => _s[16];
  String get yourName => _s[17];
  String get welcome => _s[18];
  String get permissions => _s[19];
  String get allow => _s[20];
  String get bluetoothOff => _s[21];
  String get locationOff => _s[22];
  String get retry => _s[23];
  String get mute => _s[24];
  String get speaker => _s[25];
  String get end => _s[26];
  String get accept => _s[27];
  String get decline => _s[28];
  String get cantOpen => _s[29];
  String get nameFixed => _s[30];
  String get nameTaken => _s[31];
  String get turnOnBluetooth => _s[32];
  String get tapToScan => _s[33];
  String get stopScan => _s[34];
  String get settings => _s[35];
  String get notificationSound => _s[36];
  String get ringtone => _s[37];
  String get vibration => _s[38];
  String get noOneFound => _s[39];
  String get clearChat => _s[40];
  String get block => _s[41];
  String get unblock => _s[42];
  String get deleteForEveryone => _s[43];
  String get messageDeleted => _s[44];
  String get reply => _s[45];
  String get forward => _s[46];
  String get voiceMessage => _s[47];
  String get typing => _s[48];
  String get sosHint => _s[49];
  String get needsHelp => _s[50];
}

class _Delegate extends LocalizationsDelegate<S> {
  const _Delegate();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<S> load(Locale locale) =>
      SynchronousFuture(S.current = S.forLocale(locale));
  @override
  bool shouldReload(_Delegate old) => false;
}

/// Flutter lacks iOS-style texts for a few languages (Pashto among them).
class CupertinoFallback extends LocalizationsDelegate<CupertinoLocalizations> {
  const CupertinoFallback();
  @override
  bool isSupported(Locale locale) =>
      !GlobalCupertinoLocalizations.delegate.isSupported(locale);
  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      DefaultCupertinoLocalizations.load(locale);
  @override
  bool shouldReload(CupertinoFallback old) => false;
}
