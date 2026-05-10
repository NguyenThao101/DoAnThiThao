import 'package:flutter/material.dart';
import 'api_service.dart';

class ChatbotPage extends StatefulWidget {
  const ChatbotPage({super.key, this.embedded = false});

  /// Khi true: chỉ trả về phần nội dung chat (không [Scaffold]/AppBar) để nhúng vào layout cha.
  final bool embedded;

  @override
  _ChatbotPageState createState() => _ChatbotPageState();
}

class _ChatbotPageState extends State<ChatbotPage> {
  final TextEditingController _controller = TextEditingController();
  final List<Map<String, String>> _messages = [];
  ApiService? _api;
  bool _loading = true;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _initApi();
  }

  Future<void> _initApi() async {
    try {
      final instance = await ApiService.getInstance();
      if (!mounted) return;
      setState(() {
        _api = instance;
        _loading = false;
      });
      // welcome message
      if (mounted) {
        setState(() {
          _messages.add({'sender': 'bot', 'text': 'Xin chào! Hãy hỏi về quán ăn, ví dụ: "Quán phở ngon ở Hà Nội" hoặc "Quán nhiều review ở Hoàn Kiếm"'});
        });
        _scrollToEnd();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _messages.add({'sender': 'bot', 'text': 'Lỗi khởi tạo API: ${e.toString()}'});
      });
    }
  }

  void _sendMessage() async {
    final query = _controller.text.trim();
    if (query.isEmpty) return;

    setState(() {
      _messages.add({'sender': 'user', 'text': query});
    });
    _controller.clear();
    _scrollToEnd();

    try {
      if (_api == null) throw Exception('API chưa sẵn sàng');
      final response = await _api!.chatbotSearch(query);
      setState(() {
        _messages.add({'sender': 'bot', 'text': response});
      });
      _scrollToEnd();
    } catch (e) {
      setState(() {
        _messages.add({'sender': 'bot', 'text': 'Lỗi: ${e.toString()}'});
      });
      _scrollToEnd();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 80,
          duration: Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chatBody = _loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              Expanded(
                child: ListView.builder(
                  controller: _scrollController,
                  itemCount: _messages.length,
                  itemBuilder: (context, index) {
                    final msg = _messages[index];
                    final isUser = msg['sender'] == 'user';
                    return Align(
                      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isUser ? cs.primary : cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          msg['text'] ?? '',
                          style: TextStyle(color: isUser ? cs.onPrimary : cs.onSurface),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        decoration: InputDecoration(
                          hintText: 'Hỏi về quán ăn...',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          filled: true,
                        ),
                        onSubmitted: (_) => _sendMessage(),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.send_rounded),
                      onPressed: _sendMessage,
                    ),
                  ],
                ),
              ),
            ],
          );

    if (widget.embedded) {
      return chatBody;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Chatbot Tìm Quán Ăn')),
      body: chatBody,
    );
  }
}
