import 'package:trueroot_attendance/data/models/api_response.dart';
import 'package:trueroot_attendance/data/repositories/attendance_repository.dart';
import 'package:trueroot_attendance/provider/api_provider_base.dart';
import 'package:trueroot_attendance/services/attendance_location_service.dart';

class AttendanceProvider extends ApiProviderBase {
  AttendanceProvider({AttendanceRepository? repository})
    : _repository = repository ?? AttendanceRepository();

  final AttendanceRepository _repository;

  Future<ApiResponse<dynamic>?> fetchAttendance({
    String? employeeId,
    String? dateFrom,
    String? dateTo,
    int page = 1,
    int limit = 10,
  }) {
    return runApiRequest(
      () => _repository.listAttendance(
        employeeId: employeeId,
        dateFrom: dateFrom,
        dateTo: dateTo,
        page: page,
        limit: limit,
      ),
    );
  }

  Future<ApiResponse<dynamic>?> fetchTodayAttendance() {
    return runApiRequest(_repository.todayAttendance);
  }

  Future<ApiResponse<dynamic>?> fetchMonthlyAttendance({
    required String employeeId,
    required int month,
    required int year,
  }) {
    return runApiRequest(
      () => _repository.monthlyAttendance(
        employeeId: employeeId,
        month: month,
        year: year,
      ),
    );
  }

  Future<ApiResponse<dynamic>?> fetchAttendanceReportPdf({
    String? employeeId,
    required int month,
    required int year,
  }) {
    return runApiRequest(
      () => _repository.attendanceReportPdf(
        employeeId: employeeId,
        month: month,
        year: year,
      ),
    );
  }

  Future<ApiResponse<dynamic>?> punchIn({
    String? checkInImageUrl,
    AttendancePunchLocation? checkInLocation,
    String? note,
  }) {
    return runApiRequest(
      () => _repository.punchIn(
        checkInImageUrl: checkInImageUrl,
        checkInLocation: checkInLocation,
        note: note,
      ),
    );
  }

  Future<ApiResponse<dynamic>?> punchOut({
    String? checkOutImageUrl,
    AttendancePunchLocation? checkOutLocation,
    String? note,
  }) {
    return runApiRequest(
      () => _repository.punchOut(
        checkOutImageUrl: checkOutImageUrl,
        checkOutLocation: checkOutLocation,
        note: note,
      ),
    );
  }

  Future<ApiResponse<dynamic>?> fetchShifts() {
    return runApiRequest(_repository.listShifts);
  }

  Future<ApiResponse<dynamic>?> fetchHolidays({required int year, int? month}) {
    return runApiRequest(
      () => _repository.listHolidays(year: year, month: month),
    );
  }

  Future<ApiResponse<dynamic>?> fetchLeaves({
    String? employeeId,
    String? status,
    String? dateFrom,
    String? dateTo,
  }) {
    return runApiRequest(
      () => _repository.listLeaves(
        employeeId: employeeId,
        status: status,
        dateFrom: dateFrom,
        dateTo: dateTo,
      ),
    );
  }

  Future<ApiResponse<dynamic>?> createLeave(Map<String, dynamic> body) {
    return runApiRequest(() => _repository.createLeave(body));
  }

  Future<ApiResponse<dynamic>?> cancelLeave(String leaveId) {
    return runApiRequest(() => _repository.cancelLeave(leaveId));
  }
}
