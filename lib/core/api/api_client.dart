import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';

/// Base URL of the SmartLab API. Override with `--dart-define=API_BASE_URL=...`.
/// 10.0.2.2 is the host machine as seen from the Android emulator.
/// `same-origin` (web only) calls the server that serves the page, e.g. the preview proxy in tool/.
const _configuredBaseUrl = String.fromEnvironment('API_BASE_URL', defaultValue: 'http://10.0.2.2:5297');
final apiBaseUrl = _configuredBaseUrl == 'same-origin' ? Uri.base.origin : _configuredBaseUrl;

/// Error thrown for any failed call: server `message`, HTTP status and per-field `errors`.
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode, this.errors = const {}});

  final String message;
  final int? statusCode;
  final Map<String, List<String>> errors;

  String? fieldError(String field) {
    final list = errors[field] ?? errors[field[0].toUpperCase() + field.substring(1)];
    if (list == null || list.isEmpty) return null;
    return list.first;
  }

  @override
  String toString() => message;
}

/// One page of a list endpoint (`PagedResult<T>`).
class Paged<T> {
  Paged({required this.items, required this.pageNumber, required this.totalCount, required this.hasNext});

  final List<T> items;
  final int pageNumber;
  final int totalCount;
  final bool hasNext;

  factory Paged.fromJson(Map<String, dynamic> json, T Function(Map<String, dynamic>) parse) {
    final items = (json['items'] as List).map((e) => parse(e as Map<String, dynamic>)).toList();
    return Paged(
      items: items,
      pageNumber: json['pageNumber'] as int,
      totalCount: json['totalCount'] as int,
      hasNext: json['hasNext'] as bool,
    );
  }
}

/// Thin wrapper over Dio that unwraps `ApiResponse<T>` (`{ success, message, data, errors }`).
class ApiClient {
  ApiClient({required String? Function() tokenReader, required void Function() onUnauthorized})
      : _dio = Dio(BaseOptions(
          baseUrl: apiBaseUrl,
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 60),
        )) {
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final token = tokenReader();
        if (token != null) options.headers['Authorization'] = 'Bearer $token';
        // Browsers (Safari especially) may answer a repeated GET from cache, so a reload right after
        // an action would show the old status. Always revalidate on web.
        if (kIsWeb && options.method == 'GET') {
          options.headers['Cache-Control'] = 'no-cache';
          options.headers['Pragma'] = 'no-cache';
        }
        handler.next(options);
      },
      onError: (error, handler) {
        if (error.response?.statusCode == 401 && !error.requestOptions.path.endsWith('/auth/login')) {
          onUnauthorized();
        }
        handler.next(error);
      },
    ));
  }

  final Dio _dio;

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send(() => _dio.get(path, queryParameters: _clean(query)));

  Future<dynamic> post(String path, {Object? body}) => _send(() => _dio.post(path, data: body));

  Future<dynamic> put(String path, {Object? body}) => _send(() => _dio.put(path, data: body));

  Future<dynamic> delete(String path) => _send(() => _dio.delete(path));

  Future<Paged<T>> getPaged<T>(
    String path,
    T Function(Map<String, dynamic>) parse, {
    Map<String, dynamic>? query,
    int page = 1,
    int size = 20,
  }) async {
    final data = await get(path, query: {...?query, 'page': page, 'size': size});
    return Paged.fromJson(data as Map<String, dynamic>, parse);
  }

  Future<List<T>> getList<T>(String path, T Function(Map<String, dynamic>) parse, {Map<String, dynamic>? query}) async {
    final data = await get(path, query: query);
    return (data as List).map((e) => parse(e as Map<String, dynamic>)).toList();
  }

  Map<String, dynamic>? _clean(Map<String, dynamic>? query) {
    if (query == null) return null;
    final result = <String, dynamic>{};
    query.forEach((key, value) {
      if (value == null) return;
      if (value is String && value.isEmpty) return;
      result[key] = value is DateTime ? value.toUtc().toIso8601String() : value;
    });
    return result;
  }

  Future<dynamic> _send(Future<Response<dynamic>> Function() call) async {
    try {
      final response = await call();
      final body = response.data;
      if (body is Map<String, dynamic> && body.containsKey('success')) {
        if (body['success'] != true) throw _toException(body, response.statusCode);
        return body['data'];
      }
      return body;
    } on DioException catch (e) {
      final body = e.response?.data;
      if (body is Map<String, dynamic>) throw _toException(body, e.response?.statusCode);
      if (e.response?.statusCode == 413) throw ApiException('File quá lớn', statusCode: 413);
      if (e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.connectionError) {
        throw ApiException('Không kết nối được máy chủ. Kiểm tra mạng hoặc API_BASE_URL.');
      }
      throw ApiException('Có lỗi xảy ra (${e.response?.statusCode ?? e.type.name})',
          statusCode: e.response?.statusCode);
    }
  }

  ApiException _toException(Map<String, dynamic> body, int? statusCode) {
    final errors = <String, List<String>>{};
    final raw = body['errors'];
    if (raw is Map) {
      raw.forEach((key, value) {
        if (value is List) errors[key.toString()] = value.map((e) => e.toString()).toList();
      });
    }
    var message = body['message']?.toString();
    if (message == null || message.isEmpty) message = 'Có lỗi xảy ra';
    // The server's generic validation message says nothing; the first field error does.
    final details = errors.values.expand((m) => m);
    if (message == 'Dữ liệu không hợp lệ' && details.isNotEmpty) message = details.first;
    return ApiException(message, statusCode: statusCode, errors: errors);
  }
}
