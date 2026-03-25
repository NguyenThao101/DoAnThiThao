import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'api_service.dart';
import 'login_page.dart';

// Conditional import: use web implementation when running on the web.
import 'src/file_picker_stub.dart' if (dart.library.html) 'src/file_picker_web.dart' as platform_picker;
// Conditional prefs helper to avoid shared_preferences plugin on web
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;

class CreatePostPage extends StatefulWidget {
  @override
  _CreatePostPageState createState() => _CreatePostPageState();
}

class _CreatePostPageState extends State<CreatePostPage> {
  final _formKey = GlobalKey<FormState>();
  int? _currentUserId;
  String? _currentUserName;
  final _restaurantController = TextEditingController();
  final _foodController = TextEditingController();
  final _ratingController = TextEditingController();
  final _priceController = TextEditingController();
  final _contentController = TextEditingController();
  final _imageController = TextEditingController();

  Uint8List? _pickedBytes;
  String? _uploadedPath;
  bool _isUploadingImage = false;

  final ApiService _api = ApiService();
  bool _isLoading = false;

  @override
  void dispose() {
    // _userIdController.dispose();
    _restaurantController.dispose();
    _foodController.dispose();
    _ratingController.dispose();
    _priceController.dispose();
    _contentController.dispose();
    _imageController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadCurrentUser();
  }

  Future<void> _loadCurrentUser() async {
    final s = await prefs.prefsGetString('user');
    if (s != null) {
      try {
        final m = jsonDecode(s) as Map<String, dynamic>;
        setState(() {
          _currentUserId = m['id'] is int ? m['id'] as int : int.tryParse(m['id']?.toString() ?? '');
          _currentUserName = m['name']?.toString() ?? m['email']?.toString();
        });
      } catch (e) {
        // ignore parse errors
      }
    }
  }

  Future<void> _pickImage() async {
    try {
      final res = await platform_picker.pickImageBytes();
      if (res == null) return;
      setState(() {
        _pickedBytes = res['bytes'] as Uint8List?;
      });
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Không thể đọc file ảnh: $e')));
    }
  }

  Future<void> _uploadPickedImage() async {
    if (_pickedBytes == null) return;
    setState(() => _isUploadingImage = true);
    try {
      final path = await _api.uploadImage(bytes: _pickedBytes!, filename: _imageController.text.isNotEmpty ? _imageController.text : 'upload.jpg');
      // If server returned a relative path (e.g. /uploads/...), convert to absolute URL for the client
      final full = path.startsWith('http') ? path : (_api.baseUrl + path);
      setState(() {
        _uploadedPath = full;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Ảnh đã được tải lên')));
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload ảnh thất bại: $e')));
    } finally {
      setState(() => _isUploadingImage = false);
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    // Require login
    if (_currentUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Bạn cần đăng nhập để đăng bài')));
      // navigate to login
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => LoginPage()));
      // reload user after return
      await _loadCurrentUser();
      if (_currentUserId == null) return;
    }

    final userId = _currentUserId!;

    setState(() => _isLoading = true);

    try {
      // If user picked and uploaded an image, use uploaded path. Otherwise allow manual image URL.
      String? imagePath;
      if (_uploadedPath != null) {
        imagePath = _uploadedPath;
      } else if (_pickedBytes != null && _uploadedPath == null) {
        // Try to auto-upload picked image before creating post
        await _uploadPickedImage();
        imagePath = _uploadedPath;
      } else if (_imageController.text.trim().isNotEmpty) {
        imagePath = _imageController.text.trim();
      }

      final id = await _api.createPost(
        userId: userId,
        restaurantName: _restaurantController.text.trim(),
        foodName: _foodController.text.trim(),
        rating: int.tryParse(_ratingController.text.trim()),
        content: _contentController.text.trim(),
        image: imagePath,
        price: _priceController.text.trim().isNotEmpty ? _priceController.text.trim() : null,
      );

      setState(() => _isLoading = false);

      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đăng bài thành công (id: $id)')));
      Navigator.of(context).pop();
    } catch (e) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Tạo bài đăng')),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Show logged-in user or prompt to login
                if (_currentUserId != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(child: Text((_currentUserName ?? 'U').isNotEmpty ? (_currentUserName ?? 'U')[0].toUpperCase() : 'U')),
                    title: Text(_currentUserName ?? 'Người dùng'),
                    subtitle: Text('Đã đăng nhập'),
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Bạn chưa đăng nhập', style: TextStyle(fontWeight: FontWeight.bold)),
                      SizedBox(height: 8),
                      ElevatedButton(
                        onPressed: () async {
                          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => LoginPage()));
                          await _loadCurrentUser();
                        },
                        child: Text('Đăng nhập'),
                      ),
                    ],
                  ),
                SizedBox(height: 12),
                TextFormField(
                  controller: _restaurantController,
                  decoration: InputDecoration(labelText: 'Restaurant name'),
                  validator: (v) => v == null || v.trim().isEmpty ? 'Vui lòng nhập tên nhà hàng' : null,
                ),
                SizedBox(height: 12),
                TextFormField(
                  controller: _foodController,
                  decoration: InputDecoration(labelText: 'Food name'),
                  validator: (v) => v == null || v.trim().isEmpty ? 'Vui lòng nhập tên món' : null,
                ),
                SizedBox(height: 12),
                TextFormField(
                  controller: _ratingController,
                  decoration: InputDecoration(labelText: 'Rating (1-5)'),
                  keyboardType: TextInputType.number,
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return null;
                    final n = int.tryParse(v.trim());
                    if (n == null || n < 1 || n > 5) return 'Rating phải từ 1 đến 5';
                    return null;
                  },
                ),
                SizedBox(height: 12),
                TextFormField(
                  controller: _priceController,
                  decoration: InputDecoration(labelText: 'Giá (ví dụ: 50000 hoặc 50k)'),
                  keyboardType: TextInputType.text,
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return null; // optional
                    // simple length check
                    if (v.trim().length > 64) return 'Giá quá dài';
                    return null;
                  },
                ),
                SizedBox(height: 12),
                TextFormField(
                  controller: _contentController,
                  decoration: InputDecoration(labelText: 'Nội dung'),
                  keyboardType: TextInputType.multiline,
                  maxLines: 4,
                ),
                SizedBox(height: 12),
                // Image URL input removed: use pick/upload flow instead
                Align(
                  alignment: Alignment.centerLeft,
                  child: ElevatedButton.icon(
                    onPressed: _pickImage,
                    icon: Icon(Icons.photo_library),
                    label: Text('Chọn ảnh'),
                  ),
                ),
                SizedBox(height: 12),
                if (_pickedBytes != null)
                  Column(
                    children: [
                      Image.memory(_pickedBytes!, height: 180, fit: BoxFit.cover),
                      SizedBox(height: 8),
                      _isUploadingImage
                          ? Row(
                              children: [
                                CircularProgressIndicator(),
                                SizedBox(width: 8),
                                Text('Đang tải ảnh...'),
                              ],
                            )
                          : ElevatedButton(
                              onPressed: _uploadPickedImage,
                              child: Text(_uploadedPath == null ? 'Tải ảnh lên' : 'Ảnh đã tải lên'),
                            ),
                    ],
                  ),
                SizedBox(height: 20),
                ElevatedButton(
                  onPressed: _isLoading ? null : _submit,
                  child: _isLoading
                      ? SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text('Đăng bài'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
