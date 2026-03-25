import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_service.dart';
import 'comments_page.dart';
import 'login_page.dart';
import 'src/event_bus.dart';
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;
import 'src/file_picker_stub.dart' if (dart.library.html) 'src/file_picker_web.dart' as platform_picker;

class ProfilePage extends StatefulWidget {
  @override
  _ProfilePageState createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  Map<String, dynamic>? _user;
  int? _userId;
  String? _name;
  String? _email;
  String? _avatarUrl;
  final ApiService _api = ApiService();
  bool _isUploading = false;
  bool _isDeleting = false;

  // Likes state
  final Map<int, int> _likeCounts = {};
  final Set<int> _likedPostIds = {};
  bool _loadingLikes = false;
  // track which posts we've already fetched likes for
  final Set<int> _likesFetched = {};
  // cache posts future to avoid repeated network calls during rebuilds
  Future<List<dynamic>>? _postsFuture;

  // Comments state
  final Map<int, int> _commentCounts = {};
  final Set<int> _commentsFetched = {};
  bool _loadingComments = false;

  @override
  void initState() {
    super.initState();
    _loadUser();
  }

  Future<void> _deletePost(int postId) async {
    final confirmed = await showDialog<bool>(context: context, builder: (c) {
      return AlertDialog(
        title: Text('Xác nhận'),
        content: Text('Bạn có muốn xóa bài đăng này?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(false), child: Text('Hủy')),
          TextButton(
              onPressed: () => Navigator.of(c).pop(true), child: Text('Xóa')),
        ],
      );
    });

    if (confirmed != true) return;

    setState(() => _isDeleting = true);
    try {
      final ok = await _api.deletePost(postId, requesterId: _userId);
      if (ok) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã xóa bài đăng')));
        _refreshPosts();
        // notify global listeners (home feed) to refresh
        emitEvent('posts_changed');
        emitEvent('post_deleted:$postId');
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Xóa thất bại: server trả về lỗi')));
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Xóa thất bại: $e')));
    } finally {
      setState(() => _isDeleting = false);
    }
  }

  Future<void> _loadUser() async {
    final s = await prefs.prefsGetString('user');
    final a = await prefs.prefsGetString('avatar');
    if (s != null) {
      try {
        final m = jsonDecode(s) as Map<String, dynamic>;
        setState(() {
          _user = m;
          _userId = m['id'] is int ? m['id'] as int : int.tryParse(
              m['id']?.toString() ?? '');
          _name = m['name']?.toString();
          _email = m['email']?.toString();
          _avatarUrl = a; // may be null
        });
        // initialize posts future once user loaded
        _postsFuture = _loadUserPosts();
      } catch (e) {
        // ignore
      }
    }
  }

  Future<void> _changeAvatar() async {
    try {
      final res = await platform_picker.pickImageBytes();
      if (res == null) return;
      final bytes = res['bytes'] as Uint8List?;
      final filename = (res['name'] as String?) ?? 'avatar.jpg';
      if (bytes == null) return;

      setState(() => _isUploading = true);

      String full;
      if (_userId != null) {
        // Upload and update users.avatar in DB
        try {
          final avatarUrl = await _api.updateUserAvatar(userId: _userId!, bytes: bytes, filename: filename);
          full = avatarUrl;
          // save avatar and update stored user object
          await prefs.prefsSetString('avatar', full);
          if (_user != null) {
            _user!['avatar'] = full;
            await prefs.prefsSetString('user', jsonEncode(_user));
          }

          setState(() {
            _avatarUrl = full;
            _isUploading = false;
          });

          // notify other pages (home feed) to refresh so they see updated avatar
          emitEvent('posts_changed');

          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Ảnh đại diện đã được cập nhật')));
          return;
        } catch (e) {
          // fallback to uploadImage if updateUserAvatar fails
          print('updateUserAvatar failed: $e');
        }
      }

      // Fallback: just upload to /upload and save locally (web flow or anonymous)
      try {
        final path = await _api.uploadImage(bytes: bytes, filename: filename);
        if (path.startsWith('http')) full = path;
        else if (path.startsWith('/')) full = _api.baseUrl + path;
        else full = _api.baseUrl + '/' + path;

        await prefs.prefsSetString('avatar', full);
        if (_user != null) {
          _user!['avatar'] = full;
          await prefs.prefsSetString('user', jsonEncode(_user));
        }

        setState(() {
          _avatarUrl = full;
          _isUploading = false;
        });

        emitEvent('posts_changed');
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Ảnh đại diện đã được cập nhật')));
      } catch (e) {
        setState(() => _isUploading = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Upload thất bại: $e')));
      }
    } catch (e) {
      setState(() => _isUploading = false);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload thất bại: $e')));
    }
  }

  void _refreshPosts() {
    setState(() {
      _likesFetched.clear();
      _commentsFetched.clear();
      _postsFuture = _loadUserPosts();
    });
  }

  Future<List<dynamic>> _loadUserPosts() async {
    final posts = await _api.getPosts();
    if (_userId != null) {
      return posts.where((p) =>
      (p['user_id']?.toString() ?? '') == _userId.toString()).toList();
    }
    // fallback: filter by email
    if (_email != null) {
      return posts
          .where((p) => (p['user_email']?.toString() ?? '') == _email)
          .toList();
    }
    return [];
  }

  Future<void> _fetchLikesForPosts(List<dynamic> posts) async {
    if (_userId == null) return;
    setState(() => _loadingLikes = true);
    final Map<int, int> newCounts = {};
    final Set<int> newLiked = {};
    try {
      for (final p in posts) {
        final idv = p['id'];
        if (idv == null) continue;
        final id = int.tryParse(idv.toString()) ?? 0;
        if (id <= 0) continue;
        if (_likesFetched.contains(id)) continue; // already fetched
        try {
          final count = await _api.getLikeCount(id);
          final liked = await _api.hasLiked(id, _userId!);
          newCounts[id] = count;
          if (liked) newLiked.add(id);
          _likesFetched.add(id);
        } catch (e) {
          // ignore per-post errors
        }
      }
    } finally {
      setState(() {
        _loadingLikes = false;
        _likeCounts.addAll(newCounts);
        for (final id in newLiked) _likedPostIds.add(id);
      });
    }
  }

  Future<void> _fetchCommentsForPosts(List<dynamic> posts) async {
    if (_userId == null && _user == null) {
      // still fetch counts even if anonymous
    }
    setState(() => _loadingComments = true);
    final Map<int, int> newCounts = {};
    try {
      for (final p in posts) {
        final idv = p['id'];
        if (idv == null) continue;
        final id = int.tryParse(idv.toString()) ?? 0;
        if (id <= 0) continue;
        if (_commentsFetched.contains(id)) continue;
        try {
          final comments = await _api.getComments(id);
          newCounts[id] = comments.length;
          _commentsFetched.add(id);
        } catch (e) {
          // ignore
        }
      }
    } finally {
      setState(() {
        _loadingComments = false;
        _commentCounts.addAll(newCounts);
      });
    }
  }

  Future<void> _toggleLike(int postId) async {
    if (_userId == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Vui lòng đăng nhập để thả tim')));
      return;
    }

    final already = _likedPostIds.contains(postId);
    // optimistic update
    setState(() {
      if (already) {
        _likedPostIds.remove(postId);
        _likeCounts[postId] = (_likeCounts[postId] ?? 1) - 1;
      } else {
        _likedPostIds.add(postId);
        _likeCounts[postId] = (_likeCounts[postId] ?? 0) + 1;
      }
    });

    try {
      if (already) {
        await _api.unlikePost(postId, _userId!);
      } else {
        await _api.likePost(postId, _userId!);
      }
      // refresh count to be safe
      final fresh = await _api.getLikeCount(postId);
      setState(() {
        _likeCounts[postId] = fresh;
        if (fresh <= 0) _likedPostIds.remove(postId);
      });
    } catch (e) {
      // revert on error
      setState(() {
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

  Future<void> _openComments(int postId) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommentsPage(postId: postId)));
    // refresh counts after returning
    _commentsFetched.remove(postId);
    _fetchCommentsForPosts([{'id': postId}]);
  }

  Future<void> _showImageFull(String imageUrl) async {
    await showDialog(context: context, builder: (_) {
      return Dialog(
        child: InteractiveViewer(
          child: Image.network(imageUrl, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Container(width: 300, height: 300, color: Colors.grey[200], child: Center(child: Icon(Icons.broken_image)))),
        ),
      );
    });
  }

  Future<void> _saveUserInfo({String? name, String? dob}) async {
    if (_userId == null) return;
    try {
      final ok = await _api.updateUserInfo(userId: _userId!, name: name, dob: dob);
      if (ok) {
        if (_user != null) {
          if (name != null) _user!['name'] = name;
          if (dob != null) _user!['dob'] = dob;
          await prefs.prefsSetString('user', jsonEncode(_user));
        }
        setState(() {
          if (name != null) _name = name;
        });
        emitEvent('posts_changed');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Thông tin đã được cập nhật')));
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi cập nhật thông tin: $e')));
    }
  }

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
        title: Text('Trang cá nhân'),
        actions: [
          IconButton(
            icon: Icon(Icons.logout),
            onPressed: _logout,
            tooltip: 'Đăng xuất',
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // UI avatar + info
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Row(
                  children: [
                    Stack(
                      alignment: Alignment.bottomRight,
                      children: [
                        GestureDetector(
                          onTap: _avatarUrl != null ? () => _showImageFull(_avatarUrl!) : null,
                          child: CircleAvatar(
                            radius: 44,
                            backgroundColor: Colors.grey[300],
                            backgroundImage: _avatarUrl != null
                                ? NetworkImage(_avatarUrl!) as ImageProvider
                                : null,
                            child: _avatarUrl == null
                                ? Icon(Icons.person, size: 44, color: Colors.white)
                                : null,
                          ),
                        ),
                        IconButton(
                          icon: _isUploading
                              ? SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2))
                              : Icon(Icons.edit, size: 20),
                          onPressed: _isUploading ? null : () { _changeAvatar(); },
                        )
                      ],
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _name ?? 'Tên người dùng',
                                  style: Theme.of(context).textTheme.titleLarge ?? TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                                ),
                              ),
                              IconButton(
                                icon: Icon(Icons.edit, size: 18),
                                onPressed: () async {
                                  final controller = TextEditingController(text: _name ?? '');
                                  final newName = await showDialog<String>(context: context, builder: (c) {
                                    return AlertDialog(
                                      title: Text('Chỉnh sửa tên'),
                                      content: TextField(controller: controller, decoration: InputDecoration(hintText: 'Tên')),
                                      actions: [
                                        TextButton(onPressed: () => Navigator.of(c).pop(null), child: Text('Hủy')),
                                        TextButton(onPressed: () => Navigator.of(c).pop(controller.text.trim()), child: Text('Lưu')),
                                      ],
                                    );
                                  });
                                  if (newName != null && newName.trim().isNotEmpty) {
                                    await _saveUserInfo(name: newName.trim());
                                  }
                                },
                              ),
                            ],
                          ),
                          SizedBox(height: 4),
                          Text(_email ?? 'email@example.com'),
                          SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(child: Text('Ngày sinh: ' + (_user != null
                                  ? (_user!['dob']?.toString() ?? _user!['birthday']?.toString() ?? _user!['date_of_birth']?.toString() ?? 'Chưa có')
                                  : 'Chưa có'))),
                              IconButton(
                                icon: Icon(Icons.edit, size: 18),
                                onPressed: () async {
                                  DateTime initial = DateTime.now();
                                  try {
                                    final cur = _user != null ? (_user!['dob'] ?? _user!['birthday'] ?? _user!['date_of_birth']) : null;
                                    if (cur != null) initial = DateTime.parse(cur.toString());
                                  } catch (e) {}
                                  final picked = await showDatePicker(context: context, initialDate: initial, firstDate: DateTime(1900), lastDate: DateTime.now());
                                  if (picked != null) {
                                    final dobStr = '${picked.year.toString().padLeft(4,'0')}-${picked.month.toString().padLeft(2,'0')}-${picked.day.toString().padLeft(2,'0')}';
                                    await _saveUserInfo(dob: dobStr);
                                  }
                                },
                              )
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            SizedBox(height: 12),

            // posts list
            Expanded(
              child: FutureBuilder<List<dynamic>>(
                future: _postsFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return Center(child: CircularProgressIndicator());
                  }

                  if (snapshot.hasError) {
                    return Center(child: Text('Lỗi: ${snapshot.error}'));
                  }

                  final posts = snapshot.data ?? [];

                  if (posts.isEmpty) {
                    return Center(child: Text('Bạn chưa có bài viết nào'));
                  }

                  // fetch likes & comments for displayed posts (schedule after build to avoid async during build)
                  if (!_loadingLikes && posts.isNotEmpty) {
                    WidgetsBinding.instance.addPostFrameCallback((_) => _fetchLikesForPosts(posts));
                  }
                  if (!_loadingComments && posts.isNotEmpty) {
                    WidgetsBinding.instance.addPostFrameCallback((_) => _fetchCommentsForPosts(posts));
                  }

                   return ListView.builder(
                    itemCount: posts.length,
                    itemBuilder: (context, index) {
                      final p = posts[index] as Map<String, dynamic>;

                      final author = (p['user_name'] ?? 'Bạn').toString();
                      final restaurant = (p['restaurant_name'] ?? '').toString();
                      final food = (p['food_name'] ?? '').toString();
                      final rating = p['rating']?.toString() ?? '';
                      final content = (p['content'] ?? '').toString();
                      final image = (p['image'] ?? '').toString();
                      final created = (p['created_at'] ?? '').toString();

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListTile(
                            leading: Builder(builder: (_) {
                              String? authorAvatar;
                              if (p['user_avatar'] != null && p['user_avatar'].toString().isNotEmpty) {
                                final s = p['user_avatar'].toString();
                                authorAvatar = s.startsWith('http') ? s : (_api.baseUrl + s);
                              }
                              return CircleAvatar(
                                backgroundImage: authorAvatar != null ? NetworkImage(authorAvatar) as ImageProvider : null,
                                child: authorAvatar == null ? Text(author.isNotEmpty ? author[0].toUpperCase() : 'U') : null,
                              );
                            }),
                            title: Text(author, style: TextStyle(fontWeight: FontWeight.bold)),
                            subtitle: Text(created),
                            trailing: IconButton(
                              icon: Icon(Icons.delete, color: Colors.red),
                              onPressed: _isDeleting ? null : () {
                                final idv = p['id'];
                                final pid = idv != null ? int.tryParse(idv.toString()) ?? -1 : -1;
                                if (pid <= 0) return;
                                _deletePost(pid);
                              },
                            ),
                          ),

                          if (image.isNotEmpty)
                            AspectRatio(
                              aspectRatio: 4 / 3,
                              child: Builder(builder: (context) {
                                String finalImage;
                                if (image.startsWith('http')) {
                                  finalImage = image;
                                } else if (image.startsWith('/')) {
                                  finalImage = _api.baseUrl + image;
                                } else {
                                  finalImage = _api.baseUrl + '/' + image;
                                }
                                return GestureDetector(
                                  onTap: () => _showImageFull(finalImage),
                                  child: Image.network(
                                    finalImage,
                                    fit: BoxFit.cover,
                                    width: double.infinity,
                                    loadingBuilder: (context, child, progress) {
                                      if (progress == null) return child;
                                      return Container(color: Colors.grey[200], child: Center(child: CircularProgressIndicator()));
                                    },
                                    errorBuilder: (context, error, stack) {
                                      return Container(color: Colors.grey[200], child: Center(child: Icon(Icons.broken_image)));
                                    },
                                  ),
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

                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            child: Row(
                              children: [
                                Builder(builder: (_) {
                                  final idv = p['id'];
                                  final pid = idv != null ? int.tryParse(idv.toString()) ?? 0 : 0;
                                  final liked = _likedPostIds.contains(pid);
                                  final count = _likeCounts[pid] ?? 0;
                                  // In HomePage, it's just count, but in ProfilePage code it had comment count preview.
                                  // User asked for "same layout as HomePage". HomePage has: Like Icon, Count, Comment Icon, Share Icon.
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
                                IconButton(icon: Icon(Icons.comment_outlined), onPressed: () {
                                  final idv = p['id'];
                                  final pid = idv != null ? int.tryParse(idv.toString()) ?? 0 : 0;
                                  if (pid > 0) _openComments(pid);
                                }),
                                SizedBox(width: 8),
                                IconButton(icon: Icon(Icons.share_outlined), onPressed: () async {
                                  final idv = p['id'];
                                  final pid = idv != null ? int.tryParse(idv.toString()) ?? 0 : 0;
                                  if (pid <= 0) return;

                                  final postUrl = '${_api.baseUrl}/posts/$pid';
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
        ),
      ),
    );
  }
}
