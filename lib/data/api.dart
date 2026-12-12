import 'dart:convert';
import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import '../core/config.dart';

/// Talks to the free Supabase Edge Function (push, document upload and download).
/// The function checks the Firebase login and the class membership itself.
abstract final class Api {
  static bool get enabled => AppConfig.apiUrl.isNotEmpty;

  static Future<Map<String, dynamic>> call(String action, Map<String, dynamic> body) async {
    if (!enabled) throw StateError('API_URL is not set');
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.postUrl(Uri.parse(AppConfig.apiUrl));
      req.headers.set('content-type', 'application/json');
      req.headers.set('authorization', 'Bearer $token');
      req.add(utf8.encode(jsonEncode({'action': action, ...body})));
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) throw HttpException('api ${res.statusCode}');
      return jsonDecode(text) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }

  /// Push messages are best effort: a failure never blocks what the user did.
  static Future<void> notify(String action, Map<String, dynamic> body) async {
    if (!enabled) return;
    try {
      await call(action, body);
    } catch (_) {}
  }

  static Future<String> upload({required String classId, required String postId, required File file, required String name, required String contentType}) async {
    final size = await file.length();
    final r = await call('upload_url', {'classId': classId, 'postId': postId, 'fileName': name, 'contentType': contentType, 'size': size});
    final client = HttpClient();
    try {
      final req = await client.putUrl(Uri.parse(r['url'] as String));
      req.headers.set('content-type', contentType);
      req.contentLength = size;
      await req.addStream(file.openRead());
      final res = await req.close();
      await res.drain<void>();
      if (res.statusCode >= 300) throw HttpException('upload ${res.statusCode}');
    } finally {
      client.close();
    }
    return r['path'] as String;
  }

  static Future<String> downloadUrl(String classId, String path) async =>
      (await call('download_url', {'classId': classId, 'filePath': path}))['url'] as String;

  static Future<void> deleteFiles(String classId, {String? postId}) async {
    if (!enabled) return;
    try {
      await call('delete_files', {'classId': classId, if (postId != null) 'postId': postId});
    } catch (_) {}
  }
}
