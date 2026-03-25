import 'package:flutter/material.dart';
import 'api_service.dart';
import 'login_page.dart';
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;

class AdminPage extends StatefulWidget {
  @override
  _AdminPageState createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> with SingleTickerProviderStateMixin {
  final api = ApiService();
  Future<List<dynamic>>? _postsFuture;
  List<dynamic>? _posts;
  final TextEditingController _searchController = TextEditingController();
  String _currentSearch = '';

  // Statistics
  Future<int>? _totalPostsFuture;
  Future<int>? _totalUsersFuture;
  Future<List<Map<String, dynamic>>>? _postsOverTimeFuture;
  Future<List<Map<String, dynamic>>>? _usersOverTimeFuture;

  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _loadPosts();
    _loadStats();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _loadPosts() {
    _postsFuture = api.getAdminPosts(search: _currentSearch.isNotEmpty ? _currentSearch : null);
    setState(() {});
  }

  void _search() {
    _currentSearch = _searchController.text.trim();
    _loadPosts();
  }

  void _loadStats() {
    _totalPostsFuture = api.getTotalPosts();
    _totalUsersFuture = api.getTotalUsers();
    _postsOverTimeFuture = api.getPostsOverTime();
    _usersOverTimeFuture = api.getUsersOverTime();
    setState(() {});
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

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(context: context, builder: (c) {
      return AlertDialog(
        title: Text('Xác nhận'),
        content: Text('Bạn có muốn đăng xuất?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text('Hủy')),
          TextButton(onPressed: () => Navigator.of(c).pop(true), child: Text('Đăng xuất')),
        ],
      );
    });

    if (confirmed == true) {
      await prefs.prefsRemove('user');
      await prefs.prefsRemove('avatar');
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => LoginPage()));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Quản lý bài viết'),
        actions: [
          IconButton(
            icon: Icon(Icons.logout),
            onPressed: _logout,
            tooltip: 'Đăng xuất',
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: 'Bài viết'),
            Tab(text: 'Thống kê'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          Column(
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
          Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FutureBuilder<int>(
                    future: _totalPostsFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return CircularProgressIndicator();
                      } else if (snapshot.hasError) {
                        return Text('Lỗi tải tổng bài viết: ${snapshot.error}');
                      } else {
                        return Text('Tổng số bài viết: ${snapshot.data}');
                      }
                    },
                  ),
                  SizedBox(height: 16),
                  FutureBuilder<int>(
                    future: _totalUsersFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return CircularProgressIndicator();
                      } else if (snapshot.hasError) {
                        return Text('Lỗi tải tổng người dùng: ${snapshot.error}');
                      } else {
                        return Text('Tổng số người dùng: ${snapshot.data}');
                      }
                    },
                  ),
                  SizedBox(height: 16),
                  Text('Bài viết theo thời gian:'),
                  FutureBuilder<List<Map<String, dynamic>>>(
                    future: _postsOverTimeFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return CircularProgressIndicator();
                      } else if (snapshot.hasError) {
                        return Text('Lỗi tải thống kê bài viết: ${snapshot.error}');
                      } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
                        return Text('Không có dữ liệu');
                      } else {
                        return Column(
                          children: snapshot.data!.map((item) {
                            return Text('${item['period']}: ${item['count']} bài viết');
                          }).toList(),
                        );
                      }
                    },
                  ),
                  SizedBox(height: 16),
                  Text('Người dùng theo thời gian:'),
                  FutureBuilder<List<Map<String, dynamic>>>(
                    future: _usersOverTimeFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return CircularProgressIndicator();
                      } else if (snapshot.hasError) {
                        return Text('Lỗi tải thống kê người dùng: ${snapshot.error}');
                      } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
                        return Text('Không có dữ liệu');
                      } else {
                        return Column(
                          children: snapshot.data!.map((item) {
                            return Text('${item['period']}: ${item['count']} người dùng');
                          }).toList(),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
