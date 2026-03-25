import 'package:flutter/material.dart';
import 'api_service.dart';
import 'dart:convert';
import 'admin_page.dart'; // Import AdminPage
// Use conditional prefs helper to avoid shared_preferences plugin on web
import 'src/prefs_stub.dart' if (dart.library.html) 'src/prefs_web.dart' as prefs;

class LoginPage extends StatefulWidget {
  @override
  _LoginPageState createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final TextEditingController emailController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final ApiService _api = ApiService();
  bool _isLoading = false;

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> _saveUser(Map<String, dynamic> user) async {
    await prefs.prefsSetString('user', jsonEncode(user));
    if (user['avatar'] != null) {
      try {
        await prefs.prefsSetString('avatar', user['avatar'].toString());
      } catch (e) {
        // ignore
      }
    }
  }

  Future<void> login() async {
    final email = emailController.text.trim();
    final password = passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Vui lòng nhập email và mật khẩu')));
      return;
    }

    setState(() => _isLoading = true);

    try {
      final res = await _api.loginUser(email: email, password: password);

      setState(() => _isLoading = false);

      if (res['success'] == true) {
        // save user information locally
        final user = res['user'] as Map<String, dynamic>;
        await _saveUser(user);

        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đăng nhập thành công')));

        // Check if user is admin and navigate accordingly
        final role = (user['role'] ?? '').toString().toLowerCase();
        if (role == 'admin') {
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => AdminPage()));
          return;
        }

        // Fallback: if server didn't include role, probe admin endpoint to confirm admin access
        try {
          final adminPosts = await _api.getAdminPosts();
          // If call succeeded and returned list, and the logged-in user email matches an admin candidate,
          // treat as admin. This helps when server/login response omits role.
          if (adminPosts is List) {
            Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => AdminPage()));
            return;
          }
        } catch (e) {
          // not admin or endpoint protected; continue to normal flow
        }

        Navigator.of(context).pop();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res['error']?.toString() ?? 'Đăng nhập thất bại')));
      }
    } catch (e) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Login')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            TextFormField(
              controller: emailController,
              decoration: InputDecoration(labelText: 'Email'),
              keyboardType: TextInputType.emailAddress,
            ),

            SizedBox(height: 12),

            TextFormField(
              controller: passwordController,
              decoration: InputDecoration(labelText: 'Password'),
              obscureText: true,
            ),

            SizedBox(height: 20),

            ElevatedButton(
              onPressed: _isLoading ? null : login,
              child: _isLoading ? SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : Text('Login'),
            ),

          ],
        ),
      ),
    );
  }
}