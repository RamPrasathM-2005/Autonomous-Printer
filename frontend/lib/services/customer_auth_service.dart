import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/order_notice.dart';
import '../models/order.dart';
import '../models/user_profile.dart';
import 'api_error.dart';
import 'session_store.dart';
import 'document_bytes_cache.dart';
import 'refresh_lock.dart';

class CustomerAuthService {
  static final CustomerAuthService _instance = CustomerAuthService._internal();
  factory CustomerAuthService() => _instance;
  CustomerAuthService._internal();

  @visibleForTesting
  CustomerAuthService.withClient(http.Client client) : _client = client;

  http.Client _client = http.Client();

  dynamic _decodeResponse(http.Response response) {
    try {
      return jsonDecode(response.body);
    } on FormatException {
      throw ApiError.fromResponse(null, statusCode: response.statusCode);
    }
  }

  static const String _kAccessTokenKey = 'student_auth_access_token';
  static const String _kRefreshTokenKey = 'student_auth_refresh_token';
  static const String _kUserProfileKey = 'student_auth_user_profile';

  int _generation = 0;
  String? _accessToken;
  String? _refreshToken;
  UserProfile? _currentUser;

  final ValueNotifier<UserProfile?> userNotifier = ValueNotifier<UserProfile?>(
    null,
  );

  bool get isLoggedIn => _currentUser != null && _accessToken != null;
  UserProfile? get currentUser => _currentUser;
  String? get accessToken => _accessToken;
  String? get validCachedAccessToken =>
      (_accessToken != null && !_isTokenExpired(_accessToken))
      ? _accessToken
      : null;

  String get _baseUrl => ApiConfig.backendUrl;

  Future<void> init() async {
    _currentUser = null;
    userNotifier.value = null;
    _accessToken = readSessionValue(_kAccessTokenKey);
    _refreshToken = readSessionValue(_kRefreshTokenKey);
    final rawProfile = readSessionValue(_kUserProfileKey);
    if (rawProfile != null) {
      try {
        final decoded = jsonDecode(rawProfile) as Map<String, dynamic>;
        _currentUser = UserProfile.fromJson(decoded);
        userNotifier.value = _currentUser;
      } catch (_) {}
    }

    if (_accessToken != null || _refreshToken != null) {
      // Validate or refresh session quietly
      _refreshProfileQuietly();
    }
  }

  bool _isTokenExpired(String? token) {
    if (token == null || token.isEmpty) return true;
    try {
      final parts = token.split('.');
      if (parts.length != 3) return true;
      String payload = parts[1];
      while (payload.length % 4 != 0) {
        payload += '=';
      }
      final decoded = jsonDecode(
        utf8.decode(base64Url.decode(payload)),
      ) as Map<String, dynamic>;
      final exp = decoded['exp'] as int?;
      if (exp == null) return false;
      final expiryDate = DateTime.fromMillisecondsSinceEpoch(
        exp * 1000,
        isUtc: true,
      );
      return DateTime.now().toUtc().isAfter(
        expiryDate.subtract(const Duration(seconds: 45)),
      );
    } catch (_) {
      return true;
    }
  }

  Future<String?> getValidAccessToken() async {
    if (_accessToken != null && !_isTokenExpired(_accessToken)) {
      return _accessToken;
    }
    if (_refreshToken != null) {
      final refreshed = await _tryRefreshToken();
      if (refreshed) {
        return _accessToken;
      }
    } else {
      await _clearLocalSession();
    }
    return null;
  }

  Map<String, String> get authHeaders => {
    'Content-Type': 'application/json',
    if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
  };

  Future<void> _refreshProfileQuietly() async {
    final token = await getValidAccessToken();
    if (token == null) return;
    try {
      final res = await _client
          .get(
            Uri.parse('$_baseUrl/api/auth/me'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
          )
          .timeout(const Duration(seconds: 6));
      if (_accessToken != token) return;
      if (res.statusCode == 200) {
        final data = _decodeResponse(res) as Map<String, dynamic>;
        _currentUser = UserProfile.fromJson(data);
        await writeSessionValue(
          _kUserProfileKey,
          jsonEncode(_currentUser!.toJson()),
        );
        userNotifier.value = _currentUser;
      } else if (res.statusCode == 401 && _refreshToken != null) {
        final refreshed = await _tryRefreshToken();
        if (refreshed && _accessToken != null) {
          final retryRes = await _client
              .get(
                Uri.parse('$_baseUrl/api/auth/me'),
                headers: {
                  'Content-Type': 'application/json',
                  'Authorization': 'Bearer $_accessToken',
                },
              )
              .timeout(const Duration(seconds: 6));
          if (_accessToken == null) return;
          if (retryRes.statusCode == 200) {
            final data = jsonDecode(retryRes.body) as Map<String, dynamic>;
            _currentUser = UserProfile.fromJson(data);
            await writeSessionValue(
              _kUserProfileKey,
              jsonEncode(_currentUser!.toJson()),
            );
            userNotifier.value = _currentUser;
          } else if (retryRes.statusCode == 401 || retryRes.statusCode == 403) {
            await _clearLocalSession();
          }
        }
      } else if (res.statusCode == 401 || res.statusCode == 403) {
        await _clearLocalSession();
      }
    } catch (_) {}
  }

  Future<bool>? _refreshing;

  Future<bool> _tryRefreshToken() async {
    _refreshing ??= withRefreshLock('student', _performRefresh);
    try {
      return await _refreshing!;
    } finally {
      _refreshing = null;
    }
  }

  Future<bool> _performRefresh() async {
    final refreshToken = _refreshToken;
    if (refreshToken == null) return false;
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/api/auth/refresh'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh_token': refreshToken}),
          )
          .timeout(const Duration(seconds: 8));
      if (_refreshToken != refreshToken) return false;

      if (res.statusCode == 200) {
        final data = _decodeResponse(res);
        _accessToken = data['access_token'];
        if (data['refresh_token'] != null) {
          _refreshToken = data['refresh_token'];
        }
        final updatedAccess = _accessToken!;
        final updatedRefresh = _refreshToken!;
        try {
          await Future.wait([
            writeSessionValue(_kRefreshTokenKey, updatedRefresh),
            writeSessionValue(_kAccessTokenKey, updatedAccess),
          ]);
        } catch (_) {
          await _clearLocalSession();
          return false;
        }
        if (_refreshToken != updatedRefresh) return false;
        return true;
      } else if (res.statusCode == 401 || res.statusCode == 403) {
        // Refresh token permanently expired or revoked
        await _clearLocalSession();
      }
    } catch (_) {}
    return false;
  }

  Future<void> sendOtp(String email, {String purpose = 'login'}) async {
    final cleanEmail = email.trim().toLowerCase();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/api/auth/send-otp'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'email': cleanEmail, 'purpose': purpose}),
        )
        .timeout(const Duration(seconds: 15));

    final data = _decodeResponse(res);
    if (res.statusCode >= 400) {
      throw ApiError.fromResponse(
        data,
        statusCode: res.statusCode,
        authentication: true,
      );
    }
  }

  Future<void> verifyOtp(String email, String otp) async {
    final cleanEmail = email.trim().toLowerCase();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/api/auth/verify-otp'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'email': cleanEmail, 'otp': otp.trim()}),
        )
        .timeout(const Duration(seconds: 15));

    final data = _decodeResponse(res);
    if (res.statusCode >= 400) {
      throw ApiError.fromResponse(
        data,
        statusCode: res.statusCode,
        authentication: true,
      );
    }
  }

  Future<UserProfile> studentLogin({
    required String email,
    required String otp,
  }) async {
    final requestGeneration = _generation;
    final cleanEmail = email.trim().toLowerCase();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/api/auth/student/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'email': cleanEmail, 'otp': otp.trim()}),
        )
        .timeout(const Duration(seconds: 15));

    Map<String, dynamic> data = {};
    try {
      final decoded = _decodeResponse(res);
      if (decoded is Map<String, dynamic>) {
        data = decoded;
      }
    } catch (_) {}

    if (res.statusCode >= 400) {
      throw ApiError.fromResponse(
        data,
        statusCode: res.statusCode,
        authentication: true,
      );
    }

    if (requestGeneration != _generation) {
      throw const ApiError('Sign-in cancelled. Please sign in again.');
    }
    _accessToken = data['access_token'];
    _refreshToken = data['refresh_token'];
    final userJson = data['user'] as Map<String, dynamic>;
    _currentUser = UserProfile.fromJson(userJson);

    final generation = _generation;
    try {
      await Future.wait([
        writeSessionValue(_kAccessTokenKey, _accessToken!),
        if (_refreshToken != null)
          writeSessionValue(_kRefreshTokenKey, _refreshToken!),
        writeSessionValue(_kUserProfileKey, jsonEncode(_currentUser!.toJson())),
      ]);
    } catch (_) {
      await _clearLocalSession();
      rethrow;
    }
    if (generation != _generation || _currentUser == null) {
      throw const ApiError('Sign-in cancelled. Please sign in again.');
    }
    userNotifier.value = _currentUser;
    return _currentUser!;
  }

  Future<List<Map<String, dynamic>>> getDepartments() async {
    final res = await _client
        .get(Uri.parse('$_baseUrl/api/departments/public'))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode >= 400) {
      throw const ApiError('Unable to load departments. Try again.');
    }
    final List<dynamic> decoded = _decodeResponse(res);
    return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<UserProfile> studentSignup({
    required String fullName,
    required String rollNumber,
    required String email,
    required String department,
    required String otp,
  }) async {
    final requestGeneration = _generation;
    final cleanEmail = email.trim().toLowerCase();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/api/auth/student/signup'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'full_name': fullName.trim(),
            'roll_number': rollNumber.trim().toUpperCase(),
            'email': cleanEmail,
            'department': department.trim(),
            'otp': otp.trim(),
          }),
        )
        .timeout(const Duration(seconds: 15));

    Map<String, dynamic> data = {};
    try {
      final decoded = _decodeResponse(res);
      if (decoded is Map<String, dynamic>) {
        data = decoded;
      }
    } catch (_) {}

    if (res.statusCode >= 400) {
      throw ApiError.fromResponse(
        data,
        statusCode: res.statusCode,
        authentication: true,
      );
    }

    if (requestGeneration != _generation) {
      throw const ApiError('Sign-in cancelled. Please sign in again.');
    }
    _accessToken = data['access_token'];
    _refreshToken = data['refresh_token'];
    final userJson = data['user'] as Map<String, dynamic>;
    _currentUser = UserProfile.fromJson(userJson);

    final generation = _generation;
    try {
      await Future.wait([
        writeSessionValue(_kAccessTokenKey, _accessToken!),
        if (_refreshToken != null)
          writeSessionValue(_kRefreshTokenKey, _refreshToken!),
        writeSessionValue(_kUserProfileKey, jsonEncode(_currentUser!.toJson())),
      ]);
    } catch (_) {
      await _clearLocalSession();
      rethrow;
    }
    if (generation != _generation || _currentUser == null) {
      throw const ApiError('Sign-in cancelled. Please sign in again.');
    }
    userNotifier.value = _currentUser;
    return _currentUser!;
  }

  Future<UserProfile> updateProfile({
    String? fullName,
    String? department,
    String? email,
    String? emailOtp,
  }) async {
    final token = await getValidAccessToken();
    if (token == null) {
      throw const ApiError('Session expired. Please sign in again.');
    }
    final payload = <String, dynamic>{
      if (fullName != null) 'full_name': fullName.trim(),
      if (department != null) 'department': department.trim(),
      if (email != null) 'email': email.trim().toLowerCase(),
      if (emailOtp != null) 'email_otp': emailOtp.trim(),
    };

    final res = await _client
        .put(
          Uri.parse('$_baseUrl/api/auth/me'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 10));

    final data = _decodeResponse(res);
    if (res.statusCode >= 400) {
      throw ApiError.fromResponse(
        data,
        statusCode: res.statusCode,
        authentication: true,
      );
    }

    _currentUser = UserProfile.fromJson(data);
    await writeSessionValue(
      _kUserProfileKey,
      jsonEncode(_currentUser!.toJson()),
    );
    userNotifier.value = _currentUser;
    return _currentUser!;
  }

  Future<void> logout() async {
    final refreshToken = _refreshToken;
    await _clearLocalSession();
    if (refreshToken != null) {
      try {
        await _client
            .post(
              Uri.parse('$_baseUrl/api/auth/logout'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'refresh_token': refreshToken}),
            )
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
  }

  Future<void> _clearLocalSession() async {
    DocumentBytesCache.clear();
    _generation++;
    _accessToken = null;
    _refreshToken = null;
    _currentUser = null;
    userNotifier.value = null;
    await Future.wait([
      clearSessionValue(_kAccessTokenKey),
      clearSessionValue(_kRefreshTokenKey),
      clearSessionValue(_kUserProfileKey),
    ]);
  }

  Future<List<PrintOrder>> fetchMyOrders() async {
    final token = await getValidAccessToken();
    if (token == null) return [];
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/api/orders/my'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
        )
        .timeout(const Duration(seconds: 12));

    final data = _decodeResponse(res);
    if (res.statusCode >= 400) {
      throw ApiError.fromResponse(
        data,
        statusCode: res.statusCode,
        authentication: true,
      );
    }

    final list = data as List;
    return list
        .map((item) => PrintOrder.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  /// Order notices for the nav-bar bell; empty when signed out.
  Future<List<OrderNotice>> fetchOrderNotices() async {
    final token = await getValidAccessToken();
    if (token == null) return [];
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/api/orders/notifications'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
        )
        .timeout(const Duration(seconds: 12));
    final data = _decodeResponse(res);
    if (res.statusCode >= 400) {
      throw ApiError.fromResponse(
        data,
        statusCode: res.statusCode,
        authentication: true,
      );
    }
    return (data as List)
        .map((item) => OrderNotice.fromJson(item as Map<String, dynamic>))
        .toList();
  }
}
