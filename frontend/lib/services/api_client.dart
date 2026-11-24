import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final int statusCode;
  final String message;
  final dynamic details;

  ApiException(this.statusCode, this.message, [this.details]);

  @override
  String toString() => message;
}

class ApiClient {
  static const String liveProductionUrl =
      'https://billing-software-complete-crud-operation.onrender.com/api/v1';

  static String resolveDefaultApiUrl() {
    const fromEnv = String.fromEnvironment('API_BASE_URL');
    if (fromEnv.isNotEmpty &&
        !fromEnv.contains('universal-billing-api') &&
        fromEnv.startsWith('http')) {
      return fromEnv;
    }
    return liveProductionUrl;
  }

  static const String defaultApiUrl = liveProductionUrl;

  String baseUrl;
  String? _authToken;
  final http.Client _httpClient;

  ApiClient({
    String? baseUrl,
    http.Client? httpClient,
  })  : baseUrl = (baseUrl != null &&
                baseUrl.trim().isNotEmpty &&
                !baseUrl.contains('universal-billing-api'))
            ? baseUrl.trim()
            : resolveDefaultApiUrl(),
        _httpClient = httpClient ?? http.Client();

  void setAuthToken(String? token) {
    _authToken = token;
  }

  String? get authToken => _authToken;

  void updateBaseUrl(String newUrl) {
    if (newUrl.trim().isNotEmpty && !newUrl.contains('universal-billing-api')) {
      baseUrl = newUrl.trim();
    }
  }

  Map<String, String> _buildHeaders([Map<String, String>? extraHeaders]) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    if (_authToken != null && _authToken!.isNotEmpty) {
      headers['Authorization'] = 'Bearer $_authToken';
    }
    if (extraHeaders != null) {
      headers.addAll(extraHeaders);
    }
    return headers;
  }

  Uri _buildUri(String path, [Map<String, dynamic>? queryParams]) {
    final cleanBase = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final fullUrl = '$cleanBase$cleanPath';

    if (queryParams == null || queryParams.isEmpty) {
      return Uri.parse(fullUrl);
    }

    final sanitizedParams = <String, String>{};
    queryParams.forEach((key, value) {
      if (value != null) {
        sanitizedParams[key] = value.toString();
      }
    });

    return Uri.parse(fullUrl).replace(queryParameters: sanitizedParams);
  }

  static const Duration requestTimeout = Duration(seconds: 60);

  /// Called when the server answers 401 to an authenticated request. Should try to rotate the
  /// refresh token and return true if a new access token was installed with [setAuthToken].
  Future<bool> Function()? onUnauthorized;
  Future<bool>? _refreshInFlight;

  /// Runs [op]; on a 401 for a non-auth path, refreshes the session once (single flight) and retries once.
  Future<T> _withRefresh<T>(String path, Future<T> Function() op) async {
    try {
      return await op();
    } on ApiException catch (e) {
      final refresher = onUnauthorized;
      final isAuthPath = path.startsWith('/auth/') || path.startsWith('auth/');
      if (e.statusCode != 401 || refresher == null || isAuthPath || _authToken == null) rethrow;
      _refreshInFlight ??= refresher().whenComplete(() => _refreshInFlight = null);
      final refreshed = await _refreshInFlight!;
      if (!refreshed) rethrow;
      return await op();
    }
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? queryParams}) =>
      _withRefresh(path, () => _getOnce(path, queryParams: queryParams));

  Future<Uint8List> getBytes(String path, {Map<String, dynamic>? queryParams}) =>
      _withRefresh(path, () => _getBytesOnce(path, queryParams: queryParams));

  Future<dynamic> post(String path, {dynamic body, Map<String, String>? headers}) =>
      _withRefresh(path, () => _postOnce(path, body: body, headers: headers));

  Future<dynamic> put(String path, {dynamic body}) => _withRefresh(path, () => _putOnce(path, body: body));

  Future<dynamic> delete(String path) => _withRefresh(path, () => _deleteOnce(path));

  Future<dynamic> uploadMultipart(
    String path,
    List<int> fileBytes,
    String filename, {
    Map<String, dynamic>? queryParams,
    Map<String, String>? fields,
  }) =>
      _withRefresh(
        path,
        () => _uploadOnce(path, fileBytes, filename, queryParams: queryParams, fields: fields),
      );


  Future<dynamic> _getOnce(String path, {Map<String, dynamic>? queryParams}) async {
    final uri = _buildUri(path, queryParams);
    try {
      final response = await _httpClient
          .get(uri, headers: _buildHeaders())
          .timeout(requestTimeout);
      return _processResponse(response);
    } catch (e) {
      _handleNetworkError(e, 'GET', path);
    }
  }

  Future<Uint8List> _getBytesOnce(String path, {Map<String, dynamic>? queryParams}) async {
    final uri = _buildUri(path, queryParams);
    try {
      final response = await _httpClient
          .get(uri, headers: _buildHeaders({'Accept': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet, application/octet-stream, */*'}))
          .timeout(requestTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response.bodyBytes;
      }
      _processResponse(response);
      throw ApiException(response.statusCode, 'Download failed');
    } catch (e) {
      _handleNetworkError(e, 'GET_BYTES', path);
    }
  }

  Future<dynamic> _postOnce(String path, {dynamic body, Map<String, String>? headers}) async {
    final uri = _buildUri(path);
    try {
      final response = await _httpClient
          .post(
            uri,
            headers: _buildHeaders(headers),
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(requestTimeout);
      return _processResponse(response);
    } catch (e) {
      _handleNetworkError(e, 'POST', path);
    }
  }

  Future<dynamic> _putOnce(String path, {dynamic body}) async {
    final uri = _buildUri(path);
    try {
      final response = await _httpClient
          .put(
            uri,
            headers: _buildHeaders(),
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(requestTimeout);
      return _processResponse(response);
    } catch (e) {
      _handleNetworkError(e, 'PUT', path);
    }
  }

  Future<dynamic> _deleteOnce(String path) async {
    final uri = _buildUri(path);
    try {
      final response = await _httpClient
          .delete(uri, headers: _buildHeaders())
          .timeout(requestTimeout);
      return _processResponse(response);
    } catch (e) {
      _handleNetworkError(e, 'DELETE', path);
    }
  }

  Future<dynamic> _uploadOnce(
    String path,
    List<int> fileBytes,
    String filename, {
    Map<String, dynamic>? queryParams,
    Map<String, String>? fields,
  }) async {
    final uri = _buildUri(path, queryParams);
    try {
      final request = http.MultipartRequest('POST', uri);
      if (_authToken != null && _authToken!.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $_authToken';
      }
      if (fields != null) {
        request.fields.addAll(fields);
      }
      request.files.add(
        http.MultipartFile.fromBytes('file', fileBytes, filename: filename),
      );
      final streamedResponse = await request.send().timeout(requestTimeout);
      final response = await http.Response.fromStream(streamedResponse);
      return _processResponse(response);
    } catch (e) {
      _handleNetworkError(e, 'POST_MULTIPART', path);
    }
  }

  dynamic _processResponse(http.Response response) {
    final statusCode = response.statusCode;
    if (statusCode >= 200 && statusCode < 300) {
      if (response.body.isEmpty) return null;
      try {
        return jsonDecode(response.body);
      } catch (_) {
        return response.body;
      }
    }

    String errorMessage = 'Request failed with status $statusCode';
    dynamic errorDetail;

    if (response.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          if (decoded.containsKey('detail')) {
            errorDetail = decoded['detail'];
            if (errorDetail is String) {
              errorMessage = errorDetail;
            } else if (errorDetail is List) {
              errorMessage = errorDetail.map((e) => e['msg'] ?? e.toString()).join(', ');
            } else {
              errorMessage = jsonEncode(errorDetail);
            }
          } else if (decoded.containsKey('message')) {
            errorMessage = decoded['message'].toString();
          }
        }
      } catch (_) {
        errorMessage = response.body;
      }
    }

    throw ApiException(statusCode, errorMessage, errorDetail);
  }

  Never _handleNetworkError(dynamic e, String method, String path) {
    if (e is ApiException) throw e;
    debugPrint('API Error on $method $path: $e');
    final errStr = e.toString();
    if (errStr.contains('Failed to fetch') || errStr.contains('ClientException')) {
      throw ApiException(0, 'Unable to connect to cloud backend. Please verify your internet connection or server availability.');
    }
    throw ApiException(0, 'Network connection failure. Please verify internet connectivity or server availability.');
  }
}
