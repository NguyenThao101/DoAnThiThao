import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io' show Platform;

class ApiService {
  static ApiService? _instance;
  late final String _baseUrl;

  ApiService._();

  static Future<ApiService> getInstance() async {
    if (_instance == null) {
      _instance = ApiService._();
      await _instance!._initBaseUrl();
    }
    return _instance!;
  }

  Future<void> _initBaseUrl() async {
    const configuredBaseUrl = String.fromEnvironment('API_BASE_URL');
    if (configuredBaseUrl.isNotEmpty) {
      _baseUrl = configuredBaseUrl;
      return;
    }

    // Keep host deterministic to avoid calling the wrong backend service.
    // - Web/iOS: localhost
    // - Android emulator: 10.0.2.2
    // For real devices, set LAN IP manually.
    String host = 'localhost';
    try {
      if (kIsWeb) {
        host = 'localhost';
      } else if (Platform.isAndroid) {
        host = '192.168.0.103';
      } else if (Platform.isIOS) {
        host = 'localhost';
      }
    } catch (_) {
      host = 'localhost';
    }

    _baseUrl = 'http://$host:3000';
  }

  Map<String, String> _adminHeaders(int? userId) {
    if (userId == null) return {};
    return {'x-user-id': userId.toString()};
  }

  // Public getter for base URL
  String get baseUrl => _baseUrl;

  Future<List<dynamic>> getUsers() async {
    final url = Uri.parse('$_baseUrl/users');
    print('GET request to: $url'); // Add log
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        return json.decode(response.body) as List<dynamic>;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<List<dynamic>> getPosts({String? search}) async {
    final path = '/posts' + (search != null && search.isNotEmpty ? '?search=${Uri.encodeQueryComponent(search)}' : '');
    final url = Uri.parse('$_baseUrl$path');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is List<dynamic>) return decoded;
        throw Exception('Sai định dạng /posts: backend phải trả JSON array từ bảng posts');
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> registerUser({required String name, required String email, required String password}) async {
    final url = Uri.parse('$_baseUrl/users');
    print('POST request to: $url'); // Add log

    final payload = json.encode({
      'name': name,
      'email': email,
      'password': password,
    });

    try {
      final response = await http.post(url, headers: {'Content-Type': 'application/json'}, body: payload).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200 || response.statusCode == 201) {
        return true;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<dynamic> googleLogin(String token) async {
    final res = await http.post(
      Uri.parse("$_baseUrl/auth/google"),
      headers: {"Content-Type": "application/json"},
      body: jsonEncode({"token": token}),
    );

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> loginUser({required String email, required String password}) async {
    final url = Uri.parse('$_baseUrl/login');
    print('POST request to: $url');

    final payload = json.encode({
      'email': email,
      'password': password,
    });

    try {
      final response = await http.post(url, headers: {'Content-Type': 'application/json'}, body: payload).timeout(const Duration(seconds: 10));

      final decoded = json.decode(response.body) as Map<String, dynamic>;

      if (response.statusCode == 200) {
        return decoded;
      } else {
        // include server message
        throw Exception('HTTP ${response.statusCode}: ${decoded['error'] ?? response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<int> createPost({required int userId, required String restaurantName, required String foodName, int? rating, String? content, List<String>? images, String? price, String? address, double? lat, double? lng}) async {
    final url = Uri.parse('$_baseUrl/posts');
    print('POST request to: $url');

    // Keep only non-empty image URLs and cap count to avoid overly large payloads.
    final List<String>? safeImages = (images == null)
        ? null
        : images
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .take(10)
            .toList();
    final String? safeContent = (content != null && content.length > 2000)
        ? content.substring(0, 2000)
        : content;

    final payload = json.encode({
      'user_id': userId,
      'restaurant_name': restaurantName,
      'food_name': foodName,
      'rating': rating,
      'content': safeContent,
      'image': safeImages,
      'price': price,
      if (address != null) 'address': address,
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
    });

    try {
      final response = await http.post(url, headers: {'Content-Type': 'application/json', ..._adminHeaders(userId)}, body: payload).timeout(const Duration(seconds: 10));

      if (response.statusCode == 201 || response.statusCode == 200) {
        final decoded = json.decode(response.body) as Map<String, dynamic>;
        return decoded['id'] as int;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> updatePost({
    required int postId,
    required int userId,
    required String restaurantName,
    required String foodName,
    int? rating,
    String? content,
    List<String>? images,
    String? price,
    String? address,
    double? lat,
    double? lng,
  }) async {
    final url = Uri.parse('$_baseUrl/posts/$postId');
    print('PUT request to: $url');

    final List<String>? safeImages = (images == null)
        ? null
        : images.map((e) => e.trim()).where((e) => e.isNotEmpty).take(10).toList();
    final String? safeContent =
        (content != null && content.length > 2000) ? content.substring(0, 2000) : content;

    final payload = json.encode({
      'user_id': userId,
      'restaurant_name': restaurantName,
      'food_name': foodName,
      'rating': rating,
      'content': safeContent,
      'image': safeImages,
      'price': price,
      if (address != null) 'address': address,
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
    });

    try {
      final response = await http
          .put(
            url,
            headers: {
              'Content-Type': 'application/json',
              'x-user-id': userId.toString(),
            },
            body: payload,
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) return true;
      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    } catch (e) {
      throw Exception('KhÃ´ng thá»ƒ káº¿t ná»‘i server: $e');
    }
  }

  Future<String> uploadImage({required Uint8List bytes, required String filename}) async {
    final url = Uri.parse('$_baseUrl/upload');
    print('UPLOAD request to: $url');

    try {
      final request = http.MultipartRequest('POST', url);
      final multipartFile = http.MultipartFile.fromBytes('file', bytes, filename: filename);
      request.files.add(multipartFile);

      final streamed = await request.send().timeout(const Duration(seconds: 20));
      final response = await http.Response.fromStream(streamed);

      if (response.statusCode == 200) {
        final decoded = json.decode(response.body) as Map<String, dynamic>;
        return decoded['path'] as String;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Upload failed: $e');
    }
  }

  // Upload avatar and update users.avatar in MySQL using multipart PUT /users/:id/avatar
  Future<String> updateUserAvatar({required int userId, required Uint8List bytes, required String filename}) async {
    final uri = Uri.parse('$_baseUrl/users/$userId/avatar');
    print('PUT request to: $uri');
    try {
      final request = http.MultipartRequest('PUT', uri);
      final multipartFile = http.MultipartFile.fromBytes('file', bytes, filename: filename);
      request.files.add(multipartFile);

      final streamed = await request.send().timeout(const Duration(seconds: 20));
      final response = await http.Response.fromStream(streamed);

      if (response.statusCode == 200 || response.statusCode == 201) {
        final decoded = json.decode(response.body) as Map<String, dynamic>;
        return decoded['avatar'] as String;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Upload avatar failed: $e');
    }
  }

  Future<int> getLikeCount(int postId) async {
    final url = Uri.parse('$_baseUrl/likes/count?post_id=$postId');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is Map && decoded['count'] != null) return (decoded['count'] as num).toInt();
        if (decoded is int) return decoded;
        throw Exception('Unexpected response: ${response.body}');
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> hasLiked(int postId, int userId) async {
    final url = Uri.parse('$_baseUrl/likes?post_id=$postId&user_id=$userId');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is List) return decoded.isNotEmpty;
        if (decoded is Map && decoded.containsKey('liked')) return decoded['liked'] == true;
        return false;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> likePost(int postId, int userId) async {
    final url = Uri.parse('$_baseUrl/likes');
    print('POST request to: $url');
    final payload = json.encode({'post_id': postId, 'user_id': userId});
    try {
      final response = await http.post(url, headers: {'Content-Type': 'application/json'}, body: payload).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200 || response.statusCode == 201) return true;
      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> unlikePost(int postId, int userId) async {
    final url = Uri.parse('$_baseUrl/likes?post_id=$postId&user_id=$userId');
    print('DELETE request to: $url');
    try {
      final response = await http.delete(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) return true;
      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> deletePost(int id, {int? requesterId}) async {
    // Build URL and include requesterId as query parameter if provided
    final uri = Uri.parse('$_baseUrl/posts/$id${requesterId != null ? '?user_id=$requesterId' : ''}');
    try {
      final response = await http.delete(uri, headers: requesterId != null ? {'x-user-id': requesterId.toString()} : null).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return true;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<List<dynamic>> getComments(int postId) async {
    final url = Uri.parse('$_baseUrl/comments?post_id=$postId');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return json.decode(response.body) as List<dynamic>;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<int> createComment({required int postId, required int userId, int? parentCommentId, required String content}) async {
    final url = Uri.parse('$_baseUrl/comments');
    print('POST request to: $url');
    final payload = json.encode({
      'post_id': postId,
      'user_id': userId,
      'parent_comment_id': parentCommentId,
      'content': content,
    });
    try {
      final response = await http.post(url, headers: {'Content-Type': 'application/json'}, body: payload).timeout(const Duration(seconds: 10));
      if (response.statusCode == 201 || response.statusCode == 200) {
        final decoded = json.decode(response.body) as Map<String, dynamic>;
        return decoded['id'] as int;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> deleteComment(int commentId, int userId) async {
    final url = Uri.parse('$_baseUrl/comments/$commentId?user_id=$userId');
    print('DELETE request to: $url');
    try {
      final response = await http.delete(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return true;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<int> sharePost(int postId, int userId) async {
    final url = Uri.parse('$_baseUrl/shares');
    print('POST request to: $url');
    final payload = json.encode({'post_id': postId, 'user_id': userId});
    try {
      final response = await http.post(url, headers: {'Content-Type': 'application/json'}, body: payload).timeout(const Duration(seconds: 10));
      if (response.statusCode == 201 || response.statusCode == 200) {
        final decoded = json.decode(response.body) as Map<String, dynamic>;
        return (decoded['id'] as num?)?.toInt() ?? 0;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('KhÃ´ng thá»ƒ káº¿t ná»‘i server: $e');
    }
  }

  Future<List<dynamic>> getNotifications(int userId) async {
    final url = Uri.parse('$_baseUrl/notifications?user_id=$userId');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return json.decode(response.body) as List<dynamic>;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('KhÃ´ng thá»ƒ káº¿t ná»‘i server: $e');
    }
  }

  Future<int> getUnreadNotificationCount(int userId) async {
    final url = Uri.parse('$_baseUrl/notifications/unread_count?user_id=$userId');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final decoded = json.decode(response.body) as Map<String, dynamic>;
        return (decoded['count'] as num?)?.toInt() ?? 0;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('KhÃ´ng thá»ƒ káº¿t ná»‘i server: $e');
    }
  }

  Future<bool> readAllNotifications(int userId) async {
    final url = Uri.parse('$_baseUrl/notifications/read_all');
    print('POST request to: $url');
    final payload = json.encode({'user_id': userId});
    try {
      final response = await http.post(url, headers: {'Content-Type': 'application/json'}, body: payload).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) return true;
      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    } catch (e) {
      throw Exception('KhÃ´ng thá»ƒ káº¿t ná»‘i server: $e');
    }
  }

  Future<bool> readNotification(int notificationId, int userId) async {
    final url = Uri.parse('$_baseUrl/notifications/$notificationId/read');
    print('POST request to: $url');
    final payload = json.encode({'user_id': userId});
    try {
      final response = await http.post(url, headers: {'Content-Type': 'application/json'}, body: payload).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) return true;
      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    } catch (e) {
      throw Exception('KhÃ´ng thá»ƒ káº¿t ná»‘i server: $e');
    }
  }

  // Update simple user info (name, dob). Server should accept PUT /users/:id with JSON body.
  Future<bool> updateUserInfo({required int userId, String? name, String? dob}) async {
    final uri = Uri.parse('$_baseUrl/users/$userId');
    print('POST request to: $uri'); // Changed to POST
    final payload = json.encode({
      if (name != null) 'name': name.replaceAll('\\', '\\\\'),
      if (dob != null) 'dob': dob.replaceAll('\\', '\\\\'),
    });
    try {
      final response = await http.post(uri, headers: {'Content-Type': 'application/json'}, body: payload).timeout(const Duration(seconds: 20)); // Changed to POST
      if (response.statusCode == 200) {
        return true;
      } else {
        // log response for debugging
        // ignore: avoid_print
        print('POST /users response: ${response.statusCode} ${response.body}');
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<List<dynamic>> getAdminPosts({String? search, int? userId}) async {
    final url = Uri.parse('$_baseUrl/admin/posts${search != null && search.isNotEmpty ? '?search=$search' : ''}');
    print('GET request to: $url');
    try {
      final response = await http.get(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return json.decode(response.body) as List<dynamic>;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> approvePost(int postId, {int? userId}) async {
    final url = Uri.parse('$_baseUrl/admin/posts/$postId/approve');
    print('POST request to: $url');
    try {
      final response = await http.post(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return true;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> rejectPost(int postId, {int? userId}) async {
    final url = Uri.parse('$_baseUrl/admin/posts/$postId/reject');
    print('POST request to: $url');
    try {
      final response = await http.post(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return true;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> deletePostAdmin(int postId, {int? userId}) async {
    final url = Uri.parse('$_baseUrl/admin/posts/$postId');
    print('DELETE request to: $url');
    try {
      final response = await http.delete(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return true;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<int> getTotalPosts({DateTime? startDate, DateTime? endDate, int? userId}) async {
    final queryParams = <String, String>{};
    if (startDate != null) queryParams['start_date'] = startDate.toIso8601String().split('T')[0];
    if (endDate != null) queryParams['end_date'] = endDate.toIso8601String().split('T')[0];
    final url = Uri.parse('$_baseUrl/stats/posts/count').replace(queryParameters: queryParams);
    print('GET request to: $url');
    try {
      final response = await http.get(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return data['count'] ?? 0;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<int> getTotalUsers({DateTime? startDate, DateTime? endDate, int? userId}) async {
    final queryParams = <String, String>{};
    if (startDate != null) queryParams['start_date'] = startDate.toIso8601String().split('T')[0];
    if (endDate != null) queryParams['end_date'] = endDate.toIso8601String().split('T')[0];
    final url = Uri.parse('$_baseUrl/stats/users/count').replace(queryParameters: queryParams);
    print('GET request to: $url');
    try {
      final response = await http.get(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return data['count'] ?? 0;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<int> getTotalLikes({DateTime? startDate, DateTime? endDate, int? userId}) async {
    final queryParams = <String, String>{};
    if (startDate != null) queryParams['start_date'] = startDate.toIso8601String().split('T')[0];
    if (endDate != null) queryParams['end_date'] = endDate.toIso8601String().split('T')[0];
    final url = Uri.parse('$_baseUrl/stats/likes/count').replace(queryParameters: queryParams);
    print('GET request to: $url');
    try {
      final response = await http.get(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return data['count'] ?? 0;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<int> getTotalShares({DateTime? startDate, DateTime? endDate, int? userId}) async {
    final queryParams = <String, String>{};
    if (startDate != null) queryParams['start_date'] = startDate.toIso8601String().split('T')[0];
    if (endDate != null) queryParams['end_date'] = endDate.toIso8601String().split('T')[0];
    final url = Uri.parse('$_baseUrl/stats/shares/count').replace(queryParameters: queryParams);
    print('GET request to: $url');
    try {
      final response = await http.get(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return data['count'] ?? 0;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  /// POST /admin/crawl — yêu cầu quyền admin (header x-user-id).
  Future<Map<String, dynamic>> adminCrawl({
    required int userId,
    required List<String> queries,
    Map<String, dynamic>? options,
  }) async {
    final url = Uri.parse('$_baseUrl/admin/crawl');
    final payload = json.encode({
      'queries': queries,
      if (options != null && options.isNotEmpty) 'options': options,
    });
    try {
      final response = await http
          .post(
            url,
            headers: {
              ..._adminHeaders(userId),
              'Content-Type': 'application/json',
            },
            body: payload,
          )
          .timeout(const Duration(minutes: 5));
      final body = response.body;
      if (response.statusCode == 200) {
        return json.decode(body) as Map<String, dynamic>;
      }
      throw Exception('HTTP ${response.statusCode}: $body');
    } catch (e) {
      throw Exception('Crawl thất bại: $e');
    }
  }

  /// POST /admin/fetch-place — lấy địa điểm Google Places và lưu DB (nếu server cấu hình).
  Future<Map<String, dynamic>> adminFetchPlace({
    required int userId,
    required String query,
  }) async {
    final url = Uri.parse('$_baseUrl/admin/fetch-place');
    final payload = json.encode({'query': query.trim()});
    try {
      final response = await http
          .post(
            url,
            headers: {
              ..._adminHeaders(userId),
              'Content-Type': 'application/json',
            },
            body: payload,
          )
          .timeout(const Duration(seconds: 60));
      final body = response.body;
      if (response.statusCode == 200) {
        return json.decode(body) as Map<String, dynamic>;
      }
      throw Exception('HTTP ${response.statusCode}: $body');
    } catch (e) {
      throw Exception('Fetch place thất bại: $e');
    }
  }

  // Disable client-side email verification helpers. Use the server endpoints
  // (/auth/send-code and /auth/verify-code) so SMTP credentials and verification
  // logic remain on the backend and are not embedded in the client app.
  Future<bool> sendVerificationCode({required String email}) async {
    throw UnimplementedError('sendVerificationCode is disabled on the client; call the server endpoints instead.');
  }

  Future<bool> verifyEmailCode({required String email, required String code}) async {
    throw UnimplementedError('verifyEmailCode is disabled on the client; use the server verification flow.');
  }

  Future<List<Map<String, String>>> searchPlaces(String input) async {
    final url = Uri.parse('$_baseUrl/places/autocomplete?input=${Uri.encodeQueryComponent(input)}');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final body = json.decode(response.body) as Map<String, dynamic>;
        final predictions = (body['predictions'] as List<dynamic>? ) ?? [];
        return predictions.map((p) => {
          'description': p['description']?.toString() ?? '',
          'place_id': p['place_id']?.toString() ?? '',
          'lat': p['lat']?.toString() ?? '',
          'lng': p['lng']?.toString() ?? '',
        }).toList();
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }
  Future<String> chatbotSearch(String query) async {
    try {
      final response = await http.get(
        Uri.parse('$_baseUrl/chatbot/search?q=${Uri.encodeComponent(query)}'),
        headers: {'Content-Type': 'application/json'},
      );
      if (response.statusCode == 200) {
        final body = json.decode(response.body) as Map<String, dynamic>;
        return body['response']?.toString() ?? 'Không có phản hồi';
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  /// GET /admin/restaurants — lấy danh sách tất cả quán ăn với nguồn, rating, tổng đánh giá.
  Future<List<dynamic>> getAdminRestaurants({
    int? userId,
    String? search,
    String? source,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    if (userId == null) {
      throw Exception('Thiếu user_id admin');
    }
    final queryParams = <String, String>{};
    if (search != null && search.trim().isNotEmpty) {
      queryParams['search'] = search.trim();
    }
    if (source != null && source.trim().isNotEmpty && source.trim().toLowerCase() != 'all') {
      queryParams['source'] = source.trim();
    }
    if (startDate != null) {
      queryParams['start_date'] = '${startDate.year.toString().padLeft(4, '0')}-${startDate.month.toString().padLeft(2, '0')}-${startDate.day.toString().padLeft(2, '0')}';
    }
    if (endDate != null) {
      queryParams['end_date'] = '${endDate.year.toString().padLeft(4, '0')}-${endDate.month.toString().padLeft(2, '0')}-${endDate.day.toString().padLeft(2, '0')}';
    }
    final url = Uri.parse('$_baseUrl/admin/restaurants').replace(queryParameters: queryParams.isEmpty ? null : queryParams);
    print('GET request to: $url');
    try {
      final response = await http.get(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body) as List<dynamic>;
        return data;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<List<dynamic>> getAdminRestaurantReviews({required int userId, required int restaurantId}) async {
    final url = Uri.parse('$_baseUrl/admin/restaurants/$restaurantId/reviews');
    print('GET request to: $url');
    try {
      final response = await http.get(url, headers: _adminHeaders(userId)).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return json.decode(response.body) as List<dynamic>;
      }
      if (response.statusCode == 404) {
        throw Exception('HTTP 404: Endpoint /admin/restaurants/:id/reviews chưa có trên backend đang chạy. Hãy restart backend.');
      }
      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }
}
