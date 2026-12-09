import 'dart:convert';
import 'dart:developer' as dev;

import 'package:http/http.dart' as http;

import 'backend_config.dart';
import 'maid_content_cache_store.dart';

/// 活跃店员列表服务。
///
/// 从自托管后端读取 active.json（字符串数组），只有列表中的 vrcid 才会
/// 在「仅显示活跃店员」开关打开时显示。列表走本地缓存，拉取失败时保留
/// 旧数据，不阻塞启动。
class ActiveMaidService {
  ActiveMaidService._();

  static String get baseUrl => '${BackendConfig.normalizedBaseUrl}/';
  static const String _activePath = 'active.json';
  static const String _cacheKey = 'active_maid_ids';

  static Set<String>? _activeIds;
  static Future<Set<String>>? _fetching;

  /// 当前已加载的活跃列表；未加载成功时为 null。
  static Set<String>? get currentIds => _activeIds;

  /// 把解码结果解析成 vrcid 集合，供网络与测试复用。
  static Set<String> parseActiveIds(dynamic decoded) {
    if (decoded is! List) {
      throw const FormatException('active.json 应为字符串数组');
    }
    final ids = <String>{};
    for (final item in decoded) {
      final id = item.toString().trim();
      if (id.isNotEmpty) ids.add(id);
    }
    return ids;
  }

  static Future<Set<String>> fetchActiveIds({bool forceRefresh = false}) {
    if (!forceRefresh && _activeIds != null) {
      return Future.value(_activeIds!);
    }
    final fetching = _fetching;
    if (fetching != null) return fetching;
    return _fetching = _fetch().whenComplete(() => _fetching = null);
  }

  static Future<Set<String>> _fetch() async {
    try {
      await MaidContentCacheStore.ensureInitialized();
      final cached = _readCached();
      if (cached != null) _activeIds = cached;
    } catch (e, st) {
      dev.log(
        'Failed to read cached active maid ids: $e',
        name: 'ActiveMaidService',
        stackTrace: st,
      );
    }

    final uri = Uri.parse('$baseUrl$_activePath');
    try {
      final response = await http.get(uri);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('HTTP ${response.statusCode}');
      }
      final ids = parseActiveIds(jsonDecode(response.body));
      _activeIds = ids;
      try {
        await MaidContentCacheStore.write(_cacheKey, ids.toList());
      } catch (e, st) {
        dev.log(
          'Failed to cache active maid ids: $e',
          name: 'ActiveMaidService',
          stackTrace: st,
        );
      }
      return ids;
    } catch (e, st) {
      dev.log(
        'Failed to fetch active maid ids: $e',
        name: 'ActiveMaidService',
        stackTrace: st,
      );
      // 失败时保留旧缓存，且不把空结果写回缓存，便于下次重试。
      return _activeIds ?? const <String>{};
    }
  }

  static Set<String>? _readCached() {
    final raw = MaidContentCacheStore.read<List>(_cacheKey);
    if (raw == null) return null;
    final ids = <String>{};
    for (final item in raw) {
      final id = item.toString().trim();
      if (id.isNotEmpty) ids.add(id);
    }
    return ids;
  }
}
