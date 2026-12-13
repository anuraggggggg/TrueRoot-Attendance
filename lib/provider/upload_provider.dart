import 'package:trueroot_attendance/data/models/api_response.dart';
import 'package:trueroot_attendance/data/repositories/upload_repository.dart';
import 'package:trueroot_attendance/provider/api_provider_base.dart';

class UploadProvider extends ApiProviderBase {
  UploadProvider({UploadRepository? repository})
    : _repository = repository ?? UploadRepository();

  final UploadRepository _repository;

  Future<ApiResponse<dynamic>?> uploadImage(String filePath) {
    return runApiRequest(() => _repository.uploadImage(filePath));
  }
}
