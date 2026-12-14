import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import 'admin_auth_service.dart';
import 'api_error.dart';

class AdminApiService {
  static Exception _responseError(http.Response response, String fallback) {
    dynamic data;
    try {
      data = jsonDecode(response.body);
    } on FormatException {
      /* Proxy response. */
    }
    return ApiError.fromResponse(data, statusCode: response.statusCode);
  }

  static Future<Map<String, dynamic>> getDashboardMetrics() async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final response = await http
        .get(
          Uri.parse('$origin/api/admin/dashboard'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load dashboard metrics (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<List<Map<String, dynamic>>> getDepartments({
    String? search,
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final query = (search != null && search.trim().isNotEmpty)
        ? '?q=${Uri.encodeComponent(search.trim())}'
        : '';
    final response = await http
        .get(
          Uri.parse('$origin/api/departments$query'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load departments (HTTP ${response.statusCode}).',
      );
    }

    final decoded = jsonDecode(response.body) as List<dynamic>;
    return decoded.map((e) => e as Map<String, dynamic>).toList();
  }

  static Future<Map<String, dynamic>> getDepartmentDetail(int id) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final response = await http
        .get(
          Uri.parse('$origin/api/departments/$id'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load department details (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> createDepartment({
    required String code,
    required String name,
    String? description,
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final response = await http
        .post(
          Uri.parse('$origin/api/departments'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode({
            'code': code.trim(),
            'name': name.trim(),
            'description': description?.trim(),
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to create department (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> updateDepartment({
    required int id,
    String? code,
    String? name,
    String? description,
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final body = <String, dynamic>{};
    if (code != null) body['code'] = code.trim();
    if (name != null) body['name'] = name.trim();
    if (description != null) body['description'] = description.trim();

    final response = await http
        .put(
          Uri.parse('$origin/api/departments/$id'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to update department (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<void> deleteDepartment(int id) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final response = await http
        .delete(
          Uri.parse('$origin/api/departments/$id'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to delete department (HTTP ${response.statusCode}).',
      );
    }
  }

  static Future<Map<String, dynamic>> getDepartmentReport({
    int? departmentId,
    String? startDate,
    String? endDate,
    int? userId,
    String? printerId,
    String? status,
    bool? isColor,
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final params = <String, String>{};
    if (departmentId != null) params['department_id'] = departmentId.toString();
    if (startDate != null) params['start_date'] = startDate;
    if (endDate != null) params['end_date'] = endDate;
    if (userId != null) params['user_id'] = userId.toString();
    if (printerId != null) params['printer_id'] = printerId;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (isColor != null) params['is_color'] = isColor.toString();

    final uri = Uri.parse('$origin/api/reports/department')
        .replace(queryParameters: params.isNotEmpty ? params : null);

    final response = await http
        .get(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to generate department report (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<List<Map<String, dynamic>>> getPrintersReport({
    int? departmentId,
    String? startDate,
    String? endDate,
    String? status,
    bool? isColor,
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final params = <String, String>{};
    if (departmentId != null) params['department_id'] = departmentId.toString();
    if (startDate != null) params['start_date'] = startDate;
    if (endDate != null) params['end_date'] = endDate;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (isColor != null) params['is_color'] = isColor.toString();

    final uri = Uri.parse('$origin/api/reports/printers')
        .replace(queryParameters: params.isNotEmpty ? params : null);

    final response = await http
        .get(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load printers report (HTTP ${response.statusCode}).',
      );
    }

    final list = jsonDecode(response.body) as List? ?? [];
    return list.map((e) => e as Map<String, dynamic>).toList();
  }

  static Future<Map<String, dynamic>> getPrinterSpecificReport({
    required String printerId,
    int? departmentId,
    String? startDate,
    String? endDate,
    String? status,
    bool? isColor,
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final params = <String, String>{};
    if (departmentId != null) params['department_id'] = departmentId.toString();
    if (startDate != null) params['start_date'] = startDate;
    if (endDate != null) params['end_date'] = endDate;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (isColor != null) params['is_color'] = isColor.toString();

    final uri = Uri.parse('$origin/api/reports/printers/$printerId')
        .replace(queryParameters: params.isNotEmpty ? params : null);

    final response = await http
        .get(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load printer report (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> getDetailedPrintJobs({
    String? period,
    int? departmentId,
    int? userId,
    String? printerId,
    String? status,
    bool? isColor,
    String? startDate,
    String? endDate,
    String? search,
    int page = 1,
    int pageSize = 20,
    String sortBy = 'created_at',
    String sortOrder = 'desc',
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final params = <String, String>{
      'page': page.toString(),
      'page_size': pageSize.toString(),
      'sort_by': sortBy,
      'sort_order': sortOrder,
    };
    if (departmentId != null) params['department_id'] = departmentId.toString();
    if (userId != null) params['user_id'] = userId.toString();
    if (printerId != null) params['printer_id'] = printerId;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (isColor != null) params['is_color'] = isColor.toString();
    if (startDate != null) params['start_date'] = startDate;
    if (endDate != null) params['end_date'] = endDate;
    if (search != null && search.trim().isNotEmpty) {
      params['search'] = search.trim();
    }
    if (period != null && period.isNotEmpty) params['period'] = period;

    final uri = Uri.parse('$origin/api/reports/jobs')
        .replace(queryParameters: params);

    final response = await http
        .get(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load print jobs (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> getPrintJobDetail(String jobId) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final response = await http
        .get(
          Uri.parse('$origin/api/reports/jobs/$jobId'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load job details (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<void> cancelQueuedJob(String jobId) async {
    final response = await http
        .post(
          Uri.parse('${ApiConfig.backendUrl}/api/admin/jobs/$jobId/cancel'),
          headers: await AdminAuthService.getAuthenticatedHeaders(),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode >= 400) {
      throw _responseError(response, 'Unable to cancel job.');
    }
  }

  static Future<Map<String, dynamic>> retryPrintJob(String jobId) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final response = await http
        .post(
          Uri.parse('$origin/api/admin/jobs/$jobId/retry'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to retry print job (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  // ----------------- PRINTER MANAGEMENT -----------------

  static Future<List<dynamic>> getPrinters() async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final response = await http
        .get(
          Uri.parse('$origin/api/admin/printers'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load printers (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as List<dynamic>;
  }

  static Future<Map<String, dynamic>> createPrinter(
    Map<String, dynamic> data,
  ) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .post(
          Uri.parse('$origin/api/admin/printers'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode(data),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      try {
        final err = jsonDecode(response.body);
        throw Exception(err['message'] ?? 'Failed to register printer.');
      } on FormatException {
        throw _responseError(response, 'Failed to register printer.');
      }
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> testPrinterConnection(String id) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .post(
          Uri.parse('$origin/api/admin/printers/$id/test-connection'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to test connection (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<void> deletePrinter(String id) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .delete(
          Uri.parse('$origin/api/admin/printers/$id'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      final err = jsonDecode(response.body);
      throw Exception(err['message'] ?? 'Failed to delete printer.');
    }
  }

  static Future<Map<String, dynamic>> updatePrinter(
    String id,
    Map<String, dynamic> data,
  ) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .patch(
          Uri.parse('$origin/api/admin/printers/$id'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode(data),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      try {
        final err = jsonDecode(response.body);
        throw Exception(err['message'] ?? 'Failed to update printer.');
      } on FormatException {
        throw _responseError(response, 'Failed to update printer.');
      }
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<List<dynamic>> getPrintAgents() async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .get(
          Uri.parse('$origin/api/admin/print-agents'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to load print agents.');
    }

    return jsonDecode(response.body) as List<dynamic>;
  }

  static Future<Map<String, dynamic>> createPrintAgent(
    Map<String, dynamic> data,
  ) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .post(
          Uri.parse('$origin/api/admin/print-agents'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode(data),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to register print agent.');
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> rotateAgentToken(String id) async {
    final response = await http
        .post(
          Uri.parse(
            '${ApiConfig.backendUrl}/api/admin/print-agents/${Uri.encodeComponent(id)}/rotate-token',
          ),
          headers: await AdminAuthService.getAuthenticatedHeaders(),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('Server returned ${response.statusCode}.');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<void> deletePrintAgent(String serverId) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .delete(
          Uri.parse('$origin/api/admin/print-agents/$serverId'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      final err = jsonDecode(response.body);
      throw Exception(err['message'] ?? 'Failed to delete print agent.');
    }
  }

  static Future<List<dynamic>> getAgentCupsPrinters(String serverId) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .get(
          Uri.parse('$origin/api/admin/print-agents/$serverId/cups-printers'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to retrieve CUPS printers from Print Agent.',
      );
    }

    return jsonDecode(response.body) as List<dynamic>;
  }

  static Future<void> updatePrintAgent(
    String serverId,
    Map<String, dynamic> data,
  ) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .patch(
          Uri.parse('$origin/api/admin/print-agents/$serverId'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode(data),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to update print agent.');
    }
  }

  static Future<List<dynamic>> getDiscoveredPrinters() async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .get(
          Uri.parse('$origin/api/admin/discovered-printers'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      return [];
    }

    return jsonDecode(response.body) as List<dynamic>;
  }

  static Future<void> dismissDiscoveredPrinter(String id) async {
    final origin = ApiConfig.backendUrl;
    await http
        .delete(
          Uri.parse('$origin/api/admin/discovered-printers/$id'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));
  }

  static Future<void> updatePrintServer(
    String serverId,
    Map<String, dynamic> data,
  ) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .patch(
          Uri.parse('$origin/api/admin/print-agents/$serverId'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode(data),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to update print server.');
    }
  }

  // ----------------- USER MANAGEMENT -----------------

  static Future<Map<String, dynamic>> getUsers({
    int page = 1,
    int limit = 15,
    String? search,
    int? departmentId,
    String? role,
    bool? isActive,
  }) async {
    final origin = ApiConfig.backendUrl;
    final params = <String, String>{
      'page': page.toString(),
      'limit': limit.toString(),
    };
    if (search != null && search.trim().isNotEmpty) {
      params['search'] = search.trim();
    }
    if (departmentId != null) params['department_id'] = departmentId.toString();
    if (role != null && role.isNotEmpty) params['role'] = role;
    if (isActive != null) params['is_active'] = isActive.toString();

    final uri = Uri.parse('$origin/api/admin/users')
        .replace(queryParameters: params);
    final response = await http
        .get(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load users (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> createUser(
    Map<String, dynamic> data,
  ) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final response = await http
        .post(
          Uri.parse('$origin/api/admin/users'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode(data),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to create user (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> updateUser(
    int id,
    Map<String, dynamic> data,
  ) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .patch(
          Uri.parse('$origin/api/admin/users/$id'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode(data),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to update user (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<void> deleteUser(int id) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final response = await http
        .delete(
          Uri.parse('$origin/api/admin/users/$id'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to delete user (HTTP ${response.statusCode}).',
      );
    }
  }

  static Future<Map<String, dynamic>> toggleUserStatus(
    int id,
    bool isActive,
  ) async {
    return updateUser(id, {'is_active': isActive});
  }

  // ----------------- SYSTEM SETTINGS -----------------

  static Future<Map<String, dynamic>> getSettings() async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .get(
          Uri.parse('$origin/api/admin/settings'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to load settings (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> updateSettings(
    Map<String, dynamic> data,
  ) async {
    final origin = ApiConfig.backendUrl;
    final response = await http
        .patch(
          Uri.parse('$origin/api/admin/settings'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
          body: jsonEncode(data),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to update settings (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  // ----------------- ANALYTICS & REPORTS -----------------

  static Future<Map<String, dynamic>> getAnalyticsReport({
    int? departmentId,
    String? printerId,
    String? period,
    String? startDate,
    String? endDate,
    String? status,
    bool? isColor,
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();

    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final params = <String, String>{};
    if (departmentId != null) params['department_id'] = departmentId.toString();
    if (printerId != null && printerId.isNotEmpty) {
      params['printer_id'] = printerId;
    }
    if (period != null && period.isNotEmpty) params['period'] = period;
    if (startDate != null && startDate.isNotEmpty) {
      params['start_date'] = startDate;
    }
    if (endDate != null && endDate.isNotEmpty) params['end_date'] = endDate;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (isColor != null) params['is_color'] = isColor.toString();

    final uri = Uri.parse('$origin/api/reports/analytics')
        .replace(queryParameters: params.isNotEmpty ? params : null);

    final response = await http
        .get(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 25));

    if (response.statusCode == 401 || response.statusCode == 403) {
      await AdminAuthService.logout();
      throw Exception('Session expired or unauthorized. Please sign in again.');
    }

    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Failed to generate analytics report (HTTP ${response.statusCode}).',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> triggerScheduledReports({
    String period = 'last_month',
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();
    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final uri = Uri.parse(
      '$origin/api/reports/scheduled/trigger?period=$period',
    );
    final response = await http
        .post(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 35));

    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to trigger scheduled reports.');
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Uint8List> exportReportExcel({
    int? departmentId,
    String? period,
    String? startDate,
    String? endDate,
    int? userId,
    String? printerId,
    String? status,
    bool? isColor,
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();
    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final params = <String, String>{};
    if (departmentId != null) params['department_id'] = departmentId.toString();
    if (period != null && period.isNotEmpty) params['period'] = period;
    if (startDate != null) params['start_date'] = startDate;
    if (endDate != null) params['end_date'] = endDate;
    if (userId != null) params['user_id'] = userId.toString();
    if (printerId != null) params['printer_id'] = printerId;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (isColor != null) params['is_color'] = isColor.toString();

    final uri = Uri.parse('$origin/api/reports/export/excel')
        .replace(queryParameters: params.isNotEmpty ? params : null);
    final response = await http
        .get(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 45));

    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to export Excel report.');
    }

    return response.bodyBytes;
  }

  static Future<Uint8List> exportReportPdf({
    int? departmentId,
    String? period,
    String? startDate,
    String? endDate,
    int? userId,
    String? printerId,
    String? status,
    bool? isColor,
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();
    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final params = <String, String>{};
    if (departmentId != null) params['department_id'] = departmentId.toString();
    if (period != null && period.isNotEmpty) params['period'] = period;
    if (startDate != null) params['start_date'] = startDate;
    if (endDate != null) params['end_date'] = endDate;
    if (userId != null) params['user_id'] = userId.toString();
    if (printerId != null) params['printer_id'] = printerId;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (isColor != null) params['is_color'] = isColor.toString();

    final uri = Uri.parse('$origin/api/reports/export/pdf')
        .replace(queryParameters: params.isNotEmpty ? params : null);
    final response = await http
        .get(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 45));

    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to export PDF report.');
    }

    return response.bodyBytes;
  }

  static Future<Uint8List> exportReportCsv({
    int? departmentId,
    String? period,
    String? startDate,
    String? endDate,
    int? userId,
    String? printerId,
    String? status,
    bool? isColor,
    String reportType = 'department',
  }) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();
    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }

    final params = <String, String>{};
    if (departmentId != null) params['department_id'] = departmentId.toString();
    if (period != null && period.isNotEmpty) params['period'] = period;
    if (startDate != null) params['start_date'] = startDate;
    if (endDate != null) params['end_date'] = endDate;
    if (userId != null) params['user_id'] = userId.toString();
    if (printerId != null) params['printer_id'] = printerId;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (isColor != null) params['is_color'] = isColor.toString();
    params['report_type'] = reportType;

    final uri = Uri.parse('$origin/api/reports/export/csv')
        .replace(queryParameters: params);
    final response = await http
        .get(uri, headers: (await AdminAuthService.getAuthenticatedHeaders()))
        .timeout(const Duration(seconds: 45));

    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to export CSV report.');
    }

    return response.bodyBytes;
  }

  static Future<Map<String, dynamic>> getDatabaseStatus() async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();
    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }
    final response = await http
        .get(
          Uri.parse('$origin/api/admin/database/status'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to fetch database status.');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<Uint8List> downloadRosterTemplate() async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();
    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }
    final response = await http
        .get(
          Uri.parse('$origin/api/admin/users/import/template'),
          headers: (await AdminAuthService.getAuthenticatedHeaders()),
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode >= 400) {
      throw _responseError(response, 'Failed to download roster template.');
    }
    return response.bodyBytes;
  }

  static Future<Map<String, dynamic>> importUserRoster(
    Uint8List fileBytes,
    String filename,
  ) async {
    final origin = ApiConfig.backendUrl;
    final token = await AdminAuthService.getValidAccessToken();
    if (token == null) {
      throw Exception('Sign in as an administrator to continue.');
    }
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('$origin/api/admin/users/import'),
    );
    request.headers.addAll((await AdminAuthService.getAuthenticatedHeaders()));
    request.files.add(
      http.MultipartFile.fromBytes('file', fileBytes, filename: filename),
    );

    final streamedResponse = await request.send().timeout(
      const Duration(seconds: 60),
    );
    final response = await http.Response.fromStream(streamedResponse);
    if (response.statusCode >= 400) {
      throw _responseError(
        response,
        'Roster import failed (HTTP ${response.statusCode}).',
      );
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  // ----------------- RECONCILIATION -----------------

  static Future<http.Response> _reconciliation(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    http.MultipartFile? file,
  }) async {
    if (await AdminAuthService.getValidAccessToken() == null) {
      throw Exception('Sign in as an administrator to continue.');
    }
    final uri = Uri.parse(
      '${ApiConfig.backendUrl}/api/admin/reconciliation$path',
    ).replace(queryParameters: query);
    final headers = await AdminAuthService.getAuthenticatedHeaders();
    final http.BaseRequest request;
    if (file != null) {
      request = http.MultipartRequest(method, uri)..files.add(file);
      headers.removeWhere((key, _) => key.toLowerCase() == 'content-type');
    } else {
      request = http.Request(method, uri);
      if (body != null) {
        headers['Content-Type'] = 'application/json';
        (request as http.Request).body = jsonEncode(body);
      }
    }
    request.headers.addAll(headers);
    final client = http.Client();
    try {
      final response = await http.Response.fromStream(
        await client.send(request).timeout(const Duration(seconds: 60)),
      );
      if (response.statusCode >= 400) {
        throw _responseError(response, 'Reconciliation request failed.');
      }
      return response;
    } finally {
      client.close();
    }
  }

  static Future<Map<String, dynamic>> getReconciliation(String month) async =>
      jsonDecode(
        utf8.decode(
          (await _reconciliation('GET', '', query: {'month': month})).bodyBytes,
        ),
      );

  static Future<Map<String, dynamic>> getReconciliationTransactions(
    String month, {
    String? state,
    int offset = 0,
    int limit = 25,
  }) async => jsonDecode(
    (await _reconciliation(
      'GET',
      '/transactions',
      query: {
        'month': month,
        'state': ?state,
        'offset': '$offset',
        'limit': '$limit',
      },
    )).body,
  );

  static Future<void> syncSettlements(String month) =>
      _reconciliation('POST', '/sync', body: {'month': month});

  static Future<Uint8List> exportReconciliation(String month) async =>
      (await _reconciliation(
        'GET',
        '/export',
        query: {'month': month},
      )).bodyBytes;

  static Future<Map<String, dynamic>> uploadBankStatement(
    Uint8List bytes,
    String filename,
  ) async => jsonDecode(
    (await _reconciliation(
      'POST',
      '/statement',
      file: http.MultipartFile.fromBytes('file', bytes, filename: filename),
    )).body,
  );

  static Future<void> saveBankCredit(
    String settlementId,
    String creditedOn,
    String reference,
  ) => _reconciliation(
    'PUT',
    '/settlements/$settlementId/bank',
    body: {'credited_on': creditedOn, 'reference': reference},
  );

  static Future<void> clearBankCredit(String settlementId) =>
      _reconciliation('DELETE', '/settlements/$settlementId/bank');

  static Future<void> reviewDifference(String key, String note) =>
      _reconciliation('POST', '/reviews', body: {'key': key, 'note': note});
}
