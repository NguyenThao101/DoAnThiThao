import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'api_service.dart';
import 'login_page.dart';
import 'chatbot_page.dart';
import 'create_post_page.dart';
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;
import 'dart:convert';

enum _AdminNav {
  home,
  dashboard,
  manage,
  restaurants,
  chatbot,
  crawler,
}

class AdminPage extends StatefulWidget {
  @override
  _AdminPageState createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> with TickerProviderStateMixin {
  late ApiService api;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  Future<List<dynamic>>? _postsFuture;
  List<dynamic>? _posts;
  final TextEditingController _searchController = TextEditingController();
  String _currentSearch = '';
  int? _adminUserId;

  DateTime? _startDate;
  DateTime? _endDate;
  Future<int>? _totalPostsFuture;
  Future<int>? _totalUsersFuture;
  Future<int>? _totalLikesFuture;
  Future<int>? _totalSharesFuture;

  late TabController _manageTabController;
  _AdminNav _nav = _AdminNav.dashboard;

  final TextEditingController _restaurantQueryController = TextEditingController();
  final TextEditingController _crawlQueriesController = TextEditingController();
  bool _crawlLoading = false;
  List<Map<String, dynamic>> _crawlTableRows = [];
  String _crawlSourceFilter = 'Tat ca';
  String _crawlRunSource = 'all';
  String _restaurantSourceFilter = 'all';
  DateTime? _restaurantStartDate;
  DateTime? _restaurantEndDate;
  int _restaurantRowsPerPage = PaginatedDataTable.defaultRowsPerPage;
  int _restaurantSortColumnIndex = 0;
  bool _restaurantSortAscending = false;

  Future<List<dynamic>>? _restaurantsFuture;

  static const double _sidebarBreakpoint = 900;
  static const double _sidebarWidth = 268;

  @override
  void initState() {
    super.initState();
    _manageTabController = TabController(length: 2, vsync: this);
    _initApi();
  }

  @override
  void dispose() {
    _manageTabController.dispose();
    _searchController.dispose();
    _restaurantQueryController.dispose();
    _crawlQueriesController.dispose();
    super.dispose();
  }

  Future<void> _initApi() async {
    api = await ApiService.getInstance();
    _loadAdminData();
  }

  Future<void> _loadAdminData() async {
    _startDate = DateTime.now().subtract(const Duration(days: 30));
    _endDate = DateTime.now();
    _loadAdminUser();
  }

  Future<void> _loadAdminUser() async {
    final s = await prefs.prefsGetString('user');
    if (s != null) {
      try {
        final user = jsonDecode(s) as Map<String, dynamic>;
        _adminUserId = user['id'] is int ? user['id'] as int : int.tryParse(user['id']?.toString() ?? '');
      } catch (e) {
        _adminUserId = null;
      }
    }
    _loadPosts();
    _loadStats();
    _loadRestaurants();
  }

  void _loadPosts() {
    _postsFuture = api.getAdminPosts(search: _currentSearch.isNotEmpty ? _currentSearch : null, userId: _adminUserId);
    setState(() {});
  }

  void _search() {
    _currentSearch = _searchController.text.trim();
    _loadPosts();
  }

    void _loadStats() {
    _totalPostsFuture = api.getTotalPosts(startDate: _startDate, endDate: _endDate, userId: _adminUserId);
    _totalUsersFuture = api.getTotalUsers(startDate: _startDate, endDate: _endDate, userId: _adminUserId);
    _totalLikesFuture = api.getTotalLikes(startDate: _startDate, endDate: _endDate, userId: _adminUserId);
    _totalSharesFuture = api.getTotalShares(startDate: _startDate, endDate: _endDate, userId: _adminUserId);
    setState(() {});
    }

  void _loadRestaurants() {
    _restaurantsFuture = api.getAdminRestaurants(
      userId: _adminUserId,
      search: _restaurantQueryController.text.trim().isEmpty ? null : _restaurantQueryController.text.trim(),
      source: _restaurantSourceFilter,
      startDate: _restaurantStartDate,
      endDate: _restaurantEndDate,
    );
    setState(() {});
  }

  Future<void> _selectRestaurantStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _restaurantStartDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: _restaurantEndDate ?? DateTime.now(),
    );
    if (picked != null) {
      setState(() => _restaurantStartDate = picked);
      _loadRestaurants();
    }
  }

  Future<void> _selectRestaurantEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _restaurantEndDate ?? DateTime.now(),
      firstDate: _restaurantStartDate ?? DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      setState(() => _restaurantEndDate = picked);
      _loadRestaurants();
    }
  }

  void _clearRestaurantFilters() {
    _restaurantQueryController.clear();
    setState(() {
      _restaurantSourceFilter = 'all';
      _restaurantStartDate = null;
      _restaurantEndDate = null;
    });
    _loadRestaurants();
  }

  Future<void> _openRestaurantReviewsDialog({required int restaurantId, required String restaurantName}) async {
    if (_adminUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Thiếu thông tin admin')));
      return;
    }
    final reviewsFuture = api.getAdminRestaurantReviews(userId: _adminUserId!, restaurantId: restaurantId);

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          title: Text('Review - $restaurantName'),
          content: SizedBox(
            width: 900,
            height: 480,
            child: FutureBuilder<List<dynamic>>(
              future: reviewsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  final msg = snapshot.error.toString();
                  final hint = msg.contains('HTTP 404')
                      ? 'Endpoint review chưa có trên backend đang chạy. Hãy restart backend đúng thư mục backend.'
                      : null;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Lỗi tải review: $msg', style: const TextStyle(color: Colors.red)),
                      if (hint != null) ...[
                        const SizedBox(height: 8),
                        Text(hint),
                      ],
                    ],
                  );
                }
                final reviews = snapshot.data ?? [];
                if (reviews.isEmpty) {
                  return const Center(child: Text('Quán này chưa có review.'));
                }
                return Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.black.withOpacity(0.06)),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowColor: WidgetStatePropertyAll(cs.surfaceContainerHigh),
                      columns: const [
                        DataColumn(label: Text('Người review')),
                        DataColumn(label: Text('Nội dung')),
                        DataColumn(label: Text('Thời gian')),
                      ],
                      rows: reviews.map((row) {
                        final reviewer = row['reviewer_name']?.toString() ?? 'N/A';
                        final content = row['content']?.toString() ?? '';
                        final reviewTime = row['review_time']?.toString() ?? '';
                        return DataRow(cells: [
                          DataCell(SizedBox(width: 180, child: Text(reviewer))),
                          DataCell(SizedBox(width: 520, child: Text(content.isEmpty ? '(Không có nội dung)' : content))),
                          DataCell(SizedBox(width: 160, child: Text(reviewTime.isEmpty ? 'N/A' : reviewTime))),
                        ]);
                      }).toList(),
                    ),
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Đóng'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _approvePost(int postId) async {
    try {
      await api.approvePost(postId, userId: _adminUserId);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã duyệt bài viết')));
      _loadPosts();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  Future<void> _rejectPost(int postId) async {
    try {
      await api.rejectPost(postId, userId: _adminUserId);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã từ chối bài viết')));
      _loadPosts();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  Future<void> _deletePost(int postId) async {
    try {
      await api.deletePostAdmin(postId, userId: _adminUserId);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã xóa bài viết')));
      _loadPosts();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) {
        return AlertDialog(
          title: const Text('Xác nhận'),
          content: const Text('Bạn có muốn đăng xuất?'),
          actions: [
            TextButton(onPressed: () => Navigator.of(c).pop(false), child: const Text('Hủy')),
            TextButton(onPressed: () => Navigator.of(c).pop(true), child: const Text('Đăng xuất')),
          ],
        );
      },
    );

    if (confirmed == true) {
      await prefs.prefsRemove('user');
      await prefs.prefsRemove('avatar');
      if (mounted) Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => LoginPage()));
    }
  }

  Future<void> _goToUserHome() async {
    // Mark one-time bypass so admin can open user home without immediate redirect.
    await prefs.prefsSetString('allow_admin_home_once', '1');
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
  }

  Future<void> _selectStartDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _startDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked != null && picked != _startDate) {
      setState(() => _startDate = picked);
      _loadStats();
    }
  }

  Future<void> _selectEndDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _endDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked != null && picked != _endDate) {
      setState(() => _endDate = picked);
      _loadStats();
    }
  }


  Future<void> _runCrawl() async {
    final raw = _crawlQueriesController.text.trim();
    final queries = raw.split(RegExp(r'[\r\n]+')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    if (queries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nhập ít nhất một dòng từ khóa crawl')));
      return;
    }
    if (_adminUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Thiếu thông tin admin')));
      return;
    }
    setState(() {
      _crawlLoading = true;
      _crawlTableRows = [];
      _crawlSourceFilter = 'Tat ca';
    });
    try {
      final res = await api.adminCrawl(
        userId: _adminUserId!,
        queries: queries,
        options: {'source': _crawlRunSource},
      );
      setState(() {
        _crawlTableRows = _extractCrawlRows(res);
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Crawl hoàn tất')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _crawlLoading = false);
    }
  }

  String _titleForNav(_AdminNav n) {
    switch (n) {
      case _AdminNav.home:
        return 'Trang chủ';
      case _AdminNav.dashboard:
        return 'Dashboard';
      case _AdminNav.manage:
        return 'Quản lí bài viết';
      case _AdminNav.restaurants:
        return 'Restaurants';
      case _AdminNav.chatbot:
        return 'Chatbot Test';
      case _AdminNav.crawler:
        return 'Crawler';
    }
  }

  void _selectNav(_AdminNav n) {
    if (n == _AdminNav.home) {
      _goToUserHome();
      return;
    }
    setState(() => _nav = n);
    if (n == _AdminNav.manage) {
      _loadPosts();
    }
  }

  Widget _sidebarContent(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHigh,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
              child: Row(
                children: [
                  Icon(Icons.admin_panel_settings_rounded, color: cs.primary, size: 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Admin',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
            _navTile(context, _AdminNav.home, Icons.home_work_rounded, 'Trang chủ'),
            _navTile(context, _AdminNav.dashboard, Icons.dashboard_rounded, 'Dashboard'),
            _navTile(context, _AdminNav.manage, Icons.article_rounded, 'Quản lí bài viết'),
            _navTile(context, _AdminNav.restaurants, Icons.restaurant_menu_rounded, 'Restaurants'),
            _navTile(context, _AdminNav.chatbot, Icons.smart_toy_outlined, 'Chatbot Test'),
            _navTile(context, _AdminNav.crawler, Icons.settings_suggest_rounded, 'Crawler'),
            const Spacer(),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: const Text('Đăng xuất'),
              onTap: _logout,
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _navTile(BuildContext context, _AdminNav nav, IconData icon, String label) {
    final selected = _nav == nav;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: selected ? cs.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            _selectNav(nav);
            if (MediaQuery.sizeOf(context).width < _sidebarBreakpoint) {
              _scaffoldKey.currentState?.closeDrawer();
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 22, color: selected ? cs.onPrimaryContainer : cs.onSurface),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? cs.onPrimaryContainer : cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMainBody() {
    switch (_nav) {
      case _AdminNav.home:
        return _buildDashboard();
      case _AdminNav.dashboard:
        return _buildDashboard();
      case _AdminNav.manage:
        return _buildManage();
      case _AdminNav.restaurants:
        return _buildRestaurants();
      case _AdminNav.chatbot:
        return _buildChatbotEmbedded();
      case _AdminNav.crawler:
        return _buildCrawler();
    }
  }

  Widget _buildDashboard() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _selectStartDate(context),
                  child: Text(
                    _startDate != null ? DateFormat('dd/MM/yyyy').format(_startDate!) : 'Ngày bắt đầu',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _selectEndDate(context),
                  child: Text(
                    _endDate != null ? DateFormat('dd/MM/yyyy').format(_endDate!) : 'Ngày kết thúc',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, c) {
              final w = c.maxWidth;
              final cols = w > 720 ? 2 : 1;
              return GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
                childAspectRatio: 1.35,
                children: [
                  _statCard('Tổng người dùng', _totalUsersFuture),
                  _statCard('Tổng bài viết', _totalPostsFuture),
                  _statCard('Tổng lượt thích', _totalLikesFuture),
                  _statCard('Tổng lượt chia sẻ', _totalSharesFuture),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _statCard(String title, Future<int>? future) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.black.withOpacity(0.06)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            FutureBuilder<int>(
              future: future,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const CircularProgressIndicator();
                }
                if (snapshot.hasError) {
                  return const Text('Lỗi', style: TextStyle(color: Colors.red));
                }
                return Text('${snapshot.data ?? 0}', style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800));
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildManage() {
    return Column(
      children: [
        Material(
          color: Theme.of(context).colorScheme.surface,
          child: TabBar(
            controller: _manageTabController,
            tabs: const [
              Tab(text: 'Bài viết'),
              Tab(text: 'Người dùng'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _manageTabController,
            children: [
              _buildPostsPanel(),
              _buildUsersPanel(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPostsPanel() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'Tìm kiếm bài viết...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              IconButton(icon: const Icon(Icons.search), onPressed: _search),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'Làm mới bài viết',
                onPressed: _loadPosts,
              ),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<List<dynamic>>(
            future: _postsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('Lỗi: ${snapshot.error}'));
              }
              if (!snapshot.hasData || snapshot.data!.isEmpty) {
                return const Center(child: Text('Không có bài viết'));
              }
              _posts = snapshot.data!;
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                itemCount: _posts!.length,
                itemBuilder: (context, index) {
                  final post = _posts![index];
                  final postId = int.tryParse(post['id'].toString()) ?? 0;
                  final restaurantName = post['restaurant_name'] ?? '';
                  final foodName = post['food_name'] ?? '';
                  final userName = post['user_name'] ?? '';
                  final status = post['status'] ?? 'pending';
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: Colors.black.withOpacity(0.06)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('$restaurantName — $foodName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                          const SizedBox(height: 4),
                          Text('Người đăng: $userName'),
                          Text('Trạng thái: $status'),
                          if (_parseImageUrls(post['image']).isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Builder(
                              builder: (context) {
                                final imageUrls = _parseImageUrls(post['image']);
                                if (imageUrls.isEmpty) return const SizedBox.shrink();

                                return SizedBox(
                                  height: 120,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: imageUrls.length,
                                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                                    itemBuilder: (context, imageIndex) {
                                      final imageUrl = imageUrls[imageIndex];
                                      return ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: Image.network(
                                          imageUrl,
                                          width: 160,
                                          height: 120,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => Container(
                                            width: 160,
                                            height: 120,
                                            color: Colors.grey.shade200,
                                            alignment: Alignment.center,
                                            child: const Icon(Icons.broken_image_outlined),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                );
                              },
                            ),
                          ],
                          if (post['content'] != null && post['content'].toString().isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(post['content'].toString()),
                          ],
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.end,
                            children: [
                              if (status != 'approved')
                                FilledButton(onPressed: () => _approvePost(postId), child: const Text('Duyệt')),
                              if (status != 'rejected')
                                FilledButton(
                                  onPressed: () => _rejectPost(postId),
                                  style: FilledButton.styleFrom(backgroundColor: Colors.orange),
                                  child: const Text('Từ chối'),
                                ),
                              FilledButton(
                                onPressed: () => _deletePost(postId),
                                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                                child: const Text('Xóa'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildUsersPanel() {
    return FutureBuilder<List<dynamic>>(
      future: api.getUsers(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text('Lỗi: ${snapshot.error}'));
        }
        final users = snapshot.data ?? [];
        if (users.isEmpty) {
          return const Center(child: Text('Không có người dùng'));
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          itemCount: users.length,
          itemBuilder: (context, i) {
            final u = users[i] as Map<String, dynamic>;
            final name = u['name']?.toString() ?? '';
            final email = u['email']?.toString() ?? '';
            final role = u['role']?.toString() ?? '';
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: Colors.black.withOpacity(0.06)),
              ),
              child: ListTile(
                leading: CircleAvatar(
                  child: Text(name.isNotEmpty ? name[0].toUpperCase() : '?'),
                ),
                title: Text(name.isEmpty ? '(Chưa có tên)' : name),
                subtitle: Text(email),
                trailing: role.isNotEmpty
                    ? Chip(label: Text(role), visualDensity: VisualDensity.compact)
                    : null,
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildRestaurants() {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Danh sach quan an',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SizedBox(
                width: 320,
                child: TextField(
                  controller: _restaurantQueryController,
                  onSubmitted: (_) => _loadRestaurants(),
                  decoration: InputDecoration(
                    labelText: 'Tim kiem',
                    hintText: 'Ten quan hoac dia chi',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      onPressed: _loadRestaurants,
                      icon: const Icon(Icons.arrow_forward_rounded),
                    ),
                    filled: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
              ),
              SizedBox(
                width: 180,
                child: DropdownButtonFormField<String>(
                  initialValue: _restaurantSourceFilter,
                  decoration: InputDecoration(
                    labelText: 'Nguon',
                    filled: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('All')),
                    DropdownMenuItem(value: 'google', child: Text('GG Map')),
                    DropdownMenuItem(value: 'foody', child: Text('Foody')),
                  ],
                  onChanged: (value) {
                    setState(() => _restaurantSourceFilter = value ?? 'all');
                    _loadRestaurants();
                  },
                ),
              ),
              OutlinedButton.icon(
                onPressed: _selectRestaurantStartDate,
                icon: const Icon(Icons.date_range_outlined),
                label: Text(
                  _restaurantStartDate == null ? 'Tu ngay crawl' : DateFormat('dd/MM/yyyy').format(_restaurantStartDate!),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _selectRestaurantEndDate,
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  _restaurantEndDate == null ? 'Den ngay crawl' : DateFormat('dd/MM/yyyy').format(_restaurantEndDate!),
                ),
              ),
              TextButton.icon(
                onPressed: _clearRestaurantFilters,
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: const Text('Xoa loc'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          FutureBuilder<List<dynamic>>(
            future: _restaurantsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('Loi: ${snapshot.error}'));
              }
              final restaurants = (snapshot.data ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
              if (restaurants.isEmpty) {
                return const Center(child: Text('Khong co quan an nao'));
              }
              final source = _RestaurantTableSource(
                rows: restaurants,
                onOpenReviews: (restaurantId, restaurantName) => _openRestaurantReviewsDialog(
                  restaurantId: restaurantId,
                  restaurantName: restaurantName,
                ),
                onCreatePost: _createPostFromRestaurant,
              );
              return Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.black.withOpacity(0.06)),
                ),
                child: PaginatedDataTable(
                  header: Text('Tong so quan: ' + restaurants.length.toString()),
                  rowsPerPage: _restaurantRowsPerPage > restaurants.length && restaurants.isNotEmpty ? restaurants.length : _restaurantRowsPerPage,
                  availableRowsPerPage: const [5, 10, 20, 50],
                  onRowsPerPageChanged: (value) {
                    if (value == null) return;
                    setState(() => _restaurantRowsPerPage = value);
                  },
                  sortColumnIndex: _restaurantSortColumnIndex,
                  sortAscending: _restaurantSortAscending,
                  columns: [
                    DataColumn(
                      label: const Text('ID'),
                      onSort: (index, ascending) {
                        setState(() {
                          _restaurantSortColumnIndex = index;
                          _restaurantSortAscending = ascending;
                          restaurants.sort((a, b) => _compareValues(a['id'], b['id'], ascending));
                        });
                      },
                    ),
                    DataColumn(
                      label: const Text('Ten quan'),
                      onSort: (index, ascending) {
                        setState(() {
                          _restaurantSortColumnIndex = index;
                          _restaurantSortAscending = ascending;
                          restaurants.sort((a, b) => _compareValues(a['name'], b['name'], ascending));
                        });
                      },
                    ),
                    const DataColumn(label: Text('Nguon')),
                    const DataColumn(label: Text('Rating')),
                    const DataColumn(label: Text('Tong danh gia')),
                    DataColumn(
                      label: const Text('Thoi gian crawl'),
                      onSort: (index, ascending) {
                        setState(() {
                          _restaurantSortColumnIndex = index;
                          _restaurantSortAscending = ascending;
                          restaurants.sort((a, b) => _compareValues(a['crawled_at'], b['crawled_at'], ascending));
                        });
                      },
                    ),
                    const DataColumn(label: Text('Xem review')),
                    const DataColumn(label: Text('Tao bai viet')),
                  ],
                  source: source,
                ),
              );
            },
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  Widget _buildChatbotEmbedded() {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.black.withOpacity(0.06)),
        ),
        clipBehavior: Clip.antiAlias,
        child: const ChatbotPage(embedded: true),
      ),
    );
  }

  Widget _buildCrawler() {
    final cs = Theme.of(context).colorScheme;
    final filteredRows = _filteredCrawlRows();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Chạy crawler trên server (POST /admin/crawl). Mỗi dòng là một từ khóa / truy vấn.',
            style: TextStyle(color: cs.onSurfaceVariant, height: 1.35),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _crawlQueriesController,
            maxLines: 8,
            decoration: InputDecoration(
              alignLabelWithHint: true,
              labelText: 'Danh sách truy vấn',
              hintText: 'phở hà nội\nbún chả hoàn kiếm',
              filled: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: const [
              DropdownMenuItem(value: 'all', child: Text('Tat ca')),
              DropdownMenuItem(value: 'google', child: Text('GG Map')),
              DropdownMenuItem(value: 'foody', child: Text('Foody')),
            ].map((item) {
              final value = item.value!;
              final label = ((item.child as Text).data ?? value);
              return ChoiceChip(
                label: Text(label),
                selected: false,
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'all', label: Text('Tat ca')),
              ButtonSegment(value: 'google', label: Text('GG Map')),
              ButtonSegment(value: 'foody', label: Text('Foody')),
            ],
            selected: {_crawlRunSource},
            onSelectionChanged: (selection) {
              if (selection.isEmpty) return;
              setState(() => _crawlRunSource = selection.first);
            },
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _crawlLoading ? null : _runCrawl,
            icon: _crawlLoading
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.play_arrow_rounded),
            label: Text(_crawlLoading ? 'Đang crawl...' : 'Chạy Crawler'),
          ),
          if (_crawlTableRows.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Bảng kết quả crawl', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: ['Tat ca', 'GG Map', 'Foody']
                  .map(
                    (option) => ChoiceChip(
                      label: Text(option),
                      selected: _crawlSourceFilter == option,
                      onSelected: (_) => setState(() => _crawlSourceFilter = option),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withOpacity(0.3),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.black.withOpacity(0.06)),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SingleChildScrollView(
                  child: filteredRows.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text('Không có dữ liệu cho nguồn $_crawlSourceFilter'),
                        )
                      : DataTable(
                          headingRowColor: WidgetStatePropertyAll(cs.surfaceContainerHigh),
                          columns: const [
                            DataColumn(label: Text('Tên quán')),
                            DataColumn(label: Text('Địa chỉ')),
                            DataColumn(label: Text('Nguồn crawl')),
                            DataColumn(label: Text('Rating')),
                            DataColumn(label: Text('Tổng đánh giá')),
                            DataColumn(label: Text('Đóng cửa')),
                            DataColumn(label: Text('Mở cửa')),
                            DataColumn(label: Text('Link GG Map')),
                          ],
                          rows: filteredRows
                              .map(
                                (row) => DataRow(
                                  cells: [
                                    DataCell(SizedBox(width: 180, child: Text(_cellText(row['name'])))),
                                    DataCell(SizedBox(width: 220, child: Text(_cellText(row['address'])))),
                                    DataCell(SizedBox(width: 110, child: Text(_cellText(row['source'])))),
                                    DataCell(Text(_cellText(row['rating']))),
                                    DataCell(Text(_cellText(row['totalReviews']))),
                                    DataCell(Text(_cellText(row['closeTime']))),
                                    DataCell(Text(_cellText(row['openTime']))),
                                    DataCell(
                                      SizedBox(
                                        width: 260,
                                        child: SelectableText(
                                          _cellText(row['googleMapUrl']),
                                          maxLines: 2,
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                              .toList(),
                        ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _createPostFromRestaurant(Map<String, dynamic> restaurant) async {
    final name = restaurant['name']?.toString() ?? '';
    final address = restaurant['address']?.toString() ?? '';
    final rating = restaurant['rating']?.toString();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CreatePostPage(
        initialRestaurantName: name,
        initialAddress: address,
        initialRating: rating,
      ),
    ));

    // Ensure admin moderation list reflects newly created posts immediately.
    _loadPosts();
  }

  List<Map<String, dynamic>> _extractCrawlRows(Map<String, dynamic> res) {
    final rows = <Map<String, dynamic>>[];
    final progress = res['progress'];
    if (progress is! List) return rows;

    for (final p in progress) {
      if (p is! Map) continue;
      final source = _normalizeSource((p['source'] ?? p['crawler'] ?? 'google').toString());
      final results = p['results'];
      if (results is! List) continue;
      for (final item in results) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final href = map['href']?.toString();
        rows.add({
          'name': map['name'],
          'address': _normalizeAddress(map['address']),
          'source': _normalizeSource((map['source'] ?? source).toString()),
          'rating': map['rating'],
          'totalReviews': map['totalReviews'] ?? map['total_reviews'],
          'closeTime': map['closeTime'] ?? map['closing_time'] ?? map['closingTime'],
          'openTime': map['openTime'] ?? map['opening_time'] ?? map['openingTime'],
          'googleMapUrl': map['googleMapUrl'] ?? map['google_map_url'] ?? href,
        });
      }
    }
    return rows;
  }

  String _normalizeSource(String raw) {
    final value = raw.toLowerCase().trim();
    if (value.contains('foody')) return 'Foody';
    if (value.contains('google') || value.contains('gg')) return 'GG Map';
    return raw.isEmpty ? 'N/A' : raw;
  }

  String _normalizeAddress(dynamic value) {
    final address = _cellText(value);
    final lower = address.toLowerCase();
    if (lower.startsWith('closes ') || lower.startsWith('opens ') || lower.contains('dong cua luc') || lower.contains('mo cua luc')) {
      return 'N/A';
    }
    return address;
  }

  String _cellText(dynamic value) {
    if (value == null) return 'N/A';
    final s = value.toString().trim();
    return s.isEmpty ? 'N/A' : s;
  }

  String _normalizeImageUrl(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';

    if (s.startsWith('[') && s.endsWith(']')) {
      final inner = s.substring(1, s.length - 1).trim();
      if ((inner.startsWith('http://') || inner.startsWith('https://')) &&
          !inner.contains(',')) {
        s = inner;
      }
    }

    try {
      final decoded = json.decode(s);
      if (decoded is String) {
        var value = decoded.trim();
        if ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'"))) {
          value = value.substring(1, value.length - 1);
        }
        if (value.startsWith('http')) return value;
        if (value.startsWith('/')) return api.baseUrl + value;
        if (!value.contains('/') &&
            (value.contains('-upload.') ||
                value.startsWith('upload_') ||
                value.contains('.jpg') ||
                value.contains('.jpeg') ||
                value.contains('.png') ||
                value.contains('.webp'))) {
          return '${api.baseUrl}/uploads/$value';
        }
        return '${api.baseUrl}/$value';
      }
    } catch (_) {}

    if (s.startsWith('http')) return s;
    if (s.startsWith('/')) return api.baseUrl + s;
    if (!s.contains('/') && (s.contains('-upload.') || s.startsWith('upload_') || s.contains('.jpg') || s.contains('.jpeg') || s.contains('.png') || s.contains('.webp'))) {
      return '${api.baseUrl}/uploads/$s';
    }
    return '${api.baseUrl}/$s';
  }

  List<String> _parseImageUrls(dynamic rawImage) {
    if (rawImage == null) return [];
    if (rawImage is List) {
      return rawImage
          .map((s) => _normalizeImageUrl(s.toString()))
          .where((s) => s.isNotEmpty)
          .toList();
    }

    final image = rawImage.toString();
    if (image.trim().isEmpty) return [];
    try {
      final decoded = json.decode(image);
      if (decoded is List) {
        return decoded
            .map((s) => _normalizeImageUrl(s.toString()))
            .where((s) => s.isNotEmpty)
            .toList();
      } else if (decoded is String) {
        final url = _normalizeImageUrl(decoded);
        return url.isEmpty ? [] : [url];
      }
    } catch (_) {}

    if (image.contains(',')) {
      return image
          .split(',')
          .map((s) => _normalizeImageUrl(s.trim()))
          .where((s) => s.isNotEmpty)
          .toList();
    }

    final url = _normalizeImageUrl(image);
    return url.isEmpty ? [] : [url];
  }

  List<Map<String, dynamic>> _filteredCrawlRows() {
    if (_crawlSourceFilter == 'Tat ca') return _crawlTableRows;
    return _crawlTableRows.where((row) => _cellText(row['source']) == _crawlSourceFilter).toList();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= _sidebarBreakpoint;
    final sidebar = SizedBox(
      width: _sidebarWidth,
      child: _sidebarContent(context),
    );

    return Scaffold(
      key: _scaffoldKey,
      drawer: wide ? null : Drawer(child: _sidebarContent(context)),
      appBar: AppBar(
        title: Text(_titleForNav(_nav)),
        leading: wide
            ? null
            : IconButton(
                icon: const Icon(Icons.menu_rounded),
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              ),
        automaticallyImplyLeading: !wide,
        actions: [
          if (wide)
            IconButton(
              icon: const Icon(Icons.logout_rounded),
              tooltip: 'Đăng xuất',
              onPressed: _logout,
            ),
        ],
      ),
      body: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                sidebar,
                VerticalDivider(width: 1, thickness: 1, color: Theme.of(context).dividerColor),
                Expanded(child: _buildMainBody()),
              ],
            )
          : _buildMainBody(),
    );
  }
}

int _compareValues(dynamic a, dynamic b, bool ascending) {
  int result;
  if (a == null && b == null) {
    result = 0;
  } else if (a == null) {
    result = -1;
  } else if (b == null) {
    result = 1;
  } else if (a is num && b is num) {
    result = a.compareTo(b);
  } else {
    result = a.toString().toLowerCase().compareTo(b.toString().toLowerCase());
  }
  return ascending ? result : -result;
}

class _RestaurantTableSource extends DataTableSource {
  _RestaurantTableSource({
    required this.rows,
    required this.onOpenReviews,
    required this.onCreatePost,
  });

  final List<Map<String, dynamic>> rows;
  final void Function(int restaurantId, String restaurantName) onOpenReviews;
  final void Function(Map<String, dynamic> restaurant) onCreatePost;

  String _text(dynamic value) {
    if (value == null) return 'N/A';
    final text = value.toString().trim();
    return text.isEmpty ? 'N/A' : text;
  }

  String _formatTimestamp(dynamic value) {
    if (value == null) return 'N/A';
    final parsed = DateTime.tryParse(value.toString());
    if (parsed == null) return _text(value);
    return DateFormat('dd/MM/yyyy HH:mm').format(parsed.toLocal());
  }

  @override
  DataRow? getRow(int index) {
    if (index >= rows.length) return null;
    final restaurant = rows[index];
    final id = restaurant['id'] is int
        ? restaurant['id'] as int
        : int.tryParse(restaurant['id']?.toString() ?? '') ?? 0;
    final name = _text(restaurant['name']);
    final sources = _text(restaurant['sources']);
    final rating = restaurant['rating']?.toString() ?? 'N/A';
    final totalReviews = restaurant['total_reviews']?.toString() ?? '0';

    return DataRow.byIndex(
      index: index,
      cells: [
        DataCell(Text(id.toString())),
        DataCell(
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(name, overflow: TextOverflow.ellipsis),
          ),
        ),
        DataCell(
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(sources, overflow: TextOverflow.ellipsis),
          ),
        ),
        DataCell(Text(rating)),
        DataCell(Text(totalReviews)),
        DataCell(Text(_formatTimestamp(restaurant['crawled_at']))),
        DataCell(
          TextButton(
            onPressed: id == 0 ? null : () => onOpenReviews(id, name),
            child: const Text('Xem'),
          ),
        ),
        DataCell(
          FilledButton.tonalIcon(
            onPressed: () => onCreatePost(restaurant),
            icon: const Icon(Icons.post_add_rounded, size: 18),
            label: const Text('Tao bai'),
          ),
        ),
      ],
    );
  }

  @override
  bool get isRowCountApproximate => false;

  @override
  int get rowCount => rows.length;

  @override
  int get selectedRowCount => 0;
}
