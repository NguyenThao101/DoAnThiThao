import 'package:flutter/material.dart';
import 'dart:convert';
import 'api_service.dart';
import 'profile_page.dart';
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;

class CommentsPage extends StatefulWidget {
  final int postId;

  CommentsPage({required this.postId});

  @override
  _CommentsPageState createState() => _CommentsPageState();
}

class _CommentsPageState extends State<CommentsPage> {
  late ApiService api;
  List<dynamic> comments = [];
  bool loading = true;
  final TextEditingController _commentController = TextEditingController();
  int? replyingTo;
  String? replyingToName;

  @override
  void initState() {
    super.initState();
    _initApi();
  }

  Future<void> _initApi() async {
    api = await ApiService.getInstance();
    _loadComments();
  }

  Future<void> _loadComments() async {
    setState(() => loading = true);
    try {
      final data = await api.getComments(widget.postId);
      setState(() {
        comments = data;
        loading = false;
      });
    } catch (e) {
      setState(() => loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi tải bình luận: $e')));
    }
  }

  Future<void> _postComment(String content, {int? parentId}) async {
    final s = await prefs.prefsGetString('user');
    if (s == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Vui lòng đăng nhập để bình luận')));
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

    try {
      await api.createComment(postId: widget.postId, userId: userId, parentCommentId: parentId, content: content);
      _commentController.clear();
      setState(() {
        replyingTo = null;
        replyingToName = null;
      });
      _loadComments(); // Reload to show new comment
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi đăng bình luận: $e')));
    }
  }

  Future<void> _deleteComment(int commentId) async {
    final s = await prefs.prefsGetString('user');
    if (s == null) return;
    int? userId;
    try {
      final m = jsonDecode(s) as Map<String, dynamic>;
      userId = m['id'] is int ? m['id'] as int : int.tryParse(m['id']?.toString() ?? '');
    } catch (e) {
      return;
    }
    if (userId == null) return;

    try {
      await api.deleteComment(commentId, userId);
      _loadComments(); // Reload to remove deleted comment
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi xóa bình luận: $e')));
    }
  }

  String? _normalizeAvatarUrl(dynamic rawAvatar) {
    if (rawAvatar == null) return null;
    final value = rawAvatar.toString().trim();
    if (value.isEmpty) return null;
    if (value.startsWith('http')) return value;
    if (value.startsWith('/')) return '${api.baseUrl}$value';
    return '${api.baseUrl}/uploads/$value';
  }

  Widget _buildComment(dynamic comment, {int depth = 0}) {
    final avatar = _normalizeAvatarUrl(comment['user_avatar']);
    final name = comment['user_name'] ?? 'Người dùng';
    final content = comment['content'] ?? '';
    final created = comment['created_at'] ?? '';
    final replies = comment['replies'] ?? [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(left: depth * 20.0, top: 8.0, right: 8.0, bottom: 4.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 16,
                backgroundImage: avatar != null ? NetworkImage(avatar) : null,
                child: avatar == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : 'U') : null,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.grey[200],
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          GestureDetector(
                            onTap: () {
                              final authorId = int.tryParse(comment['user_id']?.toString() ?? '');
                              if (authorId == null) return;
                              Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => ProfilePage(viewedUserId: authorId)),
                              );
                            },
                            child: Text(name, style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          SizedBox(height: 4),
                          Text(content),
                        ],
                      ),
                    ),
                    SizedBox(height: 4),
                    Row(
                      children: [
                        Text(created, style: TextStyle(color: Colors.grey, fontSize: 12)),
                        SizedBox(width: 16),
                        GestureDetector(
                          onTap: () {
                            setState(() {
                              replyingTo = comment['id'];
                              replyingToName = name;
                            });
                            _commentController.text = '@$name ';
                          },
                          child: Text('Trả lời', style: TextStyle(color: Colors.blue, fontSize: 12)),
                        ),
                        if (_isOwner(comment['user_id'])) ...[
                          SizedBox(width: 16),
                          GestureDetector(
                            onTap: () => _deleteComment(comment['id']),
                            child: Text('Xóa', style: TextStyle(color: Colors.red, fontSize: 12)),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Replies
        ...replies.map((reply) => _buildComment(reply, depth: depth + 1)).toList(),
      ],
    );
  }

  bool _isOwner(dynamic userId) {
    // Check if current user is the owner of the comment
    // This is a simple check; in a real app, you'd compare with logged-in user ID
    return true; // For demo, allow delete; implement properly
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Bình luận'),
      ),
      body: Column(
        children: [
          Expanded(
            child: loading
                ? Center(child: CircularProgressIndicator())
                : comments.isEmpty
                    ? Center(child: Text('Chưa có bình luận'))
                    : ListView.builder(
                        itemCount: comments.length,
                        itemBuilder: (context, index) => _buildComment(comments[index]),
                      ),
          ),
          Divider(),
          Padding(
            padding: EdgeInsets.all(8.0),
            child: Column(
              children: [
                if (replyingTo != null)
                  Padding(
                    padding: EdgeInsets.only(bottom: 8.0),
                    child: Row(
                      children: [
                        Text('Trả lời $replyingToName', style: TextStyle(color: Colors.blue)),
                        Spacer(),
                        IconButton(
                          icon: Icon(Icons.close),
                          onPressed: () {
                            setState(() {
                              replyingTo = null;
                              replyingToName = null;
                            });
                            _commentController.clear();
                          },
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _commentController,
                        decoration: InputDecoration(
                          hintText: 'Viết bình luận...',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: 8),
                    IconButton(
                      icon: Icon(Icons.send),
                      onPressed: () {
                        final text = _commentController.text.trim();
                        if (text.isNotEmpty) {
                          _postComment(text, parentId: replyingTo);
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
    );
  }
}
