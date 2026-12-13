import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/models/api_response.dart';
import 'package:trueroot_attendance/services/attendance_location_service.dart';

class AttendanceRepository {
  AttendanceRepository({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient();

  final ApiClient _apiClient;

  Future<ApiResponse<dynamic>> listAttendance({
    String? employeeId,
    String? dateFrom,
    String? dateTo,
    int page = 1,
    int limit = 10,
  }) {
    return _apiClient.get(
      '/attendance',
      queryParameters: {
        'employeeId': employeeId,
        'dateFrom': dateFrom,
        'dateTo': dateTo,
        'page': page,
        'limit': limit,
      },
    );
  }

  Future<ApiResponse<dynamic>> todayAttendance() {
    return _apiClient.get(
      '/attendance/today',
      queryParameters: {'_ts': DateTime.now().millisecondsSinceEpoch},
      headers: const {
        'Cache-Control': 'no-cache, no-store, must-revalidate',
        'Pragma': 'no-cache',
      },
    );
  }

  Future<ApiResponse<dynamic>> monthlyAttendance({
    required String employeeId,
    required int month,
    required int year,
  }) {
    return _apiClient.get(
      '/attendance',
      queryParameters: {
        'employeeId': employeeId,
        'month': month,
        'year': year,
        '_ts': DateTime.now().millisecondsSinceEpoch,
      },
      headers: const {
        'Cache-Control': 'no-cache, no-store, must-revalidate',
        'Pragma': 'no-cache',
      },
    );
  }

  Future<ApiResponse<dynamic>> attendanceReportPdf({
    String? employeeId,
    required int month,
    required int year,
  }) {
    return _apiClient.get(
      '/attendance/report.pdf',
      queryParameters: {'employeeId': employeeId, 'month': month, 'year': year},
    );
  }

  Future<ApiResponse<dynamic>> punchIn({
    String? checkInImageUrl,
    AttendancePunchLocation? checkInLocation,
    String? note,
  }) {
    return _apiClient.post(
      '/attendance/punch-in',
      body: {
        'checkInImageUrl': ?checkInImageUrl,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        if (checkInLocation != null) ...checkInLocation.toPunchInPayload(),
      },
    );
  }

  Future<ApiResponse<dynamic>> punchOut({
    String? checkOutImageUrl,
    AttendancePunchLocation? checkOutLocation,
    String? note,
  }) {
    return _apiClient.post(
      '/attendance/punch-out',
      body: {
        'checkOutImageUrl': ?checkOutImageUrl,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        if (checkOutLocation != null) ...checkOutLocation.toPunchOutPayload(),
      },
    );
  }

  Future<ApiResponse<dynamic>> listShifts() {
    return _apiClient.get('/shifts');
  }

  Future<ApiResponse<dynamic>> listHolidays({required int year, int? month}) {
    return _apiClient.get(
      '/holidays',
      queryParameters: {'year': year, 'month': month},
    );
  }

  Future<ApiResponse<dynamic>> listLeaves({
    String? employeeId,
    String? status,
    String? dateFrom,
    String? dateTo,
  }) {
    return _apiClient.get(
      '/leaves',
      queryParameters: {
        'employeeId': employeeId,
        'status': status,
        'dateFrom': dateFrom,
        'dateTo': dateTo,
      },
    );
  }

  Future<ApiResponse<dynamic>> createLeave(Map<String, dynamic> body) {
    return _apiClient.post('/leaves', body: body);
  }

  Future<ApiResponse<dynamic>> cancelLeave(String leaveId) {
    return _apiClient.patch('/leaves/$leaveId/cancel');
  }
}
