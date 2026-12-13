// Placeholder Firebase configuration copied from d:\truerealty\lib\firebase_options.dart
// for com.truerootrealty.attendance.
// Replace by registering com.truerootrealty.attendance in your Firebase project
// and running `flutterfire configure`.
// ignore_for_file: type=lint
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError(
        'DefaultFirebaseOptions have not been configured for web.',
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyAXcuVyBWLAK1lDIxvZIBILEH30jHqCiEw',
    appId: '1:703088673886:android:f796793f4baea26afc60cf',
    messagingSenderId: '703088673886',
    projectId: 'realestatecrm-da93a',
    storageBucket: 'realestatecrm-da93a.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyDZ8N9chF30YCpt_vEsRtFORSy7CLHSjyE',
    appId: '1:703088673886:ios:4574d340d9842959fc60cf',
    messagingSenderId: '703088673886',
    projectId: 'realestatecrm-da93a',
    storageBucket: 'realestatecrm-da93a.firebasestorage.app',
    iosBundleId: 'com.truerootrealty.attendance',
  );
}
