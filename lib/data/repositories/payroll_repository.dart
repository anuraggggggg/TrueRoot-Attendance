import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/models/api_response.dart';

class PayrollRepository {
  PayrollRepository({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient();

  final ApiClient _apiClient;

  Future<ApiResponse<dynamic>> listPayslips() {
    return _apiClient.get('/payslips');
  }

  Future<ApiResponse<dynamic>> getPayslip(String payslipId) {
    return _apiClient.get('/payslips/$payslipId');
  }
}
