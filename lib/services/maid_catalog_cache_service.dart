import 'dart:async';
import 'dart:developer' as dev;

import 'active_maid_service.dart';
import 'active_maid_settings.dart';
import 'maid_content_cache_store.dart';
import 'maid_image_manifest_service.dart';
import 'supabase_service.dart';
import '../utils/time_slot_availability.dart';

class MaidCatalogSnapshot {
  const MaidCatalogSnapshot({
    required this.maids,
    required this.reservations,
    required this.timeSlots,
    required this.bookingEnabled,
    required this.announcement,
    required this.maidByVrcid,
    required this.maidImageByVrcid,
    required this.hiddenMaidVrcids,
    required this.fetchedAt,
  });

  final List<Map<String, dynamic>> maids;
  final List<Map<String, dynamic>> reservations;
  final List<String> timeSlots;
  final bool bookingEnabled;
  final String announcement;
  final Map<String, Map<String, dynamic>> maidByVrcid;
  final Map<String, String> maidImageByVrcid;
  final Set<String> hiddenMaidVrcids;
  final DateTime fetchedAt;
}

class MaidCatalogCacheService {
  MaidCatalogCacheService._();

  static const String _cacheKey = 'maid_catalog_snapshot';

  static MaidCatalogSnapshot? _snapshot;
  static Future<MaidCatalogSnapshot>? _refreshing;

  // 「仅显示活跃店员」过滤条件。列表未加载成功时 activeIds 为 null，
  // 此时不做任何额外隐藏，避免拉取失败导致女仆全部消失。
  static Set<String>? _activeIds;
  static bool _activeOnly = false;

  static void configureActiveFilter({
    Set<String>? activeIds,
    required bool activeOnly,
  }) {
    _activeIds = activeIds;
    _activeOnly = activeOnly;
  }

  static Future<MaidCatalogSnapshot?> loadCachedSnapshot() async {
    await MaidContentCacheStore.ensureInitialized();
    await MaidImageManifestService.fetchManifest(forceRefresh: false);
    await _syncActiveFilter(forceRefresh: false);
    if (!MaidContentCacheStore.containsKey(_cacheKey)) {
      return null;
    }

    final raw = MaidContentCacheStore.read<Map>(_cacheKey);
    if (raw == null) return null;

    final snapshot = _snapshotFromCache(raw);
    _snapshot = snapshot;
    return snapshot;
  }

  static Future<MaidCatalogSnapshot> getSnapshot({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      if (_snapshot != null) {
        await MaidImageManifestService.fetchManifest(forceRefresh: false);
        await _syncActiveFilter(forceRefresh: false);
        _snapshot = _normalizeSnapshotImages(_snapshot!);
        return _snapshot!;
      }

      final cached = await loadCachedSnapshot();
      if (cached != null) {
        return cached;
      }
    }

    return refreshSnapshot();
  }

  static Future<MaidCatalogSnapshot> refreshSnapshot() {
    return _refreshing ??= _fetchAndCacheSnapshot().whenComplete(() {
      _refreshing = null;
    });
  }

  static void invalidate() {
    _snapshot = null;
  }

  static Future<void> _syncActiveFilter({required bool forceRefresh}) async {
    final activeIds = await ActiveMaidService.fetchActiveIds(
      forceRefresh: forceRefresh,
    );
    configureActiveFilter(
      activeIds: activeIds,
      activeOnly: ActiveMaidSettings.enabledNotifier.value,
    );
  }

  /// 开关切换后，用当前活跃列表重建隐藏集合并写回缓存，无需重新请求 Supabase。
  static Future<void> reapplyActiveFilter() async {
    await _syncActiveFilter(forceRefresh: false);
    final snapshot = _snapshot;
    if (snapshot == null) return;

    final rebuilt = _buildSnapshot(
      maids: snapshot.maids,
      reservations: snapshot.reservations,
      timeSlots: snapshot.timeSlots,
      bookingEnabled: snapshot.bookingEnabled,
      announcement: snapshot.announcement,
      fetchedAt: snapshot.fetchedAt,
    );
    _snapshot = rebuilt;
    try {
      await MaidContentCacheStore.ensureInitialized();
      await MaidContentCacheStore.write(_cacheKey, _snapshotToCache(rebuilt));
    } catch (e, st) {
      dev.log(
        'Failed to cache snapshot with active filter: $e',
        name: 'MaidCatalogCacheService',
        stackTrace: st,
      );
    }
  }

  static Future<MaidCatalogSnapshot> _fetchAndCacheSnapshot() async {
    await MaidImageManifestService.fetchManifest(forceRefresh: true);
    await _syncActiveFilter(forceRefresh: true);

    final rows = await SupabaseService.client
        .from('suki_booking')
        .select('maids,reservations,time_slots,booking_enabled,announcement')
        .limit(1);
    if (rows.isEmpty) {
      throw Exception('返回数据为空');
    }

    final first = Map<String, dynamic>.from(rows.first);

    final maids = ((first['maids'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final reservations = ((first['reservations'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final timeSlots = ((first['time_slots'] as List?) ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final snapshot = _buildSnapshot(
      maids: maids,
      reservations: reservations,
      timeSlots: timeSlots,
      bookingEnabled: first['booking_enabled'] == true,
      announcement: (first['announcement'] ?? '').toString().trim(),
      fetchedAt: DateTime.now(),
    );

    await MaidContentCacheStore.ensureInitialized();
    await MaidContentCacheStore.write(_cacheKey, _snapshotToCache(snapshot));

    _snapshot = snapshot;
    return snapshot;
  }

  static MaidCatalogSnapshot _snapshotFromCache(Map raw) {
    final cachedMaids = ((raw['maids'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final cachedReservations = ((raw['reservations'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final cachedTimeSlots = ((raw['timeSlots'] as List?) ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final bookingEnabled = raw['bookingEnabled'] == true;
    final announcement = (raw['announcement'] ?? '').toString().trim();
    final fetchedAtValue = raw['fetchedAt'];
    final fetchedAt = fetchedAtValue is num
        ? DateTime.fromMillisecondsSinceEpoch(fetchedAtValue.toInt())
        : DateTime.now();

    return _buildSnapshot(
      maids: cachedMaids,
      reservations: cachedReservations,
      timeSlots: cachedTimeSlots,
      bookingEnabled: bookingEnabled,
      announcement: announcement,
      fetchedAt: fetchedAt,
    );
  }

  static Map<String, dynamic> _snapshotToCache(MaidCatalogSnapshot snapshot) {
    return {
      'maids': snapshot.maids,
      'reservations': snapshot.reservations,
      'timeSlots': snapshot.timeSlots,
      'bookingEnabled': snapshot.bookingEnabled,
      'announcement': snapshot.announcement,
      'fetchedAt': snapshot.fetchedAt.millisecondsSinceEpoch,
    };
  }

  static MaidCatalogSnapshot _buildSnapshot({
    required List<Map<String, dynamic>> maids,
    required List<Map<String, dynamic>> reservations,
    required List<String> timeSlots,
    required bool bookingEnabled,
    required String announcement,
    required DateTime fetchedAt,
  }) {
    final normalizedMaids = <Map<String, dynamic>>[];
    final maidByVrcid = <String, Map<String, dynamic>>{};
    final maidImageByVrcid = <String, String>{};
    final hiddenMaidVrcids = <String>{};

    for (final maid in maids) {
      final normalized = Map<String, dynamic>.from(maid);
      if (normalized.containsKey('disabledTimeSlots')) {
        normalized['disabledTimeSlots'] = normalizeDisabledTimeSlots(
          normalized['disabledTimeSlots'],
        ).toList();
      }
      final vrcid = (normalized['vrcid'] ?? '').toString().trim();
      if (vrcid.isEmpty) {
        normalized.remove('image');
        normalizedMaids.add(normalized);
        continue;
      }

      final resolvedImage = MaidImageManifestService.resolveImageUrl(vrcid);
      normalized['image'] = resolvedImage;

      normalizedMaids.add(normalized);
      maidByVrcid[vrcid] = normalized;
      maidImageByVrcid[vrcid] = resolvedImage;
      if (shouldHideVrcid(normalized, vrcid, _activeIds, _activeOnly)) {
        hiddenMaidVrcids.add(vrcid);
      }
    }

    return MaidCatalogSnapshot(
      maids: normalizedMaids,
      reservations: reservations,
      timeSlots: timeSlots,
      bookingEnabled: bookingEnabled,
      announcement: announcement,
      maidByVrcid: maidByVrcid,
      maidImageByVrcid: maidImageByVrcid,
      hiddenMaidVrcids: hiddenMaidVrcids,
      fetchedAt: fetchedAt,
    );
  }

  static MaidCatalogSnapshot _normalizeSnapshotImages(
    MaidCatalogSnapshot snapshot,
  ) {
    final maids = snapshot.maids.map((maid) {
      final normalized = Map<String, dynamic>.from(maid);
      final vrcid = (normalized['vrcid'] ?? '').toString().trim();
      if (vrcid.isEmpty) {
        normalized.remove('image');
      } else {
        normalized['image'] = MaidImageManifestService.resolveImageUrl(vrcid);
      }
      return normalized;
    }).toList();

    return _buildSnapshot(
      maids: maids,
      reservations: snapshot.reservations,
      timeSlots: snapshot.timeSlots,
      bookingEnabled: snapshot.bookingEnabled,
      announcement: snapshot.announcement,
      fetchedAt: snapshot.fetchedAt,
    );
  }

  /// 前台/鱼七无条件隐藏；活跃过滤开启时，不在列表中的也隐藏。
  /// 列表未加载成功（activeIds == null）时不额外隐藏，避免误伤。
  static bool shouldHideVrcid(
    Map<String, dynamic> maid,
    String vrcid,
    Set<String>? activeIds,
    bool activeOnly,
  ) {
    if (vrcid.isEmpty) return false;
    if (_shouldHideMaid(maid)) return true;
    if (activeOnly && (activeIds == null || !activeIds.contains(vrcid))) {
      return true;
    }
    return false;
  }

  static bool _shouldHideMaid(Map<String, dynamic> maid) {
    final name = (maid['name'] ?? '').toString().trim();
    if (name == '鱼七') return true;

    final tags =
        (maid['tags'] as List?)?.map((e) => e.toString()).toList() ??
        const <String>[];
    return tags.any((tag) => tag.contains('前台'));
  }
}
