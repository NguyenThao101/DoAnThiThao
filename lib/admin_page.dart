import 'package:flutter/material.dart';
import 'api_service.dart';
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;
import 'dart:convert';

class AdminPage extends StatefulWidget {
  @override
  _AdminPageState createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final api = ApiService();
  Future<List<dynamic>>? _postsFuture;
  List<dynamic>? _posts;
  final TextEditingController _searchController = TextEditingController();
  String _currentSearch = '';

  @override
  void initState() {
    super.initState();
    _loadPosts();
  }

  void _loadPosts() {
    _postsFuture = api.getAdminPosts(search: _currentSearch.isNotEmpty ? _currentSearch : null);
    setState(() {});
  }

  void _search() {
    _currentSearch = _searchController.text.trim();
    _loadPosts();
  }

  Future<void> _approvePost(int postId) async {
    try {
      await api.approvePost(postId);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã duyệt bài viết')));
      _loadPosts();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  Future<void> _rejectPost(int postId) async {
    try {
      await api.rejectPost(postId);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã từ chối bài viết')));
      _loadPosts();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  Future<void> _deletePost(int postId) async {
    try {
      await api.deletePostAdmin(postId);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã xóa bài viết')));
      _loadPosts();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Quản lý bài viết'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'Tìm kiếm...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.search),
                  onPressed: _search,
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<dynamic>>(
              future: _postsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return Center(child: CircularProgressIndicator());
                } else if (snapshot.hasError) {
                  return Center(child: Text('Lỗi: ${snapshot.error}'));
                } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return Center(child: Text('Không có bài viết'));
                } else {
                  _posts = snapshot.data!;
                  return ListView.builder(
                    itemCount: _posts!.length,
                    itemBuilder: (context, index) {
                      final post = _posts![index];
                      final postId = int.tryParse(post['id'].toString()) ?? 0;
                      final restaurantName = post['restaurant_name'] ?? '';
                      final foodName = post['food_name'] ?? '';
                      final userName = post['user_name'] ?? '';
                      final status = post['status'] ?? 'pending';
                      return Card(
                        margin: EdgeInsets.all(8.0),
                        child: Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('$restaurantName - $foodName', style: TextStyle(fontWeight: FontWeight.bold)),
                              Text('Người đăng: $userName'),
                              Text('Trạng thái: $status'),
                              if (post['image'] != null && post['image'].isNotEmpty)
                                Image.network(post['image'], height: 100, fit: BoxFit.cover),
                              if (post['content'] != null && post['content'].isNotEmpty)
                                Text(post['content']),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  if (status != 'approved')
                                    ElevatedButton(
                                      onPressed: () => _approvePost(postId),
                                      child: Text('Duyệt'),
                                    ),
                                  SizedBox(width: 8),
                                  if (status != 'rejected')
                                    ElevatedButton(
                                      onPressed: () => _rejectPost(postId),
                                      style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
                                      child: Text('Từ chối'),
                                    ),
                                  SizedBox(width: 8),
                                  ElevatedButton(
                                    onPressed: () => _deletePost(postId),
                                    style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                                    child: Text('Xóa'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
