// Non-web implementation using image_picker
import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';

Future<Map<String, Object>?> pickImageBytes() async {
  final picker = ImagePicker();
  final picked = await picker.pickImage(source: ImageSource.gallery);
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  return {'bytes': bytes, 'name': picked.name};
}

