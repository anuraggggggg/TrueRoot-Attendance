import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/models/api_response.dart';

class UploadRepository {
  UploadRepository({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient();

  final ApiClient _apiClient;

  Future<ApiResponse<dynamic>> uploadImage(String filePath) {
    return _apiClient.uploadFile('/uploads/images', filePath: filePath);
  }
}
