enum ApiExceptionType {
  timeout,
  noInternet,
  badRequest,
  unauthorized,
  forbidden,
  notFound,
  conflict,
  server,
  badResponse,
  unexpected,
}

class ApiException implements Exception {
  const ApiException({
    required this.type,
    required this.message,
    this.statusCode,
    this.body,
    this.validationErrors = const <String>[],
  });

  final ApiExceptionType type;
  final String message;
  final int? statusCode;
  final Object? body;
  final List<String> validationErrors;

  bool get isBadRequest =>
      statusCode == 400 || type == ApiExceptionType.badRequest;

  bool get isUnauthorized =>
      statusCode == 401 || type == ApiExceptionType.unauthorized;

  bool get isForbidden =>
      statusCode == 403 || type == ApiExceptionType.forbidden;

  bool get isNotFound =>
      statusCode == 404 || type == ApiExceptionType.notFound;

  bool get isConflict =>
      statusCode == 409 || type == ApiExceptionType.conflict;

  bool get isRetryableNetworkOrServer =>
      type == ApiExceptionType.timeout ||
      type == ApiExceptionType.noInternet ||
      type == ApiExceptionType.server ||
      (statusCode != null && statusCode! >= 500);

  @override
  String toString() => message;
}
