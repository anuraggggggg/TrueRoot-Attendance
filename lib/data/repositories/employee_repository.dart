import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/models/api_response.dart';

class EmployeeRepository {
  EmployeeRepository({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient();

  final ApiClient _apiClient;

  Future<ApiResponse<dynamic>> currentEmployee() {
    return _apiClient.get(
      '/employees/me',
      queryParameters: {'_ts': DateTime.now().millisecondsSinceEpoch},
      headers: const {
        'Cache-Control': 'no-cache, no-store, must-revalidate',
        'Pragma': 'no-cache',
      },
    );
  }

  Future<ApiResponse<dynamic>> getEmployee(String employeeId) {
    return _apiClient.get(
      '/employees/$employeeId',
      queryParameters: {'_ts': DateTime.now().millisecondsSinceEpoch},
      headers: const {
        'Cache-Control': 'no-cache, no-store, must-revalidate',
        'Pragma': 'no-cache',
      },
    );
  }

  Future<ApiResponse<dynamic>> updateEmployee({
    required String employeeId,
    required Map<String, dynamic> body,
  }) {
    return _apiClient.patch('/employees/$employeeId', body: body);
  }
}
