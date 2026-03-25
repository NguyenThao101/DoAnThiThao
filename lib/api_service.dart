import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kIsWeb;

class ApiService {
  // Use localhost when running in browser; use Android emulator host for Android.
  final String _baseUrl = kIsWeb ? 'http://localhost:3000' : 'http://10.0.2.2:3000';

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
    final url = Uri.parse('$_baseUrl/posts${search != null && search.isNotEmpty ? '?search=$search' : ''}');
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

  Future<int> createPost({required int userId, required String restaurantName, required String foodName, int? rating, String? content, String? image, String? price}) async {
    final url = Uri.parse('$_baseUrl/posts');
    print('POST request to: $url');

    final payload = json.encode({
      'user_id': userId,
      'restaurant_name': restaurantName,
      'food_name': foodName,
      'rating': rating,
      'content': content,
      'image': image,
      'price': price,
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

  Future<List<dynamic>> getAdminPosts({String? search}) async {
    final url = Uri.parse('$_baseUrl/admin/posts${search != null && search.isNotEmpty ? '?search=$search' : ''}');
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

  Future<bool> approvePost(int postId) async {
    final url = Uri.parse('$_baseUrl/admin/posts/$postId/approve');
    print('POST request to: $url');
    try {
      final response = await http.post(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return true;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> rejectPost(int postId) async {
    final url = Uri.parse('$_baseUrl/admin/posts/$postId/reject');
    print('POST request to: $url');
    try {
      final response = await http.post(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return true;
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<bool> deletePostAdmin(int postId) async {
    final url = Uri.parse('$_baseUrl/admin/posts/$postId');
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

  Future<int> getTotalPosts() async {
    final url = Uri.parse('$_baseUrl/stats/posts/count');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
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

  Future<int> getTotalUsers() async {
    final url = Uri.parse('$_baseUrl/stats/users/count');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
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

  Future<List<Map<String, dynamic>>> getPostsOverTime() async {
    final url = Uri.parse('$_baseUrl/stats/posts/over-time');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body) as List<dynamic>;
        return data.map((e) => e as Map<String, dynamic>).toList();
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }

  Future<List<Map<String, dynamic>>> getUsersOverTime() async {
    final url = Uri.parse('$_baseUrl/stats/users/over-time');
    print('GET request to: $url');
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body) as List<dynamic>;
        return data.map((e) => e as Map<String, dynamic>).toList();
      } else {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      throw Exception('Không thể kết nối server: $e');
    }
  }
}