// Non-web implementation using shared_preferences
import 'package:shared_preferences/shared_preferences.dart';

Future<void> prefsSetString(String key, String value) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(key, value);
}

Future<String?> prefsGetString(String key) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(key);
}

Future<void> prefsRemove(String key) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(key);
}

