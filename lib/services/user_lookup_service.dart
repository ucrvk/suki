import 'supabase_service.dart';

/// 「我」页面用户查询结果。
class UserLookupResult {
  const UserLookupResult({
    required this.username,
    required this.qqName,
    required this.role,
    required this.avatarUrl,
  });

  factory UserLookupResult.fromJson(Map<String, dynamic> json) {
    return UserLookupResult(
      username: (json['username'] ?? '').toString().trim(),
      qqName: (json['qq_name'] ?? '').toString().trim(),
      role: (json['role'] ?? '').toString().trim(),
      avatarUrl: (json['avatar_url'] ?? '').toString().trim(),
    );
  }

  final String username;
  final String qqName;
  final String role;
  final String avatarUrl;
}

/// 按用户名或 QQ 名模糊查询 suki_profiles。
class UserLookupService {
  UserLookupService._();

  /// PostgREST 过滤表达式里的保留字符需要转义。
  static String _escapeKeyword(String value) {
    return value
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_')
        .replaceAll(',', '\\,')
        .replaceAll('(', '\\(')
        .replaceAll(')', '\\)');
  }

  static Future<List<UserLookupResult>> search(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return const <UserLookupResult>[];

    final pattern = '%${_escapeKeyword(trimmed)}%';
    final rows = await SupabaseService.client
        .from('suki_profiles')
        .select('username,qq_name,role,avatar_url')
        .or('username.ilike.$pattern,qq_name.ilike.$pattern')
        .limit(20);

    return rows
        .whereType<Map>()
        .map((row) => UserLookupResult.fromJson(Map<String, dynamic>.from(row)))
        .toList();
  }
}
