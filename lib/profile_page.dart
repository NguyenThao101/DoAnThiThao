import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_service.dart';
import 'admin_page.dart';
import 'comments_page.dart';
import 'create_post_page.dart';
import 'login_page.dart';
import 'src/event_bus.dart';
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;
import 'src/file_picker_stub.dart' if (dart.library.html) 'src/file_picker_web.dart' as platform_picker;

class ProfilePage extends StatefulWidget {
  final int? viewedUserId;

  const ProfilePage({super.key, this.viewedUserId});

  @override
  _ProfilePageState createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  Map<String, dynamic>? _user;
  int? _userId;
  String? _name;
  String? _email;
  String? _avatarUrl;
  late ApiService _api;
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

  bool get _isViewingOtherUser => widget.viewedUserId != null;
  bool get _canEditOwnProfile => !_isViewingOtherUser;

  String? _normalizeAvatarUrl(String? rawAvatar) {
    if (rawAvatar == null) return null;
    final value = rawAvatar.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('http')) return value;
    if (value.startsWith('/')) return '${_api.baseUrl}$value';
    return '${_api.baseUrl}/uploads/$value';
  }

  @override
  void initState() {
    super.initState();
    _initApi();
  }

  Future<void> _initApi() async {
    _api = await ApiService.getInstance();
    if (_isViewingOtherUser) {
      _loadViewedUser();
    } else {
      _loadUser();
    }
  }

  Future<void> _loadViewedUser() async {
    try {
      final users = await _api.getUsers();
      Map<String, dynamic>? found;
      for (final u in users) {
        if ((u['id']?.toString() ?? '') == widget.viewedUserId.toString()) {
          found = Map<String, dynamic>.from(u as Map);
          break;
        }
      }

      if (found == null) {
        setState(() => _postsFuture = Future.value([]));
        return;
      }

      final avatar = found['avatar']?.toString();
      setState(() {
        _user = found;
        _userId = int.tryParse(found?['id']?.toString() ?? '');
        _name = found?['name']?.toString();
        _email = found?['email']?.toString();
        _avatarUrl = _normalizeAvatarUrl(avatar);
        _postsFuture = _loadUserPosts();
      });
    } catch (_) {
      setState(() => _postsFuture = Future.value([]));
    }
  }

  Future<void> _deletePost(int postId) async {
    final confirmed = await showDialog<bool>(context: context, builder: (c) {
      return AlertDialog(
        title: Text('XÃ¡c nháº­n'),
        content: Text('Báº¡n cÃ³ muá»‘n xÃ³a bÃ i Ä‘Äƒng nÃ y?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(false), child: Text('Há»§y')),
          TextButton(
              onPressed: () => Navigator.of(c).pop(true), child: Text('XÃ³a')),
        ],
      );
    });

    if (confirmed != true) return;

    setState(() => _isDeleting = true);
    try {
      final ok = await _api.deletePost(postId, requesterId: _userId);
      if (ok) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ÄÃ£ xÃ³a bÃ i Ä‘Äƒng')));
        _refreshPosts();
        // notify global listeners (home feed) to refresh
        emitEvent('posts_changed');
        emitEvent('post_deleted:$postId');
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('XÃ³a tháº¥t báº¡i: server tráº£ vá» lá»—i')));
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('XÃ³a tháº¥t báº¡i: $e')));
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
          _avatarUrl = _normalizeAvatarUrl(a ?? m['avatar']?.toString());
        });
        // initialize posts future once user loaded
        _postsFuture = _loadUserPosts();
      } catch (e) {
        // ignore
      }
    }
  }

  Future<void> _changeAvatar() async {
    if (!_canEditOwnProfile) return;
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
              SnackBar(content: Text('áº¢nh Ä‘áº¡i diá»‡n Ä‘Ã£ Ä‘Æ°á»£c cáº­p nháº­t')));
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
            SnackBar(content: Text('áº¢nh Ä‘áº¡i diá»‡n Ä‘Ã£ Ä‘Æ°á»£c cáº­p nháº­t')));
      } catch (e) {
        setState(() => _isUploading = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Upload tháº¥t báº¡i: $e')));
      }
    } catch (e) {
      setState(() => _isUploading = false);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload tháº¥t báº¡i: $e')));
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Vui lÃ²ng Ä‘Äƒng nháº­p Ä‘á»ƒ tháº£ tim')));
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lá»—i khi cáº­p nháº­t tim: $e')));
    }
  }

  Future<void> _openComments(int postId) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommentsPage(postId: postId)));
    // refresh counts after returning
    _commentsFetched.remove(postId);
    _fetchCommentsForPosts([{'id': postId}]);
  }

  Future<void> _editPost(Map<String, dynamic> post) async {
    if (_userId == null) return;
    final ownerId = int.tryParse(post['user_id']?.toString() ?? '');
    if (ownerId == null || ownerId != _userId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Báº¡n chá»‰ cÃ³ thá»ƒ sá»­a bÃ i viáº¿t cá»§a chÃ­nh mÃ¬nh')),
      );
      return;
    }

    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CreatePostPage(editingPost: post)),
    );

    if (changed == true) {
      _refreshPosts();
      emitEvent('posts_changed');
    }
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
    if (!_canEditOwnProfile) return;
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ThÃ´ng tin Ä‘Ã£ Ä‘Æ°á»£c cáº­p nháº­t')));
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lá»—i cáº­p nháº­t thÃ´ng tin: $e')));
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
              title: Text('Sao chÃ©p liÃªn káº¿t'),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: text));
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ÄÃ£ sao chÃ©p liÃªn káº¿t')));
              },
            ),
            ListTile(
              leading: Icon(Icons.message),
              title: Text('Chia sáº» qua Messenger'),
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
              title: Text('Chia sáº» qua Zalo'),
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
              title: Text('Chia sáº» khÃ¡c'),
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
    if (!_canEditOwnProfile) return;
    final confirmed = await showDialog<bool>(context: context, builder: (c) {
      return AlertDialog(
        title: Text('XÃ¡c nháº­n'),
        content: Text('Báº¡n cÃ³ muá»‘n Ä‘Äƒng xuáº¥t?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text('Há»§y')),
          TextButton(onPressed: () => Navigator.of(c).pop(true), child: Text('ÄÄƒng xuáº¥t')),
        ],
      );
    });

    if (confirmed == true) {
      await prefs.prefsRemove('user');
      await prefs.prefsRemove('avatar');
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => LoginPage()));
    }
  }

  bool get _isAdmin {
    final role = _user?['role']?.toString().toLowerCase() ?? '';
    return role == 'admin';
  }

  void _goToAdmin() {
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => AdminPage()));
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
    if (s.startsWith('/')) return _api.baseUrl + s;
    return '${_api.baseUrl}/$s';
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

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Trang cÃ¡ nhÃ¢n'),
        actions: [
          if (_canEditOwnProfile && _isAdmin)
            TextButton.icon(
              onPressed: _goToAdmin,
              icon: const Icon(Icons.admin_panel_settings_outlined),
              label: const Text('Quáº£n lÃ­'),
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).appBarTheme.foregroundColor ?? Colors.white),
            ),
          if (_canEditOwnProfile)
            IconButton(
            icon: const Icon(Icons.logout),
            onPressed: _canEditOwnProfile ? _logout : null,
            tooltip: 'ÄÄƒng xuáº¥t',
            ),
        ],
      ),
      backgroundColor: colorScheme.surfaceContainerLowest,
      body: Padding(
        padding: const EdgeInsets.all(14.0),
        child: Column(
          children: [
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: Colors.black.withValues(alpha: (0.06 * 255).roundToDouble())),
              ),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Stack(
                      alignment: Alignment.bottomRight,
                      children: [
                        GestureDetector(
                          onTap: _avatarUrl != null ? () => _showImageFull(_avatarUrl!) : null,
                          child: CircleAvatar(
                            radius: 44,
                            backgroundColor: colorScheme.primary.withOpacity(0.12),
                            backgroundImage: _avatarUrl != null ? NetworkImage(_avatarUrl!) as ImageProvider : null,
                            child: _avatarUrl == null ? Icon(Icons.person, size: 44, color: colorScheme.primary) : null,
                          ),
                        ),
                        if (_canEditOwnProfile)
                          IconButton(
                            icon: _isUploading
                                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.camera_alt_outlined, size: 20),
                            onPressed: !_canEditOwnProfile || _isUploading ? null : () => _changeAvatar(),
                          ),
                      ],
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _name ?? 'TÃªn ngÆ°á»i dÃ¹ng',
                                  style: Theme.of(context).textTheme.titleLarge ?? const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                                ),
                              ),
                              if (_canEditOwnProfile)
                                IconButton(
                                icon: const Icon(Icons.edit, size: 18),
                                onPressed: !_canEditOwnProfile ? null : () async {
                                  final controller = TextEditingController(text: _name ?? '');
                                  final newName = await showDialog<String>(context: context, builder: (c) {
                                    return AlertDialog(
                                      title: const Text('Chá»‰nh sá»­a tÃªn'),
                                      content: TextField(controller: controller, decoration: const InputDecoration(hintText: 'TÃªn')),
                                      actions: [
                                        TextButton(onPressed: () => Navigator.of(c).pop(null), child: const Text('Há»§y')),
                                        TextButton(onPressed: () => Navigator.of(c).pop(controller.text.trim()), child: const Text('LÆ°u')),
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
                          Text(_email ?? 'email@example.com', style: TextStyle(color: Colors.grey.shade700)),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                  decoration: BoxDecoration(
                                    color: colorScheme.surface,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: colorScheme.outlineVariant),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(Icons.cake_outlined, size: 18, color: colorScheme.primary),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Ngày sinh',
                                              style: TextStyle(
                                                color: colorScheme.onSurfaceVariant,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _user != null
                                                  ? (_user!['dob']?.toString() ??
                                                      _user!['birthday']?.toString() ??
                                                      _user!['date_of_birth']?.toString() ??
                                                      'Chưa có')
                                                  : 'Chưa có',
                                              style: TextStyle(
                                                color: colorScheme.onSurface,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (_canEditOwnProfile)
                                IconButton(
                                  icon: const Icon(Icons.edit_calendar_outlined, size: 18),
                                  onPressed: !_canEditOwnProfile ? null : () async {
                                    DateTime initial = DateTime.now();
                                    try {
                                      final cur = _user != null ? (_user!['dob'] ?? _user!['birthday'] ?? _user!['date_of_birth']) : null;
                                      if (cur != null) initial = DateTime.parse(cur.toString());
                                    } catch (e) {}
                                    final picked = await showDatePicker(context: context, initialDate: initial, firstDate: DateTime(1900), lastDate: DateTime.now());
                                    if (picked != null) {
                                      final dobStr = '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                                      await _saveUserInfo(dob: dobStr);
                                    }
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: FutureBuilder<List<dynamic>>(
                future: _postsFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return Center(child: CircularProgressIndicator());
                  }

                  if (snapshot.hasError) {
                    return Center(child: Text('Lá»—i: ${snapshot.error}'));
                  }

                  final posts = snapshot.data ?? [];

                  if (posts.isEmpty) return Center(child: Text('Báº¡n chÆ°a cÃ³ bÃ i viáº¿t nÃ o', style: TextStyle(color: Colors.grey.shade700)));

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

                      final author = (p['user_name'] ?? 'Báº¡n').toString();
                      final restaurant = (p['restaurant_name'] ?? '').toString();
                      final food = (p['food_name'] ?? '').toString();
                      final rating = p['rating']?.toString() ?? '';
                      final content = (p['content'] ?? '').toString();
                      final created = (p['created_at'] ?? '').toString();
                      final imageUrls = _parseImageUrls(p['image']);
                      final idv = p['id'];
                      final pid = idv != null ? int.tryParse(idv.toString()) ?? 0 : 0;
                      final liked = _likedPostIds.contains(pid);
                      final count = _likeCounts[pid] ?? 0;
                      final commentCount = _commentCounts[pid] ?? 0;


                      return Padding(
                        padding: const EdgeInsets.fromLTRB(0, 0, 0, 10),
                        child: Card(
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                            side: BorderSide(color: Colors.black.withValues(alpha: (0.06 * 255).roundToDouble())),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: colorScheme.primary.withValues(alpha: (0.12 * 255).roundToDouble()),
                                  backgroundImage: _avatarUrl != null ? NetworkImage(_avatarUrl!) : null,
                                  child: _avatarUrl == null ? Text(author.isNotEmpty ? author[0].toUpperCase() : 'U', style: TextStyle(color: colorScheme.primary)) : null,
                                ),
                                title: Text(author, style: const TextStyle(fontWeight: FontWeight.bold)),
                                subtitle: Text(created),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.edit_outlined),
                                      tooltip: 'Sá»­a bÃ i viáº¿t',
                                      onPressed: () => _editPost(p),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                                      onPressed: _isDeleting
                                          ? null
                                          : () {
                                              if (pid <= 0) return;
                                              _deletePost(pid);
                                            },
                                    ),
                                  ],
                                ),
                              ),
                              if (imageUrls.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  child: _ProfileImageCarousel(
                                    imageUrls: imageUrls,
                                    onTapImage: _showImageFull,
                                  ),
                                ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (restaurant.isNotEmpty || food.isNotEmpty)
                                      Text('$restaurant â€¢ $food', style: const TextStyle(fontWeight: FontWeight.bold)),
                                    if (rating.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Row(
                                        children: [
                                          Icon(Icons.star_rounded, size: 18, color: Colors.amber.shade700),
                                          const SizedBox(width: 4),
                                          Text('$rating/5', style: const TextStyle(fontWeight: FontWeight.w700)),
                                        ],
                                      ),
                                    ],
                                    if (content.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      Text(content),
                                    ],
                                  ],
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                                child: Row(
                                  children: [
                                    IconButton(
                                      icon: Icon(Icons.favorite, color: liked ? Colors.red : Colors.grey),
                                      onPressed: pid > 0 ? () => _toggleLike(pid) : null,
                                    ),
                                    Text('$count'),
                                    const SizedBox(width: 8),
                                    IconButton(
                                      icon: const Icon(Icons.comment_outlined),
                                      onPressed: () {
                                        if (pid > 0) _openComments(pid);
                                      },
                                    ),
                                    Text('$commentCount'),
                                    const Spacer(),
                                    IconButton(
                                      icon: const Icon(Icons.share_outlined),
                                      onPressed: () async {
                                        if (pid <= 0) return;
                                        final postUrl = '${_api.baseUrl}/posts/$pid';
                                        if (_userId != null) {
                                          try {
                                            await _api.sharePost(pid, _userId!);
                                          } catch (_) {}
                                        }
                                        final titleParts = <String>[];
                                        if (restaurant.isNotEmpty) titleParts.add(restaurant);
                                        if (food.isNotEmpty) titleParts.add(food);
                                        final title = titleParts.join(' â€¢ ');
                                        final shareMessage = title.isNotEmpty
                                            ? '$title\n${content.isNotEmpty ? (content.length > 120 ? content.substring(0, 117) + '...' : content) + '\n' : ''}$postUrl'
                                            : postUrl;
                                        _showShareOptions(context, postUrl, shareMessage);
                                      },
                                    ),
                                  ],
                                ),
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
        ),
      ),
    );
  }
}

class _ProfileImageCarousel extends StatefulWidget {
  final List<String> imageUrls;
  final void Function(String imageUrl) onTapImage;

  const _ProfileImageCarousel({
    required this.imageUrls,
    required this.onTapImage,
  });

  @override
  State<_ProfileImageCarousel> createState() => _ProfileImageCarouselState();
}

class _ProfileImageCarouselState extends State<_ProfileImageCarousel> {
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
      borderRadius: BorderRadius.circular(12),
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
                return GestureDetector(
                  onTap: () => widget.onTapImage(url),
                  child: Image.network(
                    url,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return Container(color: Colors.grey[200], child: const Center(child: CircularProgressIndicator()));
                    },
                    errorBuilder: (context, error, stack) {
                      return Container(color: Colors.grey[200], child: const Center(child: Icon(Icons.broken_image)));
                    },
                  ),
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
                    color: Colors.black.withOpacity(0.55),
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
