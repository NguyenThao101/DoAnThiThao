// Web implementation using window.localStorage
import 'dart:html' as html;

Future<void> prefsSetString(String key, String value) async {
  html.window.localStorage[key] = value;
}

Future<String?> prefsGetString(String key) async {
  return html.window.localStorage[key];
}

Future<void> prefsRemove(String key) async {
  html.window.localStorage.remove(key);
}

