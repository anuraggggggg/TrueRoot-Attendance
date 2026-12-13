import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:trueroot_attendance/services/device_identity_service.dart';

typedef NotificationTapCallback = void Function(Map<String, dynamic> data);
typedef DeviceTokenCallback =
    Future<void> Function(Map<String, dynamic> registration);
typedef UnregisterDeviceTokenCallback = Future<void> Function(String token);

class PushNotificationService {
  PushNotificationService._();

  static final PushNotificationService instance = PushNotificationService._();

  static final AndroidNotificationChannel _androidChannel =
      AndroidNotificationChannel(
        'trueroot_alerts_v2',
        'TrueRoot Attendance alerts',
        description:
            'Notifications about attendance, shifts, leaves, holidays, and payslips.',
        importance: Importance.max,
        playSound: true,
        sound: const RawResourceAndroidNotificationSound('trueroot_alert'),
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 220, 100, 160]),
      );

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  DeviceTokenCallback? _registerToken;
  StreamSubscription<String>? _tokenRefreshSubscription;
  bool _initialized = false;
  final Set<String> _handledTapIds = <String>{};

  Future<void> handleBackgroundMessage(RemoteMessage message) async {
    if (!Platform.isAndroid && message.notification != null) return;
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_notification'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );
    await _localNotifications.initialize(settings: settings);
    await _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_androidChannel);

    final replacesSystemNotification = message.notification != null;
    if (replacesSystemNotification) {
      final removed = await _removeSystemRenderedNotification(message);
      if (!removed) return;
    }
    await _showForegroundNotification(
      message,
      playSound: !replacesSystemNotification,
    );
  }

  Future<bool> _removeSystemRenderedNotification(RemoteMessage message) async {
    final androidNotifications = _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (androidNotifications == null) return false;

    final expectedTitle = message.notification?.title;
    final expectedBody = message.notification?.body;
    for (var attempt = 0; attempt < 12; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final active = await androidNotifications.getActiveNotifications();
      for (final notification in active) {
        final tag = notification.tag;
        if (tag == null || !tag.startsWith('FCM-Notification:')) continue;
        if (expectedTitle != null && notification.title != expectedTitle) {
          continue;
        }
        if (expectedBody != null && notification.body != expectedBody) continue;
        final id = notification.id;
        if (id == null) continue;
        await androidNotifications.cancel(id: id, tag: tag);
        return true;
      }
    }
    return false;
  }

  Future<void> initialize({required NotificationTapCallback onTap}) async {
    if (_initialized) return;
    _initialized = true;

    const initializationSettings = InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_notification'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );
    await _localNotifications.initialize(
      settings: initializationSettings,
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload == null || payload.isEmpty) {
          onTap(const {});
          return;
        }
        try {
          final decoded = jsonDecode(payload);
          _dispatchTap(
            onTap,
            decoded is Map<String, dynamic> ? decoded : const {},
          );
        } on FormatException {
          _dispatchTap(onTap, const {});
        }
      },
    );

    final launchDetails = await _localNotifications
        .getNotificationAppLaunchDetails();
    final launchResponse = launchDetails?.notificationResponse;
    if (launchDetails?.didNotificationLaunchApp == true &&
        launchResponse?.payload?.isNotEmpty == true) {
      try {
        final decoded = jsonDecode(launchResponse!.payload!);
        if (decoded is Map) {
          _dispatchTap(onTap, Map<String, dynamic>.from(decoded));
        }
      } on FormatException {
        _dispatchTap(onTap, const {});
      }
    }

    await _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_androidChannel);

    await _messaging.setForegroundNotificationPresentationOptions(
      alert: false,
      badge: true,
      sound: false,
    );

    FirebaseMessaging.onMessage.listen(_showForegroundNotification);
    FirebaseMessaging.onMessageOpenedApp.listen(
      (message) => _dispatchTap(onTap, _payloadFor(message)),
    );

    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      _dispatchTap(onTap, _payloadFor(initialMessage));
    }
  }

  /// Registers the FCM token with the backend without prompting again if
  /// permission has already been handled during onboarding.
  Future<NotificationSettings> registerTokenIfAuthorized({
    required DeviceTokenCallback registerToken,
    bool requestIfNotDetermined = false,
  }) async {
    _registerToken = registerToken;
    var settings = await _messaging.getNotificationSettings();

    if (requestIfNotDetermined &&
        settings.authorizationStatus == AuthorizationStatus.notDetermined) {
      await _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      await _localNotifications
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
      settings = await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
    }

    if (settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional) {
      await _registerCurrentToken();
      // ignore: deprecated_member_use
      _tokenRefreshSubscription ??= _messaging.onTokenRefresh.listen(
        (token) async => _sendTokenToBackend(token),
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('Unable to refresh notification token: $error');
        },
      );
    }
    return settings;
  }

  Future<void> _registerCurrentToken() async {
    try {
      if (Platform.isIOS) {
        String? apnsToken = await _messaging.getAPNSToken();
        for (var attempt = 0; apnsToken == null && attempt < 5; attempt++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          apnsToken = await _messaging.getAPNSToken();
        }
        if (apnsToken == null) return;
      }

      String? token;
      for (var attempt = 0; attempt < 5; attempt++) {
        try {
          // ignore: deprecated_member_use
          token = await _messaging.getToken();
          if (token != null && token.isNotEmpty) break;
        } catch (_) {
          if (attempt == 4) rethrow;
          await Future<void>.delayed(Duration(seconds: attempt + 1));
        }
      }

      if (token != null && token.isNotEmpty) {
        await _sendTokenToBackend(token);
      }
    } catch (error) {
      debugPrint('Unable to obtain notification token: $error');
    }
  }

  Future<void> _sendTokenToBackend(String token) async {
    final registerToken = _registerToken;
    if (registerToken == null) return;
    try {
      final identity = await DeviceIdentityService.instance.getIdentity();
      await registerToken({
        'token': token,
        'platform': identity.platform,
        'deviceId': identity.deviceId,
        'deviceName': identity.deviceName,
        'appVersion': identity.appVersion,
      });
    } catch (error) {
      debugPrint('Unable to register notification token: $error');
    }
  }

  Future<void> unregisterToken({
    required UnregisterDeviceTokenCallback unregisterToken,
  }) async {
    try {
      // ignore: deprecated_member_use
      final token = await _messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await unregisterToken(token);
      }
    } catch (error) {
      debugPrint('Unable to unregister notification token: $error');
    } finally {
      try {
        // ignore: deprecated_member_use
        await _messaging.deleteToken();
      } catch (_) {}
      await _tokenRefreshSubscription?.cancel();
      _tokenRefreshSubscription = null;
      _registerToken = null;
    }
  }

  Future<void> _showForegroundNotification(
    RemoteMessage message, {
    bool playSound = true,
  }) async {
    final title = _notificationTitle(message);
    final body = _notificationBody(message);
    if (title == null && body == null && message.data.isEmpty) return;

    final payload = _payloadFor(message);
    final notificationImage = await _downloadNotificationImage(message);

    await _localNotifications.show(
      id:
          message.messageId?.hashCode ??
          DateTime.now().millisecondsSinceEpoch.remainder(1 << 31),
      title: title ?? 'TrueRoot Attendance',
      body: body ?? 'Tap to view notification details.',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'trueroot_alerts_v2',
          'TrueRoot Attendance alerts',
          channelDescription:
              'Notifications about attendance, shifts, leaves, holidays, and payslips.',
          importance: Importance.max,
          priority: Priority.high,
          icon: '@drawable/ic_notification',
          playSound: playSound,
          sound: playSound
              ? const RawResourceAndroidNotificationSound('trueroot_alert')
              : null,
          enableVibration: playSound,
          vibrationPattern: playSound
              ? Int64List.fromList([0, 220, 100, 160])
              : null,
          styleInformation: notificationImage == null
              ? null
              : BigPictureStyleInformation(
                  notificationImage,
                  contentTitle: title ?? 'TrueRoot Attendance',
                  summaryText: body,
                  hideExpandedLargeIcon: false,
                ),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          sound: 'trueroot_alert.aiff',
        ),
      ),
      payload: jsonEncode(payload),
    );
  }

  String? _notificationTitle(RemoteMessage message) {
    return message.notification?.title ??
        _firstStringValue(message.data, const [
          'title',
          'notificationTitle',
          'notification_title',
          'subject',
          'heading',
        ]) ??
        _firstDetailsStringValue(message.data, const [
          'title',
          'notificationTitle',
          'notification_title',
          'subject',
          'heading',
        ]);
  }

  String? _notificationBody(RemoteMessage message) {
    return message.notification?.body ??
        _firstStringValue(message.data, const [
          'body',
          'message',
          'description',
          'content',
          'text',
          'notificationBody',
          'notification_body',
        ]) ??
        _firstDetailsStringValue(message.data, const [
          'body',
          'message',
          'description',
          'content',
          'text',
          'notificationBody',
          'notification_body',
        ]);
  }

  Future<ByteArrayAndroidBitmap?> _downloadNotificationImage(
    RemoteMessage message,
  ) async {
    if (!Platform.isAndroid) return null;
    final imageUrl = _notificationImageUrl(message);
    if (imageUrl == null) return null;
    try {
      final response = await http
          .get(Uri.parse(imageUrl))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          response.bodyBytes.isNotEmpty) {
        return ByteArrayAndroidBitmap(response.bodyBytes);
      }
    } catch (_) {}
    return null;
  }

  String? _notificationImageUrl(RemoteMessage message) {
    final nativeUrl =
        message.notification?.android?.imageUrl ??
        message.notification?.apple?.imageUrl;
    if (_isHttpUrl(nativeUrl)) return nativeUrl!.trim();

    for (final key in const [
      'imageUrl',
      'image_url',
      'image',
      'picture',
      'pictureUrl',
      'picture_url',
    ]) {
      final value = _stringValue(message.data, key);
      if (_isHttpUrl(value)) return value!.trim();
    }
    return null;
  }

  bool _isHttpUrl(String? value) {
    if (value == null || value.trim().isEmpty) return false;
    final uri = Uri.tryParse(value.trim());
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }

  Map<String, dynamic> _payloadFor(RemoteMessage message) {
    return <String, dynamic>{
      ...message.data,
      if (message.messageId != null) '_fcmMessageId': message.messageId,
      if (message.notification?.title != null)
        '_notificationTitle': message.notification!.title,
      if (message.notification?.body != null)
        '_notificationBody': message.notification!.body,
    };
  }

  void _dispatchTap(NotificationTapCallback onTap, Map<String, dynamic> data) {
    final id =
        _stringValue(data, '_fcmMessageId') ??
        _stringValue(data, 'messageId') ??
        _stringValue(data, 'notificationId');
    if (id != null && !_handledTapIds.add(id)) return;
    onTap(data);
  }

  String? _firstStringValue(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = _stringValue(data, key);
      if (value != null) return value;
    }
    return null;
  }

  String? _firstDetailsStringValue(
    Map<String, dynamic> data,
    List<String> keys,
  ) {
    final details = data['details'];
    Map<String, dynamic>? detailsMap;
    if (details is Map) {
      detailsMap = Map<String, dynamic>.from(details);
    } else if (details is String) {
      try {
        final decoded = jsonDecode(details);
        if (decoded is Map) detailsMap = Map<String, dynamic>.from(decoded);
      } on FormatException {
        return null;
      }
    }
    if (detailsMap == null) return null;
    return _firstStringValue(detailsMap, keys);
  }

  String? _stringValue(Map<String, dynamic> data, String key) {
    final value = data[key]?.toString().trim();
    return value == null || value.isEmpty ? null : value;
  }
}
