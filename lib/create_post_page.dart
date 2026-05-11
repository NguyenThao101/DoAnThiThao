import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'api_service.dart';
import 'login_page.dart';

// Conditional import: use web implementation when running on the web.
import 'src/file_picker_stub.dart' if (dart.library.html) 'src/file_picker_web.dart' as platform_picker;
// Conditional prefs helper to avoid shared_preferences plugin on web
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;

class CreatePostPage extends StatefulWidget {
  final String? initialRestaurantName;
  final String? initialAddress;
  final String? initialRating;
  final Map<String, dynamic>? editingPost;

  const CreatePostPage({
    super.key,
    this.initialRestaurantName,
    this.initialAddress,
    this.initialRating,
    this.editingPost,
  });

  @override
  _CreatePostPageState createState() => _CreatePostPageState();
}

class _CreatePostPageState extends State<CreatePostPage> {
  final _formKey = GlobalKey<FormState>();
  int? _currentUserId;
  String? _currentUserName;
  String? _currentUserAvatarUrl;
  final _restaurantController = TextEditingController();
  final _addressController = TextEditingController();
  final _foodController = TextEditingController();
  final _ratingController = TextEditingController();
  final _priceController = TextEditingController();
  final _contentController = TextEditingController();
  final _imageController = TextEditingController();

  List<Uint8List> _pickedImages = [];
  List<String> _uploadedPaths = [];
  bool _isUploadingImage = false;

  bool _isLoading = false;
  late ApiService _api;

  double? _selectedLat;
  double? _selectedLng;

  bool get _isEditing => widget.editingPost != null;

  @override
  void dispose() {
    // _userIdController.dispose();
    _restaurantController.dispose();
    _addressController.dispose();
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
    final editingPost = widget.editingPost;
    _restaurantController.text = editingPost?['restaurant_name']?.toString() ?? widget.initialRestaurantName ?? '';
    _addressController.text = editingPost?['address']?.toString() ?? widget.initialAddress ?? '';
    _foodController.text = editingPost?['food_name']?.toString() ?? '';
    _ratingController.text = _normalizeInitialRating(editingPost?['rating']?.toString() ?? widget.initialRating);
    _priceController.text = editingPost?['price']?.toString() ?? '';
    _contentController.text = editingPost?['content']?.toString() ?? '';
    _selectedLat = _toDouble(editingPost?['lat']);
    _selectedLng = _toDouble(editingPost?['lng']);
    _uploadedPaths = _extractImageUrls(editingPost?['image']);
    _initApi();
  }

  double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  List<String> _extractImageUrls(dynamic rawImage) {
    if (rawImage == null) return [];
    if (rawImage is List) {
      return rawImage.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
    }
    final raw = rawImage.toString().trim();
    if (raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
      }
      if (decoded is String && decoded.trim().isNotEmpty) {
        return [decoded.trim()];
      }
    } catch (_) {}
    if (raw.startsWith('[') && raw.endsWith(']')) {
      final inner = raw.substring(1, raw.length - 1).trim();
      if (inner.isNotEmpty) {
        return inner
            .split(',')
            .map((e) {
              var value = e.trim();
              if ((value.startsWith('"') && value.endsWith('"')) ||
                  (value.startsWith("'") && value.endsWith("'"))) {
                value = value.substring(1, value.length - 1);
              }
              return value.trim();
            })
            .where((e) => e.isNotEmpty)
            .toList();
      }
    }
    return raw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  }

  String _displayImageUrl(String image) {
    final value = image.trim();
    if (value.isEmpty) return '';
    if (value.startsWith('http')) return value;
    if (value.startsWith('/')) return '${_api.baseUrl}$value';
    return '${_api.baseUrl}/uploads/$value';
  }

  String? _normalizeAvatarUrl(String? rawAvatar) {
    if (rawAvatar == null) return null;
    final value = rawAvatar.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('http')) return value;
    if (value.startsWith('/')) return '${_api.baseUrl}$value';
    return '${_api.baseUrl}/uploads/$value';
  }

  String _normalizeInitialRating(String? raw) {
    if (raw == null) return '';
    final s = raw.trim();
    if (s.isEmpty) return '';

    final value = double.tryParse(s.replaceAll(',', '.'));
    if (value == null) return '';

    // Form currently validates integer rating 1..5.
    final rounded = value.round().clamp(1, 5);
    return rounded.toString();
  }

  Future<void> _initApi() async {
    _api = await ApiService.getInstance();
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
          _currentUserAvatarUrl = _normalizeAvatarUrl(m['avatar']?.toString());
        });
      } catch (e) {
        // ignore parse errors
      }
    }
  }

  Future<void> _pickImages() async {
    try {
      final res = await platform_picker.pickMultipleImagesBytes();
      if (res.isEmpty) return;
      setState(() {
        for (var item in res) {
          _pickedImages.add(item['bytes'] as Uint8List);
        }
      });
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Không thể đọc file ảnh: $e')));
    }
  }

  // ---------------------------
  // OpenStreetMap Nominatim helpers: these call the server-side proxy endpoints
  // (/places/autocomplete) which use free Nominatim API.

  Future<List<Map<String, String>>> _searchPlaces(String input) async {
    final api = await ApiService.getInstance();
    return await api.searchPlaces(input);
  }

  Future<void> _openAddressPicker() async {
    final TextEditingController searchCtrl = TextEditingController();
    List<Map<String, String>> suggestions = [];

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: StatefulBuilder(builder: (c, setInner) {
            return SizedBox(
              height: MediaQuery.of(context).size.height * 0.6,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: searchCtrl,
                            decoration: InputDecoration(prefixIcon: Icon(Icons.search, color: Colors.grey[700]), hintText: 'Tìm địa chỉ hoặc tên quán'),
                            onChanged: (v) async {
                              try {
                                final res = await _searchPlaces(v);
                                setInner(() => suggestions = res);
                              } catch (e) {
                                setInner(() => suggestions = [{'description': 'Lỗi tìm kiếm địa chỉ: Kiểm tra kết nối server', 'place_id': ''}]);
                              }
                            },
                            onSubmitted: (v) async {
                              try {
                                final res = await _searchPlaces(v);
                                setInner(() => suggestions = res);
                              } catch (e) {}
                            },
                          ),
                        ),
                        IconButton(icon: Icon(Icons.close), onPressed: () => Navigator.of(ctx).pop()),
                      ],
                    ),
                  ),
                  Expanded(
                    child: suggestions.isEmpty
                        ? Center(child: Text('Nhập để tìm địa chỉ'))
                        : ListView.separated(
                            itemCount: suggestions.length,
                            separatorBuilder: (_, __) => Divider(height: 1),
                            itemBuilder: (context, idx) {
                              final s = suggestions[idx];
                              return ListTile(
                                title: Text(s['description'] ?? ''),
                                onTap: () {
                                  setState(() {
                                    _addressController.text = s['description'] ?? '';
                                    _selectedLat = double.tryParse(s['lat'] ?? '');
                                    _selectedLng = double.tryParse(s['lng'] ?? '');
                                  });
                                  Navigator.of(ctx).pop();
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          }),
        );
      },
    );
  }

  Future<void> _uploadPickedImage() async {
    if (_pickedImages.isEmpty) return;
    setState(() => _isUploadingImage = true);
    try {
      for (var pickedBytes in _pickedImages) {
        final path = await _api.uploadImage(bytes: pickedBytes, filename: _imageController.text.isNotEmpty ? _imageController.text : 'upload.jpg');
        setState(() {
          _uploadedPaths.add(path.trim());
        });
      }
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
      List<String>? imagePaths;
      if (_uploadedPaths.isNotEmpty) {
        imagePaths = _uploadedPaths;
      } else if (_pickedImages.isNotEmpty && _uploadedPaths.isEmpty) {
        // Try to auto-upload picked image before creating post
        await _uploadPickedImage();
        imagePaths = _uploadedPaths.isNotEmpty ? _uploadedPaths : null;
      } else if (_imageController.text.trim().isNotEmpty) {
        imagePaths = _imageController.text.trim().split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      }

      final restaurantName = _restaurantController.text.trim();
      final foodName = _foodController.text.trim();
      final rating = int.tryParse(_ratingController.text.trim());
      final content = _contentController.text.trim();
      final price = _priceController.text.trim().isNotEmpty ? _priceController.text.trim() : null;
      final address = _addressController.text.trim().isNotEmpty ? _addressController.text.trim() : null;

      if (_isEditing) {
        final postId = int.tryParse(widget.editingPost?['id']?.toString() ?? '');
        if (postId == null) {
          throw Exception('Thiếu id bài viết để cập nhật');
        }
        await _api.updatePost(
          postId: postId,
          userId: userId,
          restaurantName: restaurantName,
          foodName: foodName,
          rating: rating,
          content: content,
          images: imagePaths,
          price: price,
          address: address,
          lat: _selectedLat,
          lng: _selectedLng,
        );
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã cập nhật bài viết')));
      } else {
        final id = await _api.createPost(
          userId: userId,
          restaurantName: restaurantName,
          foodName: foodName,
          rating: rating,
          content: content,
          images: imagePaths,
          price: price,
          address: address,
          lat: _selectedLat,
          lng: _selectedLng,
        );
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đăng bài thành công (id: $id)')));
      }
      Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(_isEditing ? 'Sửa bài đăng' : 'Tạo bài đăng')),
      backgroundColor: colorScheme.surfaceContainerLowest,
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(Icons.edit_note_rounded, color: colorScheme.primary),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _isEditing ? 'Cập nhật bài viết của bạn' : 'Chia sẻ trải nghiệm món ăn của bạn',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(color: Colors.black.withOpacity(0.06)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_currentUserId != null)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              backgroundColor: colorScheme.primary.withOpacity(0.12),
                              backgroundImage: _currentUserAvatarUrl != null
                                  ? NetworkImage(_currentUserAvatarUrl!)
                                  : null,
                              child: _currentUserAvatarUrl == null
                                  ? Text(
                                      (_currentUserName ?? 'U').isNotEmpty ? (_currentUserName ?? 'U')[0].toUpperCase() : 'U',
                                      style: TextStyle(color: colorScheme.primary),
                                    )
                                  : null,
                            ),
                            title: Text(_currentUserName ?? 'Người dùng'),
                            subtitle: const Text('Đã đăng nhập'),
                          )
                        else
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Bạn chưa đăng nhập', style: TextStyle(fontWeight: FontWeight.bold)),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => LoginPage()));
                                  await _loadCurrentUser();
                                },
                                icon: const Icon(Icons.login),
                                label: const Text('Đăng nhập'),
                              ),
                            ],
                          ),
                        const SizedBox(height: 12),
                        _buildInput(
                          controller: _restaurantController,
                          label: 'Nhà hàng',
                          icon: Icons.storefront_outlined,
                          validator: (v) => v == null || v.trim().isEmpty ? 'Vui lòng nhập tên nhà hàng' : null,
                        ),
                        const SizedBox(height: 12),
                        GestureDetector(
                          onTap: _openAddressPicker,
                          child: AbsorbPointer(
                            child: _buildInput(
                              controller: _addressController,
                              label: 'Địa chỉ (chạm để chọn)',
                              icon: Icons.location_on_outlined,
                              validator: (v) => null,
                            ),
                          ),
                        ),
                        if (_selectedLat != null && _selectedLng != null && !kIsWeb)
                          Container(
                            height: 200,
                            margin: const EdgeInsets.only(top: 12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: GoogleMap(
                                initialCameraPosition: CameraPosition(
                                  target: LatLng(_selectedLat!, _selectedLng!),
                                  zoom: 15,
                                ),
                                markers: {
                                  Marker(
                                    markerId: MarkerId('selected'),
                                    position: LatLng(_selectedLat!, _selectedLng!),
                                  ),
                                },
                              ),
                            ),
                          ),
                        const SizedBox(height: 12),
                        _buildInput(
                          controller: _foodController,
                          label: 'Món ăn',
                          icon: Icons.restaurant_menu,
                          validator: (v) => v == null || v.trim().isEmpty ? 'Vui lòng nhập tên món' : null,
                        ),
                        const SizedBox(height: 12),
                        _buildInput(
                          controller: _ratingController,
                          label: 'Rating (1-5)',
                          icon: Icons.star_border_rounded,
                          keyboardType: TextInputType.number,
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) return null;
                            final n = int.tryParse(v.trim());
                            if (n == null || n < 1 || n > 5) return 'Rating phải từ 1 đến 5';
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        _buildInput(
                          controller: _priceController,
                          label: 'Giá (ví dụ: 50000 hoặc 50k)',
                          icon: Icons.payments_outlined,
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) return null;
                            if (v.trim().length > 64) return 'Giá quá dài';
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        _buildInput(
                          controller: _contentController,
                          label: 'Nội dung',
                          icon: Icons.notes_rounded,
                          maxLines: 4,
                        ),
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          onPressed: _pickImages,
                          icon: const Icon(Icons.photo_library),
                          label: const Text('Chọn ảnh'),
                        ),
                        const SizedBox(height: 10),
                        if (_pickedImages.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest.withOpacity(0.45),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                for (int i = 0; i < _pickedImages.length; i++)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8.0),
                                    child: Stack(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(12),
                                          child: Image.memory(_pickedImages[i], height: 180, width: double.infinity, fit: BoxFit.cover),
                                        ),
                                        Positioned(
                                          top: 8,
                                          right: 8,
                                          child: IconButton(
                                            icon: const Icon(Icons.delete, color: Colors.red),
                                            onPressed: () {
                                              setState(() {
                                                _pickedImages.removeAt(i);
                                              });
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (_isUploadingImage)
                                  const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                                      SizedBox(width: 8),
                                      Text('Đang tải ảnh...'),
                                    ],
                                  )
                                else
                                  FilledButton.tonal(
                                    onPressed: _uploadPickedImage,
                                    child: Text(_uploadedPaths.isEmpty ? 'Tải ảnh lên' : 'Ảnh đã tải lên'),
                                  ),
                              ],
                            ),
                          ),
                        if (_uploadedPaths.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (int i = 0; i < _uploadedPaths.length; i++)
                                Stack(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: Image.network(
                                        _displayImageUrl(_uploadedPaths[i]),
                                        width: 100,
                                        height: 100,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => Container(
                                          width: 100,
                                          height: 100,
                                          color: Colors.grey.shade200,
                                          alignment: Alignment.center,
                                          child: const Icon(Icons.broken_image_outlined),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      top: 4,
                                      right: 4,
                                      child: InkWell(
                                        onTap: () {
                                          setState(() {
                                            _uploadedPaths.removeAt(i);
                                          });
                                        },
                                        child: Container(
                                          decoration: const BoxDecoration(
                                            color: Colors.black54,
                                            shape: BoxShape.circle,
                                          ),
                                          padding: const EdgeInsets.all(2),
                                          child: const Icon(Icons.close, color: Colors.white, size: 16),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _isLoading ? null : _submit,
                    style: ElevatedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                    child: _isLoading
                        ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(_isEditing ? 'Lưu thay đổi' : 'Đăng bài'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInput({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    int maxLines = 1,
  }) {
    return TextFormField(
      controller: controller,
      validator: validator,
      keyboardType: keyboardType,
      maxLines: maxLines,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, color: Colors.grey[700]),
        filled: true,
        fillColor: Colors.grey.shade100,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}
