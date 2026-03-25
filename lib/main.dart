import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'api_service.dart';
import 'register_page.dart';
import 'login_page.dart';
import 'create_post_page.dart';
import 'profile_page.dart';
import 'comments_page.dart';
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;
import 'src/event_bus.dart';
import 'dart:async';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'admin_page.dart';

void main() {
  runApp(MyApp());
}

class MyApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Demo',
      theme: ThemeData(
        primarySwatch: Colors.blue,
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
  final api = ApiService();
  int _currentIndex = 0;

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
  // throttle refreshes to avoid tight refetch loops
  DateTime? _lastRefreshAt;
  final Duration _refreshThrottle = Duration(milliseconds: 800);

  // Search functionality
  final TextEditingController _searchController = TextEditingController();
  String _currentSearch = '';

  @override
  void initState() {
    super.initState();
    _postsFuture = api.getPosts();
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

    // Check if user is admin and navigate accordingly
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUserRole();
    });
  }

  StreamSubscription<String>? _eventSub;

  @override
  void dispose() {
    _eventSub?.cancel();
    super.dispose();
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

  Widget _buildSearchView() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: TextField(
            controller: _searchController,
            onChanged: (query) {
              _performSearch(query);
            },
            decoration: InputDecoration(
              hintText: 'Tìm kiếm bài viết...',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8.0),
                borderSide: BorderSide(color: Colors.grey),
              ),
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

               return ListView.builder(
                itemCount: displayPosts.length,
                itemBuilder: (context, index) {
                  final p = displayPosts[index] as Map<String, dynamic>;
                  final author = (p['user_name'] ?? 'Người dùng').toString();
                  final restaurant = (p['restaurant_name'] ?? '').toString();
                  final food = (p['food_name'] ?? '').toString();
                  final rating = p['rating']?.toString() ?? '';
                  final content = (p['content'] ?? '').toString();
                  final image = (p['image'] ?? '').toString();
                  final created = (p['created_at'] ?? '').toString();
                  final pid = p['id'] != null ? int.tryParse(p['id'].toString()) ?? 0 : 0;

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ListTile(
                        leading: Builder(builder: (_) {
                          String? authorAvatar;
                          if (p['user_avatar'] != null && p['user_avatar'].toString().isNotEmpty) {
                            final s = p['user_avatar'].toString();
                            authorAvatar = s.startsWith('http') ? s : (api.baseUrl + s);
                          }
                          return CircleAvatar(
                            backgroundImage: authorAvatar != null ? NetworkImage(authorAvatar) as ImageProvider : null,
                            child: authorAvatar == null ? Text(author.isNotEmpty ? author[0].toUpperCase() : 'U') : null,
                          );
                        }),
                        title: Text(author, style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(created),
                        trailing: Icon(Icons.more_vert),
                      ),

                      if (image.isNotEmpty)
                        AspectRatio(
                          aspectRatio: 4 / 3,
                          child: Builder(builder: (context) {
                            // Normalize image URL robustly and print for debugging
                            String finalImage;
                            if (image.startsWith('http')) {
                              finalImage = image;
                            } else if (image.startsWith('/')) {
                              finalImage = api.baseUrl + image;
                            } else {
                              finalImage = api.baseUrl + '/' + image;
                            }
                            // Debug log (check browser console)
                            // ignore: avoid_print
                            print('Displaying image URL: $finalImage');

                            return Image.network(
                              finalImage,
                              fit: BoxFit.cover,
                              width: double.infinity,
                              loadingBuilder: (context, child, progress) {
                                if (progress == null) return child;
                                return Container(color: Colors.grey[200], child: Center(child: CircularProgressIndicator()));
                              },
                              errorBuilder: (context, error, stack) {
                                // ignore: avoid_print
                                print('Image.network error for $finalImage: $error');
                                return Container(color: Colors.grey[200], child: Center(child: Icon(Icons.broken_image)));
                              },
                            );
                          }),
                        ),

                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (restaurant.isNotEmpty || food.isNotEmpty)
                              Row(children: [
                                Expanded(child: Text('$restaurant • $food', style: TextStyle(fontWeight: FontWeight.bold))),
                                if (p['price'] != null && p['price'].toString().isNotEmpty)
                                  Text(p['price'].toString(), style: TextStyle(fontWeight: FontWeight.w600, color: Colors.green)),
                              ]),
                            if (rating.isNotEmpty) SizedBox(height: 6),
                            if (rating.isNotEmpty) Text('Rating: $rating/5'),
                            if (content.isNotEmpty) SizedBox(height: 8),
                            if (content.isNotEmpty) Text(content),
                          ],
                        ),
                      ),

                      // actions row: like, comment, share
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Row(
                          children: [
                            Builder(builder: (_) {
                              final idv = p['id'];
                              final pid = idv != null ? int.tryParse(idv.toString()) ?? 0 : 0;
                              final liked = _likedPostIds.contains(pid);
                              final count = _likeCounts[pid] ?? 0;
                              return Row(
                                children: [
                                  IconButton(
                                    icon: Icon(Icons.favorite, color: liked ? Colors.red : Colors.grey),
                                    onPressed: pid > 0 ? () => _toggleLike(pid) : null,
                                  ),
                                  SizedBox(width: 4),
                                  Text('$count'),
                                ],
                              );
                            }),
                            SizedBox(width: 16),
                            IconButton(icon: Icon(Icons.comment_outlined), onPressed: () async {
                              Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommentsPage(postId: pid)));
                            }),
                            SizedBox(width: 8),
                            IconButton(icon: Icon(Icons.share_outlined), onPressed: () async {
                              // Build canonical post URL and a short share message
                              final idv = p['id'];
                              final pid = idv != null ? int.tryParse(idv.toString()) ?? 0 : 0;
                              if (pid <= 0) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Không có nội dung để chia sẻ')));
                                return;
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
                            }),
                          ],
                        ),
                      ),
                      if (image.isNotEmpty) SizedBox(height: 8),
                      if (image.isNotEmpty) Divider(),
                      Divider(),
                    ],
                  );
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

         return ListView.builder(
          itemCount: displayPosts.length,
          itemBuilder: (context, index) {
            final p = displayPosts[index] as Map<String, dynamic>;
            final author = (p['user_name'] ?? 'Người dùng').toString();
            final restaurant = (p['restaurant_name'] ?? '').toString();
            final food = (p['food_name'] ?? '').toString();
            final rating = p['rating']?.toString() ?? '';
            final content = (p['content'] ?? '').toString();
            final image = (p['image'] ?? '').toString();
            final created = (p['created_at'] ?? '').toString();
            final pid = p['id'] != null ? int.tryParse(p['id'].toString()) ?? 0 : 0;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  leading: Builder(builder: (_) {
                    String? authorAvatar;
                    if (p['user_avatar'] != null && p['user_avatar'].toString().isNotEmpty) {
                      final s = p['user_avatar'].toString();
                      authorAvatar = s.startsWith('http') ? s : (api.baseUrl + s);
                    }
                    return CircleAvatar(
                      backgroundImage: authorAvatar != null ? NetworkImage(authorAvatar) as ImageProvider : null,
                      child: authorAvatar == null ? Text(author.isNotEmpty ? author[0].toUpperCase() : 'U') : null,
                    );
                  }),
                  title: Text(author, style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(created),
                  trailing: Icon(Icons.more_vert),
                ),

                if (image.isNotEmpty)
                  AspectRatio(
                    aspectRatio: 4 / 3,
                    child: Builder(builder: (context) {
                      // Normalize image URL robustly and print for debugging
                      String finalImage;
                      if (image.startsWith('http')) {
                        finalImage = image;
                      } else if (image.startsWith('/')) {
                        finalImage = api.baseUrl + image;
                      } else {
                        finalImage = api.baseUrl + '/' + image;
                      }
                      // Debug log (check browser console)
                      // ignore: avoid_print
                      print('Displaying image URL: $finalImage');

                      return Image.network(
                        finalImage,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        loadingBuilder: (context, child, progress) {
                          if (progress == null) return child;
                          return Container(color: Colors.grey[200], child: Center(child: CircularProgressIndicator()));
                        },
                        errorBuilder: (context, error, stack) {
                          // ignore: avoid_print
                          print('Image.network error for $finalImage: $error');
                          return Container(color: Colors.grey[200], child: Center(child: Icon(Icons.broken_image)));
                        },
                      );
                    }),
                  ),

                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (restaurant.isNotEmpty || food.isNotEmpty)
                        Row(children: [
                          Expanded(child: Text('$restaurant • $food', style: TextStyle(fontWeight: FontWeight.bold))),
                          if (p['price'] != null && p['price'].toString().isNotEmpty)
                            Text(p['price'].toString(), style: TextStyle(fontWeight: FontWeight.w600, color: Colors.green)),
                        ]),
                      if (rating.isNotEmpty) SizedBox(height: 6),
                      if (rating.isNotEmpty) Text('Rating: $rating/5'),
                      if (content.isNotEmpty) SizedBox(height: 8),
                      if (content.isNotEmpty) Text(content),
                    ],
                  ),
                ),

                // actions row: like, comment, share
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(
                    children: [
                      Builder(builder: (_) {
                        final idv = p['id'];
                        final pid = idv != null ? int.tryParse(idv.toString()) ?? 0 : 0;
                        final liked = _likedPostIds.contains(pid);
                        final count = _likeCounts[pid] ?? 0;
                        return Row(
                          children: [
                            IconButton(
                              icon: Icon(Icons.favorite, color: liked ? Colors.red : Colors.grey),
                              onPressed: pid > 0 ? () => _toggleLike(pid) : null,
                            ),
                            SizedBox(width: 4),
                            Text('$count'),
                          ],
                        );
                      }),
                      SizedBox(width: 16),
                      IconButton(icon: Icon(Icons.comment_outlined), onPressed: () async {
                        Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommentsPage(postId: pid)));
                      }),
                      SizedBox(width: 8),
                      IconButton(icon: Icon(Icons.share_outlined), onPressed: () async {
                        // Build canonical post URL and a short share message
                        final idv = p['id'];
                        final pid = idv != null ? int.tryParse(idv.toString()) ?? 0 : 0;
                        if (pid <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Không có nội dung để chia sẻ')));
                          return;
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
                      }),
                    ],
                  ),
                ),
                if (image.isNotEmpty) SizedBox(height: 8),
                if (image.isNotEmpty) Divider(),
                Divider(),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 1,
        title: Text('Food review', style: TextStyle(color: Colors.black, fontFamily: 'Roboto', fontWeight: FontWeight.bold)),
        centerTitle: true,
        actions: [
          IconButton(icon: Icon(Icons.add_box_outlined, color: Colors.black), onPressed: () {}),
          IconButton(icon: Icon(Icons.favorite_border, color: Colors.black), onPressed: () {}),
          IconButton(
            icon: Icon(Icons.login, color: Colors.black),
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => LoginPage()));
            },
          ),
        ],
      ),
      body: _currentIndex == 1 ? _buildSearchView() : _buildHomeView(),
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
          BottomNavigationBarItem(icon: Icon(Icons.home), label: ''),
          BottomNavigationBarItem(icon: Icon(Icons.search), label: ''),
          BottomNavigationBarItem(icon: Icon(Icons.add_box_outlined), label: ''),
          BottomNavigationBarItem(icon: Icon(Icons.favorite_border), label: ''),
          BottomNavigationBarItem(icon: Icon(Icons.person_outline), label: ''),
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
    final s = await prefs.prefsGetString('user');
    if (s != null) {
      try {
        final user = jsonDecode(s) as Map<String, dynamic>;
        final role = user['role'] as String? ?? '';
        if (role.toLowerCase() == 'admin') {
          // Navigate to admin page if the user is an admin
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => AdminPage()));
          return;
        }
      } catch (e) {
        // Handle error if needed
      }
    }
    // For non-admin users, just load the regular home page
    if (mounted) setState(() {
      _postsFuture = api.getPosts();
    });
  }
}
