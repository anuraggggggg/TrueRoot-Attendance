import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/repositories/notification_repository.dart';
import 'package:trueroot_attendance/provider/notification_provider.dart';

class _FakeAuthTokenStore extends AuthTokenStore {
  @override
  Future<String?> getAccessToken() async => 'test-token';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'listNotifications strictly requests GET /api/notifications?category=attendance',
    () async {
      final recordedRequests = <http.Request>[];
      final mockClient = MockClient((request) async {
        recordedRequests.add(request);
        return http.Response(
          jsonEncode({'data': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: _FakeAuthTokenStore(),
        baseUrl: 'https://crm.truerootrealty.com/api',
      );
      final repository = NotificationRepository(apiClient: apiClient);

      await repository.listNotifications();

      expect(recordedRequests, hasLength(1));
      final request = recordedRequests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/notifications');
      expect(request.url.queryParameters['category'], 'attendance');
      expect(request.url.queryParameters['page'], '1');
      expect(request.url.queryParameters['limit'], '50');
      expect(request.url.queryParameters['unreadOnly'], 'false');
    },
  );

  test(
    'NotificationProvider.fetchNotifications preserves category=attendance with custom filters',
    () async {
      final recordedRequests = <http.Request>[];
      final mockClient = MockClient((request) async {
        recordedRequests.add(request);
        return http.Response(
          jsonEncode({'data': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: _FakeAuthTokenStore(),
        baseUrl: 'https://crm.truerootrealty.com/api',
      );
      final provider = NotificationProvider(
        repository: NotificationRepository(apiClient: apiClient),
      );

      await provider.fetchNotifications(limit: 200, unreadOnly: true);

      expect(recordedRequests, hasLength(1));
      final request = recordedRequests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/notifications');
      expect(request.url.queryParameters['category'], 'attendance');
      expect(request.url.queryParameters['page'], '1');
      expect(request.url.queryParameters['limit'], '200');
      expect(request.url.queryParameters['unreadOnly'], 'true');
    },
  );
}
