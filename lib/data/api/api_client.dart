import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'package:trueroot_attendance/app_config.dart';
import 'package:trueroot_attendance/data/api/api_constants.dart';
import 'package:trueroot_attendance/data/api/api_debugger.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/models/api_response.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';

enum _TokenRefreshResult { refreshed, rejected, transientFailure }

class ApiClient {
  static final ValueNotifier<int> sessionExpiredNotifier = ValueNotifier<int>(
    0,
  );

  ApiClient({
    http.Client? httpClient,
    AuthTokenStore? tokenStore,
    String baseUrl = ApiConstants.baseUrl,
  }) : _httpClient = httpClient ?? http.Client(),
       _tokenStore = tokenStore ?? AuthTokenStore(),
       _baseUrl = _resolveBaseUrl(baseUrl);

  final http.Client _httpClient;
  final AuthTokenStore _tokenStore;
  final String _baseUrl;
  Future<_TokenRefreshResult>? _inFlightRefresh;

  Future<ApiResponse<dynamic>> get(
    String path, {
    Map<String, Object?>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = true,
  }) {
    return request(
      'GET',
      path,
      queryParameters: queryParameters,
      headers: headers,
      requiresAuth: requiresAuth,
    );
  }

  Future<ApiResponse<dynamic>> post(
    String path, {
    Object? body,
    Map<String, Object?>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = true,
  }) {
    return request(
      'POST',
      path,
      body: body,
      queryParameters: queryParameters,
      headers: headers,
      requiresAuth: requiresAuth,
    );
  }

  Future<ApiResponse<dynamic>> patch(
    String path, {
    Object? body,
    Map<String, Object?>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = true,
  }) {
    return request(
      'PATCH',
      path,
      body: body,
      queryParameters: queryParameters,
      headers: headers,
      requiresAuth: requiresAuth,
    );
  }

  Future<ApiResponse<dynamic>> delete(
    String path, {
    Object? body,
    Map<String, Object?>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = true,
  }) {
    return request(
      'DELETE',
      path,
      body: body,
      queryParameters: queryParameters,
      headers: headers,
      requiresAuth: requiresAuth,
    );
  }

  Future<ApiResponse<dynamic>> request(
    String method,
    String path, {
    Object? body,
    Map<String, Object?>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = true,
  }) async {
    final uri = _buildUri(path, queryParameters);
    final requestHeaders = await _buildHeaders(headers, requiresAuth);
    final stopwatch = Stopwatch()..start();

    ApiDebugger.logRequest(
      method: method,
      uri: uri,
      requiresAuth: requiresAuth,
      headers: requestHeaders,
      body: body,
    );

    try {
      var response = await _send(
        method,
        uri,
        requestHeaders,
        body,
      ).timeout(ApiConstants.requestTimeout);

      if (response.statusCode == HttpStatus.unauthorized &&
          requiresAuth &&
          path != '/auth/refresh') {
        final refreshResult = await _refreshAccessToken();
        if (refreshResult == _TokenRefreshResult.refreshed) {
          final retryHeaders = await _buildHeaders(headers, true);
          response = await _send(
            method,
            uri,
            retryHeaders,
            body,
          ).timeout(ApiConstants.requestTimeout);
          ApiDebugger.logResponse(
            method: method,
            uri: uri,
            statusCode: response.statusCode,
            duration: stopwatch.elapsed,
            isRetry: true,
          );
        }
        if (response.statusCode == HttpStatus.unauthorized &&
            refreshResult != _TokenRefreshResult.transientFailure) {
          await _expireSession();
        }
      } else if (response.statusCode == HttpStatus.unauthorized && requiresAuth) {
        await _expireSession();
      }
      stopwatch.stop();
      ApiDebugger.logResponse(
        method: method,
        uri: uri,
        statusCode: response.statusCode,
        duration: stopwatch.elapsed,
        responseBody: response.body,
      );
      return _parseResponse(response);
    } on TimeoutException catch (error) {
      stopwatch.stop();
      ApiDebugger.logTimeout(
        method: method,
        uri: uri,
        duration: stopwatch.elapsed,
        error: error,
      );
      throw ApiException(
        type: ApiExceptionType.timeout,
        message: 'Request timed out. Please check your internet connection.',
      );
    } on SocketException catch (error) {
      stopwatch.stop();
      ApiDebugger.logSocketError(
        method: method,
        uri: uri,
        duration: stopwatch.elapsed,
        error: error,
      );
      throw ApiException(
        type: ApiExceptionType.noInternet,
        message: 'Could not reach the server. Please check your connection.',
      );
    } on ApiException catch (error) {
      stopwatch.stop();
      if (error.isBadRequest) {
        ApiDebugger.logValidationError(
          method: method,
          uri: uri,
          message: error.message,
          validationErrors: error.validationErrors,
          errorBody: error.body,
        );
      } else {
        ApiDebugger.logApiError(
          method: method,
          uri: uri,
          duration: stopwatch.elapsed,
          statusCode: error.statusCode,
          message: error.message,
          errorBody: error.body,
        );
      }
      rethrow;
    } catch (error) {
      stopwatch.stop();
      ApiDebugger.logUnexpectedError(
        method: method,
        uri: uri,
        duration: stopwatch.elapsed,
        error: error,
      );
      throw ApiException(
        type: ApiExceptionType.unexpected,
        message: 'Unexpected API error: $error',
      );
    }
  }

  Future<ApiResponse<dynamic>> uploadFile(
    String path, {
    required String filePath,
    String fieldName = 'file',
    Map<String, Object?>? fields,
    Map<String, String>? headers,
    bool requiresAuth = true,
  }) async {
    final uri = _buildUri(path, null);
    final stopwatch = Stopwatch()..start();

    ApiDebugger.logUploadRequest(
      uri: uri,
      filePath: filePath,
      headers: headers,
      fields: fields,
    );

    try {
      var response = await _sendMultipart(
        uri: uri,
        filePath: filePath,
        fieldName: fieldName,
        fields: fields,
        headers: headers,
        requiresAuth: requiresAuth,
      );
      if (response.statusCode == HttpStatus.unauthorized && requiresAuth) {
        final refreshResult = await _refreshAccessToken();
        if (refreshResult == _TokenRefreshResult.refreshed) {
          response = await _sendMultipart(
            uri: uri,
            filePath: filePath,
            fieldName: fieldName,
            fields: fields,
            headers: headers,
            requiresAuth: true,
          );
          ApiDebugger.logResponse(
            method: 'POST',
            uri: uri,
            statusCode: response.statusCode,
            duration: stopwatch.elapsed,
            isRetry: true,
          );
        }
        if (response.statusCode == HttpStatus.unauthorized &&
            refreshResult != _TokenRefreshResult.transientFailure) {
          await _expireSession();
        }
      }
      stopwatch.stop();
      ApiDebugger.logResponse(
        method: 'POST',
        uri: uri,
        statusCode: response.statusCode,
        duration: stopwatch.elapsed,
        responseBody: response.body,
      );
      return _parseResponse(response);
    } on TimeoutException catch (error) {
      stopwatch.stop();
      ApiDebugger.logTimeout(
        method: 'POST',
        uri: uri,
        duration: stopwatch.elapsed,
        error: error,
      );
      throw ApiException(
        type: ApiExceptionType.timeout,
        message: 'Upload timed out. Please check your internet connection.',
      );
    } on SocketException catch (error) {
      stopwatch.stop();
      ApiDebugger.logSocketError(
        method: 'POST',
        uri: uri,
        duration: stopwatch.elapsed,
        error: error,
      );
      throw ApiException(
        type: ApiExceptionType.noInternet,
        message: 'Could not reach the server. Please check your connection.',
      );
    } on ApiException catch (error) {
      stopwatch.stop();
      ApiDebugger.logApiError(
        method: 'POST',
        uri: uri,
        duration: stopwatch.elapsed,
        statusCode: error.statusCode,
        message: error.message,
        errorBody: error.body,
      );
      rethrow;
    } catch (error) {
      stopwatch.stop();
      ApiDebugger.logUnexpectedError(
        method: 'POST',
        uri: uri,
        duration: stopwatch.elapsed,
        error: error,
      );
      throw ApiException(
        type: ApiExceptionType.unexpected,
        message: 'Unexpected upload error: $error',
      );
    }
  }

  Future<http.Response> _sendMultipart({
    required Uri uri,
    required String filePath,
    required String fieldName,
    required Map<String, Object?>? fields,
    required Map<String, String>? headers,
    required bool requiresAuth,
  }) async {
    final request = http.MultipartRequest('POST', uri);
    final requestHeaders = await _buildHeaders(headers, requiresAuth);
    requestHeaders.remove(HttpHeaders.contentTypeHeader);
    request.headers.addAll(requestHeaders);

    for (final entry in (fields ?? <String, Object?>{}).entries) {
      if (entry.value != null) {
        request.fields[entry.key] = entry.value.toString();
      }
    }
    request.files.add(
      await http.MultipartFile.fromPath(
        fieldName,
        filePath,
        contentType: _mediaTypeForFile(filePath),
      ),
    );
    final streamed = await request.send().timeout(ApiConstants.requestTimeout);
    return http.Response.fromStream(streamed);
  }

  MediaType _mediaTypeForFile(String filePath) {
    final normalizedPath = filePath.toLowerCase().split('?').first;
    if (normalizedPath.endsWith('.jpg') ||
        normalizedPath.endsWith('.jpeg') ||
        normalizedPath.endsWith('.jfif')) {
      return MediaType('image', 'jpeg');
    }
    if (normalizedPath.endsWith('.png')) {
      return MediaType('image', 'png');
    }
    if (normalizedPath.endsWith('.webp')) {
      return MediaType('image', 'webp');
    }
    if (normalizedPath.endsWith('.heic')) {
      return MediaType('image', 'heic');
    }
    if (normalizedPath.endsWith('.heif')) {
      return MediaType('image', 'heif');
    }
    if (normalizedPath.endsWith('.pdf')) {
      return MediaType('application', 'pdf');
    }
    return MediaType('application', 'octet-stream');
  }

  Future<http.Response> _send(
    String method,
    Uri uri,
    Map<String, String> headers,
    Object? body,
  ) {
    final encodedBody = body == null ? null : jsonEncode(body);
    switch (method) {
      case 'GET':
        return _httpClient.get(uri, headers: headers);
      case 'POST':
        return _httpClient.post(uri, headers: headers, body: encodedBody);
      case 'PATCH':
        return _httpClient.patch(uri, headers: headers, body: encodedBody);
      case 'DELETE':
        return _httpClient.delete(uri, headers: headers, body: encodedBody);
      default:
        throw ApiException(
          type: ApiExceptionType.unexpected,
          message: 'Unsupported HTTP method: $method',
        );
    }
  }

  Uri _buildUri(String path, Map<String, Object?>? queryParameters) {
    final configuredBaseUri = Uri.parse(_baseUrl);
    final baseUri = _resolveUriForRuntime(configuredBaseUri);
    final normalizedPath = path.startsWith('/') ? path.substring(1) : path;
    final basePath = baseUri.path.endsWith('/')
        ? baseUri.path.substring(0, baseUri.path.length - 1)
        : baseUri.path;

    return baseUri.replace(
      path: [if (basePath.isNotEmpty) basePath, normalizedPath].join('/'),
      queryParameters: _stringifyQuery(queryParameters),
    );
  }

  static String _resolveBaseUrl(String baseUrl) {
    var raw = baseUrl.trim();
    if (raw.isNotEmpty &&
        !raw.startsWith('http://') &&
        !raw.startsWith('https://')) {
      raw = 'https://$raw';
    }
    return _resolveUriForRuntime(Uri.parse(raw)).toString();
  }

  static Uri _resolveUriForRuntime(Uri uri) {
    final isLocalhost = uri.host == 'localhost' || uri.host == '127.0.0.1';
    if (isLocalhost) {
      return Uri.parse(ApiConstants.baseUrl);
    }
    return uri;
  }

  Future<Map<String, String>> _buildHeaders(
    Map<String, String>? headers,
    bool requiresAuth,
  ) async {
    final identity = await DeviceIdentityService.instance.getIdentity();
    final requestHeaders = <String, String>{
      HttpHeaders.acceptHeader: 'application/json',
      HttpHeaders.contentTypeHeader: 'application/json',
      'X-Client-App': AppConfig.clientAppHeader,
      'X-Device-Id': identity.deviceId,
      'X-Platform': identity.platform,
      'X-App-Version': identity.appVersion,
      ...?headers,
    };

    if (requiresAuth) {
      final token = await _tokenStore.getAccessToken();
      if (token != null && token.isNotEmpty) {
        requestHeaders[HttpHeaders.authorizationHeader] = 'Bearer $token';
      }

      final cookieHeader = await _tokenStore.getCookieHeader();
      if (cookieHeader != null && cookieHeader.isNotEmpty) {
        requestHeaders[HttpHeaders.cookieHeader] = cookieHeader;
      }
    }

    return requestHeaders;
  }

  Future<_TokenRefreshResult> _refreshAccessToken() async {
    final existing = _inFlightRefresh;
    if (existing != null) {
      return existing;
    }

    final refreshFuture = _performTokenRefresh();
    _inFlightRefresh = refreshFuture;
    try {
      return await refreshFuture;
    } finally {
      if (identical(_inFlightRefresh, refreshFuture)) {
        _inFlightRefresh = null;
      }
    }
  }

  Future<_TokenRefreshResult> _performTokenRefresh() async {
    final refreshToken = await _tokenStore.getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      await _tokenStore.clear();
      return _TokenRefreshResult.rejected;
    }

    final identity = await DeviceIdentityService.instance.getIdentity();
    final uri = _buildUri('/auth/refresh', null);
    final http.Response response;
    try {
      response = await _httpClient
          .post(
            uri,
            headers: {
              HttpHeaders.acceptHeader: 'application/json',
              HttpHeaders.contentTypeHeader: 'application/json',
              HttpHeaders.cookieHeader: 'refreshToken=$refreshToken',
              'X-Client-App': AppConfig.clientAppHeader,
              'X-Device-Id': identity.deviceId,
              'X-Platform': identity.platform,
              'X-App-Version': identity.appVersion,
            },
            body: jsonEncode({
              'refreshToken': refreshToken,
              'deviceId': identity.deviceId,
            }),
          )
          .timeout(ApiConstants.requestTimeout);
    } catch (_) {
      return _TokenRefreshResult.transientFailure;
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (response.statusCode == HttpStatus.unauthorized ||
          response.statusCode == HttpStatus.forbidden) {
        await _tokenStore.clear();
        return _TokenRefreshResult.rejected;
      }
      return _TokenRefreshResult.transientFailure;
    }

    final decoded = _decodeBody(response.body);
    final data = decoded is Map && decoded['data'] is Map
        ? Map<String, dynamic>.from(decoded['data'] as Map)
        : decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : const <String, dynamic>{};
    final setCookie = response.headers[HttpHeaders.setCookieHeader] ?? '';
    final accessToken =
        _firstString(data, const [
          'accessToken',
          'access_token',
          'token',
          'jwt',
        ]) ??
        _cookieValue(setCookie, 'accessToken');
    final nextRefreshToken =
        _firstString(data, const ['refreshToken', 'refresh_token']) ??
        _cookieValue(setCookie, 'refreshToken') ??
        refreshToken;

    if (accessToken == null || accessToken.isEmpty) {
      await _tokenStore.clear();
      return _TokenRefreshResult.rejected;
    }
    await _tokenStore.saveTokens(
      accessToken: accessToken,
      refreshToken: nextRefreshToken,
    );
    return _TokenRefreshResult.refreshed;
  }

  Future<void> _expireSession() async {
    await _tokenStore.clear();
    sessionExpiredNotifier.value++;
  }

  static String? _firstString(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key]?.toString().trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  static String? _cookieValue(String setCookie, String name) {
    final match = RegExp('(?:^|,?\\s*)$name=([^;]+)').firstMatch(setCookie);
    return match?.group(1);
  }

  Map<String, String>? _stringifyQuery(Map<String, Object?>? queryParameters) {
    if (queryParameters == null) {
      return null;
    }

    final entries = queryParameters.entries
        .where((entry) {
          final value = entry.value;
          return value != null && value.toString().isNotEmpty;
        })
        .map((entry) => MapEntry(entry.key, entry.value.toString()));

    final query = Map<String, String>.fromEntries(entries);
    return query.isEmpty ? null : query;
  }

  ApiResponse<dynamic> _parseResponse(http.Response response) {
    final decodedBody = _decodeBody(response.body);
    if ((response.statusCode >= 200 && response.statusCode < 300) ||
        response.statusCode == HttpStatus.notModified) {
      return ApiResponse<dynamic>(
        statusCode: response.statusCode,
        data: decodedBody,
        message: _readMessage(decodedBody),
        headers: response.headers,
      );
    }

    final validationErrors = response.statusCode == HttpStatus.badRequest
        ? _extractValidationErrors(decodedBody)
        : const <String>[];
    final baseMessage =
        _readMessage(decodedBody) ?? _defaultMessage(response.statusCode);
    final combinedMessage =
        (response.statusCode == HttpStatus.badRequest &&
            validationErrors.isNotEmpty)
        ? '$baseMessage (${validationErrors.join('; ')})'
        : baseMessage;

    throw ApiException(
      type: _exceptionType(response.statusCode),
      statusCode: response.statusCode,
      message: combinedMessage,
      body: decodedBody,
      validationErrors: validationErrors,
    );
  }

  List<String> _extractValidationErrors(Object? body) {
    if (body is! Map) return const <String>[];
    final map = Map<String, dynamic>.from(body);
    final result = <String>[];

    final rawErrors =
        map['errors'] ??
        map['fieldErrors'] ??
        map['validationErrors'] ??
        map['issues'] ??
        map['details'];
    if (rawErrors is List) {
      for (final entry in rawErrors) {
        if (entry is Map) {
          final entryMap = Map<String, dynamic>.from(entry);
          final field =
              (entryMap['field'] ?? entryMap['path'] ?? entryMap['param'])
                  ?.toString()
                  .trim();
          final msg =
              (entryMap['message'] ?? entryMap['msg'] ?? entryMap['error'])
                  ?.toString()
                  .trim();
          if (msg != null && msg.isNotEmpty) {
            result.add(
              field != null && field.isNotEmpty ? '$field: $msg' : msg,
            );
          }
        } else if (entry != null && entry.toString().trim().isNotEmpty) {
          result.add(entry.toString().trim());
        }
      }
    } else if (rawErrors is Map) {
      for (final entry in rawErrors.entries) {
        final key = entry.key.toString().trim();
        final value = entry.value;
        if (value is List) {
          for (final item in value) {
            final text = item?.toString().trim();
            if (text != null && text.isNotEmpty) {
              result.add('$key: $text');
            }
          }
        } else if (value != null && value.toString().trim().isNotEmpty) {
          result.add('$key: ${value.toString().trim()}');
        }
      }
    }

    return List.unmodifiable(result);
  }

  Object? _decodeBody(String body) {
    if (body.isEmpty) {
      return null;
    }

    try {
      return jsonDecode(body);
    } on FormatException {
      return body;
    }
  }

  String? _readMessage(Object? body) {
    if (body is Map<String, dynamic>) {
      final message = body['message'] ?? body['error'] ?? body['detail'];
      final text = message?.toString();
      if (text == null) return null;
      final normalized = text.toLowerCase();
      if (normalized.contains('insufficient') &&
          normalized.contains('module') &&
          normalized.contains('access')) {
        return 'Access denied. You are not allowed to access this module.';
      }
      return text;
    }
    return null;
  }

  ApiExceptionType _exceptionType(int statusCode) {
    switch (statusCode) {
      case 400:
        return ApiExceptionType.badRequest;
      case 401:
        return ApiExceptionType.unauthorized;
      case 403:
        return ApiExceptionType.forbidden;
      case 404:
        return ApiExceptionType.notFound;
      case 409:
        return ApiExceptionType.conflict;
    }

    if (statusCode >= 500) {
      return ApiExceptionType.server;
    }
    return ApiExceptionType.badResponse;
  }

  String _defaultMessage(int statusCode) {
    switch (statusCode) {
      case 400:
        return 'Validation failed. Please verify the calling request payload.';
      case 401:
        return 'Unauthorized. Please log in again.';
      case 403:
        return 'Access denied. You are not allowed to perform this action.';
      case 404:
        return 'Requested resource was not found.';
      case 409:
        return 'State conflict detected. Reconciling with server state.';
    }

    if (statusCode >= 500) {
      return 'Server error. Please try again later.';
    }
    return 'Request failed with status code $statusCode.';
  }
}
