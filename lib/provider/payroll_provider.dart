import 'package:trueroot_attendance/data/models/api_response.dart';
import 'package:trueroot_attendance/data/repositories/payroll_repository.dart';
import 'package:trueroot_attendance/provider/api_provider_base.dart';

class PayrollProvider extends ApiProviderBase {
  PayrollProvider({PayrollRepository? repository})
    : _repository = repository ?? PayrollRepository();

  final PayrollRepository _repository;

  Future<ApiResponse<dynamic>?> fetchPayslips() {
    return runApiRequest(_repository.listPayslips);
  }

  Future<ApiResponse<dynamic>?> fetchPayslip(String payslipId) {
    return runApiRequest(() => _repository.getPayslip(payslipId));
  }
}
