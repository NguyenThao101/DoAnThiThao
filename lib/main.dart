import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'dart:io' show Platform;
import 'api_service.dart';
import 'register_page.dart';
import 'login_page.dart';
import 'create_post_page.dart';
import 'profile_page.dart';
import 'comments_page.dart';
import 'notifications_page.dart';
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;
import 'src/event_bus.dart';
import 'dart:async';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'admin_page.dart';
import 'chatbot_page.dart';
import 'package:app_links/app_links.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  runApp(MyApp());
}

class MyApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'eat go',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: false,
        colorSchemeSeed: const Color(0xFF6D28D9),
        brightness: Brightness.light,
        appBarTheme: const AppBarTheme(centerTitle: true),
        iconTheme: IconThemeData(color: Colors.black),
        fontFamily: GoogleFonts.roboto().fontFamily,
      ),
      home: HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  @override
  _HomePageState createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late ApiService api;
  int _currentIndex = 0;
  StreamSubscription? _deepLinkSubscription;

  // Likes state for feed
  final Map<int, int> _likeCounts = {};
  final Set<int> _likedPostIds = {};
  bool _loadingLikes = false;
  // Track which posts we've already fetched likes for to avoid repeated requests
  final Set<int> _likesFetched = {};

  // Cache the posts future so FutureBuilder doesn't re-run the request on every rebuild
  Future<List<dynamic>>? _postsFuture;
  // Keep last posts loaded in-memory for immediate UI updates
  List<dynamic>? _lastPosts;
  // throttle refreshs to avoid tight refetch loops
  DateTime? _lastRefreshAt;
  final Duration _refreshThrottle = Duration(milliseconds: 800);

  // Search functionality
  final TextEditingController _searchController = TextEditingController();
  String _currentSearch = '';

  // User state
  Map<String, dynamic>? _user;
  int _notificationUnreadCount = 0;

  @override
  void initState() {
    super.initState();
    _initApi();
    // _postsFuture = api.getPosts(); // move to after init
    // listen for global post changes (created/deleted) to refresh feed
    _eventSub = eventStream.listen((e) {
      if (e == 'posts_changed') {
        _refreshPosts();
      } else if (e.startsWith('post_deleted:')) {
        final parts = e.split(':');
        if (parts.length == 2) {
          final id = int.tryParse(parts[1]) ?? 0;
          if (id > 0) {
            // remove from in-memory list for instant feedback
            if (_lastPosts != null) {
              if (mounted) setState(() {
                _lastPosts!.removeWhere((p) {
                  final pid = p['id'];
                  final pv = pid != null ? int.tryParse(pid.toString()) ?? 0 : 0;
                  return pv == id;
                });
              });
            }
            // also refresh from server in background
            _refreshPosts();
          }
        }
      }
    });

    // Handle deep links for email verification (mobile only)
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      final appLinks = AppLinks();
      _deepLinkSubscription = appLinks.uriLinkStream.listen((Uri? uri) {
        if (uri != null) {
          _handleDeepLink(uri.toString());
        }
      }, onError: (err) {
        print('Deep link error: $err');
      });
    }

    // Check if user is admin and navigate accordingly
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUserRole();
    });
    _loadUser();
  }

  Future<void> _initApi() async {
    // Assign a chained Future immediately so the UI shows a loading state
    // while ApiService initializes and posts are fetched. This prevents
    // the UI from treating a null future as "no posts" on first render.
    final chained = ApiService.getInstance().then((inst) async {
      api = inst;
      // Try initial fetch
      try {
        var posts = await api.getPosts();
        // If the server returned an empty list on first try, wait briefly and retry once.
        if (posts.isEmpty) {
          await Future.delayed(const Duration(milliseconds: 500));
          posts = await api.getPosts();
        }
        return posts;
      } catch (e) {
        // Propagate error to UI
        rethrow;
      }
    });

    if (mounted) setState(() {
      _postsFuture = chained;
    });
    // Await so that api is fully initialized for any synchronous callers later
    try {
      await chained;
    } catch (_) {
      // ignore; FutureBuilder will show the error
    }
  }

  StreamSubscription<String>? _eventSub;

  @override
  void dispose() {
    _eventSub?.cancel();
    _deepLinkSubscription?.cancel();
    super.dispose();
  }

  void _handleDeepLink(String link) {
    final uri = Uri.parse(link);
    if (uri.scheme == 'thu-do-an') {
      if (uri.host == 'verify-success') {
        final email = uri.queryParameters['email'] ?? '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Email xác nhận thành công! Vui lòng đăng ký tài khoản.'))
        );
        // Emit event to notify registration page
        emitEvent('email_verified:$email');
        // Update registration page to show email verified
        if (mounted) {
          setState(() {
            // You can update state here if needed
          });
        }
      } else if (uri.host == 'verify-failed') {
        final error = uri.queryParameters['error'] ?? 'Unknown error';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Xác nhận email thất bại: $error'), backgroundColor: Colors.red)
        );
      }
    }
  }

  Future<void> _fetchLikesForPosts(List<dynamic> posts) async {
    final s = await prefs.prefsGetString('user');
    int? userId;
    if (s != null) {
      try {
        final m = jsonDecode(s) as Map<String, dynamic>;
        userId = m['id'] is int ? m['id'] as int : int.tryParse(m['id']?.toString() ?? '');
      } catch (e) {
        userId = null;
      }
    }
    // Build local maps and apply a single setState at the end to avoid many rebuilds
    if (mounted) setState(() => _loadingLikes = true);
    final Map<int, int> newCounts = {};
    final Set<int> newLiked = {};
    try {
      for (final p in posts) {
        final idv = p['id'];
        if (idv == null) continue;
        final id = int.tryParse(idv.toString()) ?? 0;
        if (id <= 0) continue;
        if (_likesFetched.contains(id)) continue; // already fetched for this post
        try {
          final count = await api.getLikeCount(id);
          newCounts[id] = count;
          if (userId != null) {
            final liked = await api.hasLiked(id, userId);
            if (liked) newLiked.add(id);
          }
          _likesFetched.add(id);
        } catch (e) {
          // ignore per-post errors
        }
      }
    } finally {
      if (mounted) setState(() {
        _loadingLikes = false;
        _likeCounts.addAll(newCounts);
        for (final id in newLiked) _likedPostIds.add(id);
      });
    }
  }

  Future<void> _toggleLike(int postId) async {
    final s = await prefs.prefsGetString('user');
    if (s == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Vui lòng đăng nhập để thả tim')));
      return;
    }
    int? userId;
    try {
      final m = jsonDecode(s) as Map<String, dynamic>;
      userId = m['id'] is int ? m['id'] as int : int.tryParse(m['id']?.toString() ?? '');
    } catch (e) {
      return;
    }
    if (userId == null) return;

    final already = _likedPostIds.contains(postId);
    // Optimistic update (single setState), avoid multiple rapid rebuilds
    if (mounted) setState(() {
      if (already) {
        _likedPostIds.remove(postId);
        _likeCounts[postId] = (_likeCounts[postId] ?? 1) - 1;
      } else {
        _likedPostIds.add(postId);
        _likeCounts[postId] = (_likeCounts[postId] ?? 0) + 1;
      }
    });

    try {
      if (already) await api.unlikePost(postId, userId);
      else await api.likePost(postId, userId);
      final fresh = await api.getLikeCount(postId);
      if (mounted) setState(() {
        _likeCounts[postId] = fresh;
        if (fresh <= 0) _likedPostIds.remove(postId);
        // mark as fetched so we don't refetch repeatedly
        _likesFetched.add(postId);
      });
    } catch (e) {
      // revert on error
      if (mounted) setState(() {
        if (already) {
          _likedPostIds.add(postId);
          _likeCounts[postId] = (_likeCounts[postId] ?? 0) + 1;
        } else {
          _likedPostIds.remove(postId);
          _likeCounts[postId] = (_likeCounts[postId] ?? 1) - 1;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi khi cập nhật tim: $e')));
    }
  }

  // Schedule fetching likes for displayed posts only when needed
  void _maybeFetchLikes(List<dynamic> posts) {
    if (posts.isEmpty) return;
    bool need = false;
    for (final p in posts) {
      final idv = p['id'];
      final id = idv != null ? int.tryParse(idv.toString()) ?? 0 : 0;
      if (id > 0 && !_likesFetched.contains(id)) {
        need = true;
        break;
      }
    }
    if (need && !_loadingLikes) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _fetchLikesForPosts(posts);
      });
    }
  }

  void _refreshPosts() {
    final now = DateTime.now();
    if (_lastRefreshAt != null && now.difference(_lastRefreshAt!) < _refreshThrottle) {
      // ignore too-frequent refresh
      // ignore: avoid_print
      print('Skipping refreshPosts due to throttle');
      return;
    }
    _lastRefreshAt = now;
    if (mounted) setState(() {
      // clear in-memory cache so the FutureBuilder will replace it when new data arrives
      _lastPosts = null;
      _postsFuture = api.getPosts(search: _currentSearch);
      _likesFetched.clear(); // clear likes cache so likes will be refetched for new posts
    });
  }

  void _performSearch(String query) {
    if (mounted) setState(() {
      _currentSearch = query.trim();
      _lastPosts = null;
      _postsFuture = api.getPosts(search: _currentSearch);
      _likesFetched.clear();
    });
  }

  String _normalizeImageUrl(String image) {
    if (image.isEmpty) return '';
    final s = image.trim();
    if (s.startsWith('[') && s.endsWith(']')) {
      final inner = s.substring(1, s.length - 1).trim();
      var value = inner;
      if ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'"))) {
        value = value.substring(1, value.length - 1);
      }
      if (value.startsWith('http')) return value;
    }
    if (s.startsWith('http')) return s;
    if (s.startsWith('/')) return api.baseUrl + s;
    return '${api.baseUrl}/$s';
  }

  List<String> _parseImageUrls(dynamic rawImage) {
    if (rawImage == null) return [];
    if (rawImage is List) {
      return rawImage.map((s) => _normalizeImageUrl(s.toString())).where((s) => s.isNotEmpty).toList();
    }

    final image = rawImage.toString();
    if (image.trim().isEmpty) return [];
    try {
      final decoded = json.decode(image);
      if (decoded is List) {
        return decoded.map((s) => _normalizeImageUrl(s.toString())).where((s) => s.isNotEmpty).toList();
      } else if (decoded is String) {
        final url = _normalizeImageUrl(decoded);
        return url.isEmpty ? [] : [url];
      }
    } catch (_) {}

    if (image.contains(',')) {
      return image.split(',').map((s) => _normalizeImageUrl(s.trim())).where((s) => s.isNotEmpty).toList();
    }
    final url = _normalizeImageUrl(image);
    return url.isEmpty ? [] : [url];
  }

  Widget _buildPostCard(Map<String, dynamic> p) {
    final author = (p['user_name'] ?? 'Người dùng').toString();
    final restaurant = (p['restaurant_name'] ?? '').toString();
    final food = (p['food_name'] ?? '').toString();
    final rating = p['rating']?.toString() ?? '';
    final content = (p['content'] ?? '').toString();
    final rawImage = p['image'];
    final created = (p['created_at'] ?? '').toString();
    final pid = p['id'] != null ? int.tryParse(p['id'].toString()) ?? 0 : 0;
    final address = (p['address'] ?? '').toString();
    final lat = p['lat'] != null ? double.tryParse(p['lat'].toString()) : null;
    final lng = p['lng'] != null ? double.tryParse(p['lng'].toString()) : null;

    String? authorAvatar;
    if (p['user_avatar'] != null && p['user_avatar'].toString().isNotEmpty) {
      final s = p['user_avatar'].toString();
      authorAvatar = s.startsWith('http') ? s : (api.baseUrl + s);
    }

    final liked = _likedPostIds.contains(pid);
    final likeCount = _likeCounts[pid] ?? 0;
    final colorScheme = Theme.of(context).colorScheme;

    final imageUrls = _parseImageUrls(rawImage);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: Card(
        elevation: 0,
        color: Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: Colors.black.withValues(alpha: 0.06)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: colorScheme.primary.withValues(alpha: 0.10),
                    backgroundImage: authorAvatar != null ? NetworkImage(authorAvatar) as ImageProvider : null,
                    child: authorAvatar == null
                        ? Text(author.isNotEmpty ? author[0].toUpperCase() : 'U', style: TextStyle(color: colorScheme.primary))
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        GestureDetector(
                          onTap: () {
                            final authorId = int.tryParse(p['user_id']?.toString() ?? '');
                            if (authorId == null) return;
                            Navigator.of(context).push(
                              MaterialPageRoute(builder: (_) => ProfilePage(viewedUserId: authorId)),
                            );
                          },
                          child: Text(author, style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(height: 2),
                        Text(created, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () {},
                    icon: Icon(Icons.more_horiz, color: Colors.grey.shade700),
                    tooltip: 'Tuỳ chọn',
                  ),
                ],
              ),
            ),
            if (imageUrls.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: _PostImageCarousel(imageUrls: imageUrls),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (restaurant.isNotEmpty || food.isNotEmpty)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (restaurant.isNotEmpty)
                          _Pill(
                            icon: Icons.place_outlined,
                            label: restaurant,
                          ),
                        if (food.isNotEmpty)
                          _Pill(
                            icon: Icons.restaurant_menu,
                            label: food,
                          ),
                        if (p['price'] != null && p['price'].toString().isNotEmpty)
                          _Pill(
                            icon: Icons.payments_outlined,
                            label: p['price'].toString(),
                            tone: _PillTone.success,
                          ),
                      ],
                    ),
                  if (rating.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Icon(Icons.star_rounded, color: Colors.amber.shade700, size: 20),
                        const SizedBox(width: 4),
                        Text('$rating/5', style: const TextStyle(fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ],
                  if (content.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      content,
                      style: TextStyle(color: Colors.grey.shade900, height: 1.25),
                    ),
                  ],
                  if (address.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    GestureDetector(
                      onTap: () async {
                        if (lat != null && lng != null) {
                          final url = 'https://www.google.com/maps?q=$lat,$lng';
                          if (await canLaunchUrl(Uri.parse(url))) {
                            await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                          }
                        } else {
                          final url = 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(address)}';
                          if (await canLaunchUrl(Uri.parse(url))) {
                            await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                          }
                        }
                      },
                      child: Text(
                        'Địa chỉ: $address',
                        style: TextStyle(color: Colors.blue.shade700, fontSize: 14, decoration: TextDecoration.underline),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
              child: Row(
                children: [
                  _ActionChipButton(
                    icon: liked ? Icons.favorite : Icons.favorite_border,
                    label: likeCount.toString(),
                    color: liked ? Colors.red : Colors.grey.shade700,
                    onPressed: pid > 0 ? () => _toggleLike(pid) : null,
                  ),
                  const SizedBox(width: 8),
                  _ActionChipButton(
                    icon: Icons.mode_comment_outlined,
                    label: 'Bình luận',
                    onPressed: pid > 0
                        ? () async {
                            Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommentsPage(postId: pid)));
                          }
                        : null,
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.share_outlined),
                    onPressed: () async {
                      if (pid <= 0) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Không có nội dung để chia sẻ')));
                        return;
                      }

                      final currentUserId = _user != null
                          ? (_user!['id'] is int ? _user!['id'] as int : int.tryParse(_user!['id']?.toString() ?? ''))
                          : null;
                      if (currentUserId != null) {
                        try {
                          await api.sharePost(pid, currentUserId);
                        } catch (_) {}
                      }

                      final postUrl = '${api.baseUrl}/posts/$pid';
                      final titleParts = <String>[];
                      if (restaurant.isNotEmpty) titleParts.add(restaurant);
                      if (food.isNotEmpty) titleParts.add(food);
                      final title = titleParts.join(' • ');
                      final shareMessage = title.isNotEmpty
                          ? '$title\n${content.isNotEmpty ? (content.length > 120 ? content.substring(0, 117) + '...' : content) + '\n' : ''}$postUrl'
                          : postUrl;

                      _showShareOptions(context, postUrl, shareMessage);
                    },
                    tooltip: 'Chia sẻ',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchView() {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: TextField(
            controller: _searchController,
            onChanged: (query) {
              _performSearch(query);
            },
            decoration: InputDecoration(
              hintText: 'Tìm kiếm bài viết...',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: colorScheme.surface,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<dynamic>>(
            future: _postsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return Center(child: CircularProgressIndicator());
              }

              if (snapshot.hasError) {
                return Center(child: Text('Error: ${snapshot.error}'));
              }

              final posts = snapshot.data ?? [];
              // update in-memory cache when future completes
              if (_lastPosts == null) _lastPosts = List<dynamic>.from(posts);

              final displayPosts = _lastPosts ?? posts;

              // Ensure we fetch like counts (and whether current user liked) for displayed posts
              _maybeFetchLikes(displayPosts);

              if (displayPosts.isEmpty) {
                return Center(
                  child: Text('Chưa có bài viết nào', style: TextStyle(color: Colors.grey.shade700)),
                );
              }

              return ListView.builder(
                itemCount: displayPosts.length,
                itemBuilder: (context, index) {
                  final p = displayPosts[index] as Map<String, dynamic>;
                  return _buildPostCard(p);
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildHomeView() {
    return FutureBuilder<List<dynamic>>(
      future: _postsFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(child: Text('Error: ${snapshot.error}'));
        }

        final posts = snapshot.data ?? [];
        // update in-memory cache when future completes
        if (_lastPosts == null) _lastPosts = List<dynamic>.from(posts);

        final displayPosts = _lastPosts ?? posts;

        // Ensure we fetch like counts (and whether current user liked) for displayed posts
        _maybeFetchLikes(displayPosts);

        if (displayPosts.isEmpty) {
          return Center(
            child: Text('Chưa có bài viết nào', style: TextStyle(color: Colors.grey.shade700)),
          );
        }

         return ListView.builder(
          itemCount: displayPosts.length,
          itemBuilder: (context, index) {
            final p = displayPosts[index] as Map<String, dynamic>;
            return _buildPostCard(p);
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: colorScheme.surface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lunch_dining_rounded, color: colorScheme.primary),
            const SizedBox(width: 8),
            Text(
              'eat go',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                letterSpacing: 0,
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          IconButton(icon: const Icon(Icons.add_box_outlined), onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CreatePostPage()));
            _refreshPosts();
          }),
          Stack(
            alignment: Alignment.topRight,
            children: [
              IconButton(
                icon: const Icon(Icons.notifications_none_outlined),
                onPressed: _openNotifications,
                tooltip: 'Thông báo',
              ),
              if (_notificationUnreadCount > 0)
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: const BoxDecoration(
                      color: Colors.red,
                      borderRadius: BorderRadius.all(Radius.circular(999)),
                    ),
                    constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                    child: Text(
                      _notificationUnreadCount > 99 ? '99+' : '$_notificationUnreadCount',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
            ],
          ),
          if (_user != null)
            IconButton(
              icon: const Icon(Icons.logout),
              onPressed: _logout,
              tooltip: 'Đăng xuất',
            )
          else
            IconButton(
              icon: const Icon(Icons.login),
              onPressed: () {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => LoginPage()));
              },
            ),
        ],
      ),
      backgroundColor: colorScheme.surfaceContainerLowest,
      body: _currentIndex == 1 ? _buildSearchView() : (_currentIndex == 5 ? ChatbotPage() : _buildHomeView()),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (i) async {
          if (i == 0) {
            // Home: clear search
            _searchController.clear();
            _performSearch('');
          }
          // If user taps the profile (last) icon, show login/register choices
          if (i == 4) {
            // open profile if logged in, otherwise show login/register options
            final s = await prefs.prefsGetString('user');
            if (s != null) {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfilePage()));
              // Refresh feed after returning from profile to ensure deleted posts are removed
              _refreshPosts();
            } else {
              showModalBottomSheet(
                context: context,
                builder: (context) {
                  return SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          leading: Icon(Icons.login),
                          title: Text('Đăng nhập'),
                          onTap: () {
                            Navigator.of(context).pop();
                            Navigator.of(context).push(MaterialPageRoute(builder: (_) => LoginPage()));
                          },
                        ),
                        ListTile(
                          leading: Icon(Icons.person_add),
                          title: Text('Đăng ký'),
                          onTap: () {
                            Navigator.of(context).pop();
                            Navigator.of(context).push(MaterialPageRoute(builder: (_) => RegistrationPage()));
                          },
                        ),
                      ],
                    ),
                  );
                },
              );
            }
           } else if (i == 2) {
             // create post
             await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CreatePostPage()));
             // refresh feed after returning
             _refreshPosts();
            } else {
              if (mounted) setState(() => _currentIndex = i);
            }
         },
        items: [
          const BottomNavigationBarItem(icon: Icon(Icons.home_rounded), label: 'Home'),
          const BottomNavigationBarItem(icon: Icon(Icons.search_rounded), label: 'Tìm'),
          const BottomNavigationBarItem(icon: Icon(Icons.add_box_outlined), label: 'Tạo'),
          const BottomNavigationBarItem(icon: Icon(Icons.favorite_border), label: 'Tim'),
          const BottomNavigationBarItem(icon: Icon(Icons.person_outline), label: 'Bạn'),
          const BottomNavigationBarItem(icon: Icon(Icons.chat), label: 'Chatbot'),
        ],
        type: BottomNavigationBarType.fixed,
      ),
    );
  }

  // Show bottom sheet with share options
  void _showShareOptions(BuildContext context, String text, [String? message]) {
    showModalBottomSheet<void>(context: context, builder: (ctx) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.copy),
              title: Text('Sao chép liên kết'),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: text));
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã sao chép liên kết')));
              },
            ),
            ListTile(
              leading: Icon(Icons.message),
              title: Text('Chia sẻ qua Messenger'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final uri1 = Uri.parse('fb-messenger://share?link=${Uri.encodeComponent(text)}');
                final uriWeb = Uri.parse('https://www.facebook.com/sharer/sharer.php?u=${Uri.encodeComponent(text)}');
                if (await canLaunchUrl(uri1)) {
                  await launchUrl(uri1);
                } else {
                  await launchUrl(uriWeb, mode: LaunchMode.externalApplication);
                }
              },
            ),
            ListTile(
              leading: Icon(Icons.chat),
              title: Text('Chia sẻ qua Zalo'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final uri1 = Uri.parse('zalo://send?text=${Uri.encodeComponent(text)}');
                final uriWeb = Uri.parse('https://zalo.me/share?url=${Uri.encodeComponent(text)}');
                if (await canLaunchUrl(uri1)) {
                  await launchUrl(uri1);
                } else {
                  await launchUrl(uriWeb, mode: LaunchMode.externalApplication);
                }
              },
            ),
            ListTile(
              leading: Icon(Icons.share),
              title: Text('Chia sẻ khác'),
              onTap: () async {
                Navigator.of(ctx).pop();
                await SharePlus.instance.share(ShareParams(text: message ?? text));
              },
            ),
          ],
        ),
      );
    });
  }

  void _checkUserRole() async {
    final allowAdminHomeOnce = await prefs.prefsGetString('allow_admin_home_once');
    if (allowAdminHomeOnce == '1') {
      await prefs.prefsRemove('allow_admin_home_once');
    }

    final s = await prefs.prefsGetString('user');
    if (s != null) {
      try {
        final user = jsonDecode(s) as Map<String, dynamic>;
        final role = user['role'] as String? ?? '';
        if (role.toLowerCase() == 'admin' && allowAdminHomeOnce != '1') {
          // Navigate to admin page if the user is an admin
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => AdminPage()));
          return;
        }
      } catch (e) {
        // Handle error if needed
      }
    }

    // Ensure ApiService is initialized before calling getPosts to avoid
    // a race where `api` is not yet assigned and _postsFuture remains null.
    try {
      final inst = await ApiService.getInstance();
      api = inst;
      if (mounted) setState(() {
        _postsFuture = api.getPosts();
      });
    } catch (e) {
      // initialization failed; _postsFuture remains whatever it was
      // ignore and let the UI show the error if applicable
      print('ApiService init failed in _checkUserRole: $e');
    }
  }

  void _loadUser() async {
    final s = await prefs.prefsGetString('user');
    if (s != null) {
      try {
        final user = jsonDecode(s) as Map<String, dynamic>;
        setState(() {
          _user = user;
        });
        _loadNotificationUnreadCount();
      } catch (e) {
        // Handle error if needed
      }
    } else {
      if (mounted) {
        setState(() {
          _user = null;
          _notificationUnreadCount = 0;
        });
      }
    }
  }

  Future<void> _loadNotificationUnreadCount() async {
    try {
      if (_user == null) return;
      final userId = _user!['id'] is int ? _user!['id'] as int : int.tryParse(_user!['id']?.toString() ?? '');
      if (userId == null) return;
      final count = await api.getUnreadNotificationCount(userId);
      if (mounted) setState(() => _notificationUnreadCount = count);
    } catch (_) {}
  }

  Future<void> _openNotifications() async {
    await showGeneralDialog<void>(
      context: context,
      barrierLabel: 'Thông báo',
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.18),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, animation, secondaryAnimation) {
        return SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 12, right: 12, left: 12),
              child: SizedBox(
                width: 390,
                height: 520,
                child: NotificationsPanel(
                  compact: true,
                  onClose: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.08, -0.04),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
    await _loadNotificationUnreadCount();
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
      setState(() {
        _user = null;
        _notificationUnreadCount = 0;
      });
      // Optionally refresh posts or navigate
      _refreshPosts();
    }
  }
}

enum _PillTone { neutral, success }

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, this.tone = _PillTone.neutral});

  final IconData icon;
  final String label;
  final _PillTone tone;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final Color bg = tone == _PillTone.success ? Colors.green.withValues(alpha: 0.12) : colorScheme.primary.withValues(alpha: 0.08);
    final Color fg = tone == _PillTone.success ? Colors.green.shade700 : colorScheme.primary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _PillClickable extends StatelessWidget {
  const _PillClickable({required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: colorScheme.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: colorScheme.primary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colorScheme.primary, fontWeight: FontWeight.w600, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionChipButton extends StatelessWidget {
  const _ActionChipButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? Colors.grey.shade800;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onPressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

class _PostImageCarousel extends StatefulWidget {
  final List<String> imageUrls;

  const _PostImageCarousel({required this.imageUrls});

  @override
  State<_PostImageCarousel> createState() => _PostImageCarouselState();
}

class _PostImageCarouselState extends State<_PostImageCarousel> {
  late final PageController _controller;
  int _pageIndex = 0;

  @override
  void initState() {
    super.initState();
    _controller = PageController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final images = widget.imageUrls;
    if (images.isEmpty) return const SizedBox.shrink();

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _controller,
              itemCount: images.length,
              onPageChanged: (index) => setState(() => _pageIndex = index),
              itemBuilder: (context, index) {
                final url = images[index];
                return Image.network(
                  url,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  loadingBuilder: (context, child, progress) {
                    if (progress == null) return child;
                    return Container(
                      color: Colors.grey[200],
                      child: const Center(child: CircularProgressIndicator()),
                    );
                  },
                  errorBuilder: (context, error, stack) {
                    return Container(
                      color: Colors.grey[200],
                      child: const Center(child: Icon(Icons.broken_image)),
                    );
                  },
                );
              },
            ),
            if (images.length > 1)
              Positioned(
                right: 10,
                top: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${_pageIndex + 1}/${images.length}',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
            if (images.length > 1)
              Positioned(
                bottom: 8,
                left: 0,
                right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(images.length, (i) {
                    final active = i == _pageIndex;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: active ? 10 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: active ? Colors.white : Colors.white70,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    );
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
