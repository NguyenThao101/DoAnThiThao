import 'dart:convert';

import 'package:flutter/material.dart';

import 'api_service.dart';
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;

class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: SafeArea(
        child: NotificationsPanel(),
      ),
    );
  }
}

class NotificationsPanel extends StatefulWidget {
  final bool compact;
  final VoidCallback? onClose;

  const NotificationsPanel({
    super.key,
    this.compact = false,
    this.onClose,
  });

  @override
  State<NotificationsPanel> createState() => _NotificationsPanelState();
}

class _NotificationsPanelState extends State<NotificationsPanel> {
  late ApiService _api;
  bool _loading = true;
  List<dynamic> _notifications = [];
  int? _userId;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    _api = await ApiService.getInstance();
    final s = await prefs.prefsGetString('user');
    if (s != null) {
      try {
        final m = jsonDecode(s) as Map<String, dynamic>;
        _userId = m['id'] is int ? m['id'] as int : int.tryParse(m['id']?.toString() ?? '');
      } catch (_) {}
    }
    await _load();
    if (_userId != null) {
      await _api.readAllNotifications(_userId!);
      if (!mounted) return;
      setState(() {
        _notifications = _notifications.map((e) {
          final item = Map<String, dynamic>.from(e as Map);
          item['is_read'] = 1;
          return item;
        }).toList();
      });
    }
  }

  Future<void> _load() async {
    if (_userId == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    try {
      final data = await _api.getNotifications(_userId!);
      if (!mounted) return;
      setState(() {
        _notifications = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi tải thông báo: $e')));
    }
  }

  String _iconType(dynamic type) {
    return (type ?? '').toString();
  }

  String? _normalizeAvatarUrl(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final value = raw.trim();
    if (value.startsWith('http')) return value;
    if (value.startsWith('/')) return '${_api.baseUrl}$value';
    return '${_api.baseUrl}/uploads/$value';
  }

  IconData _iconForType(String type) {
    switch (type) {
      case 'post_approved':
        return Icons.verified_outlined;
      case 'post_rejected':
        return Icons.cancel_outlined;
      case 'post_liked':
        return Icons.favorite_rounded;
      case 'post_commented':
        return Icons.mode_comment_outlined;
      case 'post_shared':
        return Icons.share_outlined;
      case 'comment_tag':
        return Icons.alternate_email_rounded;
      default:
        return Icons.notifications_none_rounded;
    }
  }

  Color _colorForType(String type, ColorScheme scheme) {
    switch (type) {
      case 'post_approved':
        return Colors.green;
      case 'post_rejected':
        return Colors.red;
      case 'post_liked':
        return Colors.pink;
      case 'post_commented':
        return scheme.primary;
      case 'post_shared':
        return Colors.blue;
      case 'comment_tag':
        return Colors.orange;
      default:
        return scheme.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: widget.compact ? Colors.transparent : scheme.surface,
      child: Container(
        decoration: widget.compact
            ? BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: scheme.outlineVariant),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
              )
            : null,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Thông báo',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded),
                    tooltip: 'Làm mới',
                    onPressed: _load,
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Đóng',
                      onPressed: widget.onClose,
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _userId == null
                      ? const Center(child: Text('Vui lòng đăng nhập để xem thông báo'))
                      : _notifications.isEmpty
                          ? const Center(child: Text('Chưa có thông báo nào'))
                          : RefreshIndicator(
                              onRefresh: _load,
                              child: ListView.separated(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                itemCount: _notifications.length,
                                separatorBuilder: (_, __) => const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final item = _notifications[index] as Map<String, dynamic>;
                                  final type = _iconType(item['type']);
                                  final actorAvatar = item['actor_avatar']?.toString();
                                  final avatarUrl = _normalizeAvatarUrl(actorAvatar);
                                  final unread = item['is_read'] == 0 || item['is_read'] == false;

                                  return Container(
                                    color: unread ? scheme.primary.withValues(alpha: 0.06) : null,
                                    child: ListTile(
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                                      leading: CircleAvatar(
                                        backgroundColor: _colorForType(type, scheme).withValues(alpha: 0.12),
                                        backgroundImage: avatarUrl != null ? NetworkImage(avatarUrl) : null,
                                        child: avatarUrl == null
                                            ? Icon(_iconForType(type), color: _colorForType(type, scheme))
                                            : null,
                                      ),
                                      title: Text(
                                        item['message']?.toString() ?? 'Thông báo',
                                        style: TextStyle(fontWeight: unread ? FontWeight.w700 : FontWeight.w500),
                                      ),
                                      subtitle: Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          item['created_at']?.toString() ?? '',
                                          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
