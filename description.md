
## Project Overview
This is a Flutter mobile app for sharing food posts, with a Node.js backend. The app allows users to register,
login, create posts with images, like/share posts, comment, and admins can manage posts and view statistics.

## Architecture
- **Frontend**: Flutter, single-page app with bottom navigation (feed, create post, profile).
- **Backend**: Node.js/Express, REST API with MySQL database.
- **State Management**: setState with StatefulWidget.
- **Networking**: Custom ApiService class using http package.
- **Storage**: SharedPreferences via conditional import for web compatibility.

## Key Components
- `main.dart`: HomePage with feed, likes, comments integration.
- `api_service.dart`: All API calls (users, posts, likes, comments, admin).
- `admin_page.dart`: Tabbed interface for post management and statistics.
- `login_page.dart`, `register_page.dart`: Authentication.
- `create_post_page.dart`: Post creation with image upload.
- `profile_page.dart`: User profile and post management.
- `comments_page.dart`: Comment threads.

## Developer Workflows
- **Run App**: `flutter run` (Android emulator or web).
- **Run Backend**: `cd backend && node server.js` (localhost:3000).
- **Build**: `flutter build apk` or `flutter build web`.
- **Test**: `flutter test`.
- **Dependencies**: `flutter pub get` for frontend, `npm install` for backend.
- **Debug**: Use print statements in API calls, check console for logs.

## Coding Conventions
- **Imports**: Group by package, then local. Use conditional imports for web compatibility.
- **Async**: Use async/await, wrap setState with `if (mounted)` to prevent errors after dispose.
- **Error Handling**: Try/catch in API calls, show SnackBar for user feedback.
- **UI**: Use Material widgets, FutureBuilder for async data, GridView for layouts.
- **API**: Base URL switches between localhost (web) and 10.0.2.2 (Android emulator).
- **Date Handling**: Use intl package for formatting (dd/MM/yyyy).
- **State**: Initialize futures in initState, reload on actions.
- **Navigation**: Use Navigator.push/pop, pushReplacement for auth flows.

## Common Patterns
- **API Calls**: Always log URLs, handle 200/201 as success, throw on errors.
- **Image Upload**: Use MultipartRequest for files.
- **Likes/Comments**: Optimistic updates with revert on error.
- **Admin Stats**: Date range filtering, 2x2 grid of cards.
- **Search**: TextField with controller, reload on search.
- **Logout**: Confirm dialog, clear prefs, navigate to login.

## Pitfalls to Avoid
- Forget `if (mounted)` before setState in async callbacks.
- Hardcode URLs; use ApiService.baseUrl.
- Ignore error cases in API responses.
- Use setState excessively; batch updates.
- Forget to dispose controllers (TextEditingController, TabController).

## Dependencies
- flutter/material.dart
- http
- shared_preferences
- image_picker
- share_plus
- url_launcher
- intl (for dates)
