import 'package:trueroot_attendance/data/models/api_response.dart';
import 'package:trueroot_attendance/data/repositories/employee_repository.dart';
import 'package:trueroot_attendance/provider/api_provider_base.dart';

class EmployeeProvider extends ApiProviderBase {
  EmployeeProvider({EmployeeRepository? repository})
    : _repository = repository ?? EmployeeRepository();

  final EmployeeRepository _repository;
  Map<String, dynamic>? _currentEmployee;

  Map<String, dynamic>? get currentEmployee => _currentEmployee;

  Future<ApiResponse<dynamic>?> fetchCurrentEmployee() async {
    final response = await runApiRequest(_repository.currentEmployee);
    if (response?.data is Map) {
      final map = Map<String, dynamic>.from(response!.data as Map);
      _currentEmployee = map['data'] is Map
          ? Map<String, dynamic>.from(map['data'] as Map)
          : map;
      notifyListeners();
    }
    return response;
  }

  Future<ApiResponse<dynamic>?> fetchEmployee(String employeeId) {
    return runApiRequest(() => _repository.getEmployee(employeeId));
  }

  Future<ApiResponse<dynamic>?> updateEmployee({
    required String employeeId,
    required Map<String, dynamic> body,
  }) async {
    final response = await runApiRequest(
      () => _repository.updateEmployee(employeeId: employeeId, body: body),
    );
    if (response?.data is Map) {
      final map = Map<String, dynamic>.from(response!.data as Map);
      _currentEmployee = map['data'] is Map
          ? Map<String, dynamic>.from(map['data'] as Map)
          : map;
      notifyListeners();
    }
    return response;
  }
}
