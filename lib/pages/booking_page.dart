import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_shell.dart';
import '../services/booking_service.dart';
import '../services/global_cache_refresh_service.dart';
import '../services/maid_catalog_cache_service.dart';
import '../services/supabase_service.dart';
import '../utils/maid_services.dart';
import '../utils/time_slot_availability.dart';
import '../widgets/main_app_bar.dart';
import '../widgets/maid_card.dart';
import '../widgets/maid_service_picker.dart';
import '../widgets/random_maid_dialog.dart';
import '../widgets/responsive_shell.dart';

class MaidViewData {
  const MaidViewData({
    required this.maid,
    required this.uniqueId,
    required this.status,
    required this.isFavorite,
    required this.originalIndex,
  });

  final Map<String, dynamic> maid;
  final String uniqueId;
  final MaidStatus status;
  final bool isFavorite;
  final int originalIndex;
}

class BookingPage extends StatefulWidget {
  const BookingPage({super.key, this.forceAllBookableForTest = false});

  final bool forceAllBookableForTest;

  @override
  State<BookingPage> createState() => _BookingPageState();
}

class _BookingPageState extends State<BookingPage> {
  bool _loading = true;
  String? _error;
  bool _bookingEnabled = true;
  List<Map<String, dynamic>> _maids = const [];
  List<Map<String, dynamic>> _reservations = const [];
  Set<String> _hiddenMaidVrcids = const <String>{};
  List<String> _timeSlots = const [];
  Set<String> _bookedSlotKeys = const <String>{};
  Set<String> _favoriteIds = <String>{};
  final Set<String> _favoriteSubmittingIds = <String>{};
  final Set<String> _submittingKeys = <String>{};
  bool _randomPoolPrimed = false;
  bool _randomPreparing = false;
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  User? _currentUser;
  StreamSubscription<AuthState>? _authStateSub;
  late final VoidCallback _tabReselectListener;
  late final VoidCallback _globalRefreshListener;

  @override
  void initState() {
    super.initState();
    _currentUser = SupabaseService.client.auth.currentUser;
    _authStateSub = SupabaseService.client.auth.onAuthStateChange.listen((
      event,
    ) {
      if (!mounted) return;
      setState(() {
        _currentUser = event.session?.user;
      });
      unawaited(_loadFavorites());
    });
    _tabReselectListener = () {
      final event = AppShell.tabReselectNotifier.value;
      if (event == null || event.index != AppShell.bookingTabIndex()) return;
      _handleTabReselect(event.action);
    };
    AppShell.tabReselectNotifier.addListener(_tabReselectListener);
    _globalRefreshListener = () {
      unawaited(_reloadFromCache());
    };
    GlobalCacheRefreshService.revision.addListener(_globalRefreshListener);
    _initPage();
  }

  @override
  void dispose() {
    AppShell.tabReselectNotifier.removeListener(_tabReselectListener);
    GlobalCacheRefreshService.revision.removeListener(_globalRefreshListener);
    _authStateSub?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _handleTabReselect(TabReselectAction action) async {
    if (!mounted) return;
    if (action == TabReselectAction.scrollToTop) {
      if (_scrollController.hasClients) {
        await _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }
    MaidCatalogCacheService.invalidate();
    await _fetchMaids(forceRefresh: true);
  }

  Future<void> _initPage() async {
    await _loadFavorites();
    await _fetchMaids();
  }

  Future<void> _loadFavorites() async {
    final user = SupabaseService.client.auth.currentUser;
    if (user == null) {
      if (!mounted) return;
      setState(() {
        _favoriteIds = <String>{};
      });
      return;
    }

    final data = await SupabaseService.client
        .from('suki_profiles')
        .select('favorite_maids')
        .eq('id', user.id)
        .maybeSingle();
    final ids = ((data?['favorite_maids'] as List?) ?? const <dynamic>[])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    if (!mounted) return;
    setState(() {
      _favoriteIds = ids;
    });
  }

  Future<void> _toggleFavorite(Map<String, dynamic> maid) async {
    final user = SupabaseService.client.auth.currentUser;
    if (user == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('请先登录后再收藏'),
          action: SnackBarAction(
            label: '去登录',
            onPressed: () => AppShell.switchToTab(AppShell.meTabIndex()),
          ),
        ),
      );
      return;
    }

    final maidVrcid = _maidFavoriteId(maid);
    if (maidVrcid.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('该女仆缺少 VRCID，暂时无法收藏')));
      return;
    }
    if (_favoriteSubmittingIds.contains(maidVrcid)) return;

    setState(() {
      _favoriteSubmittingIds.add(maidVrcid);
    });

    try {
      final wasFavorite = _favoriteIds.contains(maidVrcid);
      final result = await SupabaseService.client.rpc(
        'toggle_favorite_maid',
        params: {'p_maid_vrcid': maidVrcid},
      );
      if (!mounted) return;
      if (result != true) {
        throw Exception('收藏操作失败');
      }
      setState(() {
        if (wasFavorite) {
          _favoriteIds.remove(maidVrcid);
        } else {
          _favoriteIds.add(maidVrcid);
        }
      });
    } catch (e) {
      if (!mounted) return;
      final message = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message.isEmpty ? '收藏操作失败' : message)),
      );
    } finally {
      if (mounted) {
        setState(() {
          _favoriteSubmittingIds.remove(maidVrcid);
        });
      }
    }
  }

  Future<void> _fetchMaids({bool forceRefresh = false}) async {
    if (!mounted) return;

    try {
      if (!forceRefresh) {
        final cached = await MaidCatalogCacheService.loadCachedSnapshot();
        if (cached != null) {
          if (!mounted) return;
          _applySnapshot(cached);
          setState(() {
            _loading = false;
            _error = null;
          });
          if (!GlobalCacheRefreshService.recentlyCompleted) {
            unawaited(_refreshMaidsInBackground());
          }
          return;
        }
      }

      setState(() {
        _loading = true;
        _error = null;
      });

      final snapshot = forceRefresh
          ? await MaidCatalogCacheService.refreshSnapshot()
          : await MaidCatalogCacheService.getSnapshot(forceRefresh: true);
      if (!mounted) return;
      _applySnapshot(snapshot);
      setState(() {
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _reloadFromCache() async {
    final cached = await MaidCatalogCacheService.loadCachedSnapshot();
    if (!mounted || cached == null) return;
    setState(() {
      _applySnapshot(cached);
      _loading = false;
      _error = null;
    });
  }

  void _applySnapshot(MaidCatalogSnapshot snapshot) {
    _maids = snapshot.maids;
    _reservations = snapshot.reservations;
    _bookingEnabled = snapshot.bookingEnabled;
    _hiddenMaidVrcids = snapshot.hiddenMaidVrcids;
    _timeSlots = snapshot.timeSlots;
    _bookedSlotKeys = snapshot.reservations
        .map((e) => Map<String, dynamic>.from(e))
        .where(
          (a) =>
              (a['maidVrcid'] ?? '').toString().trim().isNotEmpty &&
              (a['timeSlot'] ?? '').toString().trim().isNotEmpty,
        )
        .map(
          (a) =>
              '${(a['maidVrcid'] ?? '').toString().trim()}|${(a['timeSlot'] ?? '').toString().trim()}',
        )
        .toSet();
  }

  Set<String> _disabledTimeSlotsFor(Map<String, dynamic> maid) {
    return normalizeDisabledTimeSlots(maid['disabledTimeSlots']);
  }

  List<String> _bookableTimeSlotsFor(Map<String, dynamic> maid) {
    return availableTimeSlots(_timeSlots, _disabledTimeSlotsFor(maid));
  }

  Future<void> _refreshMaidsInBackground() async {
    try {
      final snapshot = await MaidCatalogCacheService.refreshSnapshot();
      if (!mounted) return;
      setState(() {
        _applySnapshot(snapshot);
      });
    } catch (_) {
      // Keep the cached state if refresh fails.
    }
  }

  String _maidUniqueId(Map<String, dynamic> maid) {
    final id = (maid['id'] ?? '').toString().trim();
    if (id.isNotEmpty) return id;
    final vrcid = (maid['vrcid'] ?? '').toString().trim();
    if (vrcid.isNotEmpty) return vrcid;
    return (maid['name'] ?? '').toString().trim();
  }

  String _maidFavoriteId(Map<String, dynamic> maid) {
    return (maid['vrcid'] ?? '').toString().trim();
  }

  MaidStatus _statusForMaid(Map<String, dynamic> maid) {
    if (widget.forceAllBookableForTest) return MaidStatus.available;
    final disabled = maid['disabled'] == true;
    if (!_bookingEnabled || disabled || _bookableTimeSlotsFor(maid).isEmpty) {
      return MaidStatus.closed;
    }
    final maidVrcid = (maid['vrcid'] ?? '').toString().trim();
    if (areAllBookableTimeSlotsBooked(
      timeSlots: _timeSlots,
      disabledTimeSlots: _disabledTimeSlotsFor(maid),
      bookedSlotKeys: _bookedSlotKeys,
      maidVrcid: maidVrcid,
    )) {
      return MaidStatus.full;
    }
    return MaidStatus.available;
  }

  int _statusPriority(MaidStatus status) {
    switch (status) {
      case MaidStatus.available:
        return 0;
      case MaidStatus.full:
        return 1;
      case MaidStatus.closed:
        return 2;
    }
  }

  List<MaidViewData> _buildSortedMaids() {
    final items = <MaidViewData>[];
    for (int i = 0; i < _maids.length; i++) {
      final maid = _maids[i];
      if (_shouldHideMaid(maid)) continue;
      final uniqueId = _maidUniqueId(maid);
      items.add(
        MaidViewData(
          maid: maid,
          uniqueId: uniqueId,
          status: _statusForMaid(maid),
          isFavorite: _favoriteIds.contains(_maidFavoriteId(maid)),
          originalIndex: i,
        ),
      );
    }
    items.sort((a, b) {
      if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
      final statusCompare = _statusPriority(
        a.status,
      ).compareTo(_statusPriority(b.status));
      if (statusCompare != 0) return statusCompare;
      return a.originalIndex.compareTo(b.originalIndex);
    });
    return items;
  }

  bool _shouldHideMaid(Map<String, dynamic> maid) {
    final vrcid = (maid['vrcid'] ?? '').toString().trim();
    if (vrcid.isNotEmpty && _hiddenMaidVrcids.contains(vrcid)) return true;

    final name = (maid['name'] ?? '').toString().trim();
    if (name == '鱼七') return true;

    final tags =
        (maid['tags'] as List?)?.map((e) => e.toString()).toList() ??
        const <String>[];
    return tags.any((tag) => tag.contains('前台'));
  }

  List<MaidViewData> _filterMaidsBySearch(List<MaidViewData> items) {
    final keyword = _searchController.text.trim().toLowerCase();
    if (keyword.isEmpty) return items;
    return items.where((item) {
      final maid = item.maid;
      final name = (maid['name'] ?? '').toString().toLowerCase();
      final vrcid = (maid['vrcid'] ?? '').toString().toLowerCase();
      final signature = (maid['signature'] ?? '').toString().toLowerCase();
      final tags =
          (maid['tags'] as List?)?.map((e) => e.toString().toLowerCase()) ??
          const [];
      return name.contains(keyword) ||
          vrcid.contains(keyword) ||
          signature.contains(keyword) ||
          tags.any((tag) => tag.contains(keyword));
    }).toList();
  }

  bool _isSubmittingAnySlot(String uniqueId) {
    return _submittingKeys.any((key) => key.startsWith('$uniqueId|'));
  }

  /// 随机池：营业中、且当前用户仍有时段可约的女仆。
  List<MaidViewData> _buildRandomPool() {
    final myBookedSlots = _bookedSlotsByUserId(_currentUser?.id ?? '');
    return _buildSortedMaids()
        .where((item) => item.status == MaidStatus.available)
        .where((item) {
          final maidVrcid = (item.maid['vrcid'] ?? '').toString().trim();
          return availableTimeSlotsForUser(
            timeSlots: _timeSlots,
            disabledTimeSlots: _disabledTimeSlotsFor(item.maid),
            bookedSlotKeys: _bookedSlotKeys,
            myBookedSlots: myBookedSlots,
            maidVrcid: maidVrcid,
          ).isNotEmpty;
        })
        .toList();
  }

  /// 随机女仆。
  ///
  /// 每次进入页面后，第一次点击会刷新一次数据库；之后为了避免频繁请求，
  /// 只使用本地缓存。预约未开放时退化为「随机浏览全部女仆」。
  Future<void> _openRandomMaid() async {
    if (_randomPreparing) return;

    if (!_randomPoolPrimed) {
      setState(() => _randomPreparing = true);
      try {
        final snapshot = await MaidCatalogCacheService.refreshSnapshot();
        if (!mounted) return;
        setState(() {
          _applySnapshot(snapshot);
          _randomPoolPrimed = true;
        });
      } catch (_) {
        // 刷新失败时继续使用本地缓存，不打断随机。
        if (mounted) {
          setState(() => _randomPoolPrimed = true);
        }
      } finally {
        if (mounted) setState(() => _randomPreparing = false);
      }
    }
    if (!mounted) return;

    final bookingOpen = _bookingEnabled;
    final pool = bookingOpen ? _buildRandomPool() : _buildSortedMaids();
    if (pool.isEmpty) {
      _showMessage(bookingOpen ? '预约已开启，但当前没有可预约的女仆，请稍后再试' : '暂无可展示的女仆');
      return;
    }

    final picked = await showRandomMaidDialog(
      context,
      pool.map((item) => item.maid).toList(),
      canBook: bookingOpen,
    );
    if (!mounted || picked == null || !bookingOpen) return;

    final pickedId = _maidUniqueId(picked);
    final item = pool.firstWhere(
      (entry) => identical(entry.maid, picked) || entry.uniqueId == pickedId,
      orElse: () => pool.first,
    );
    await _onBookTap(item: item);
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _onBookTap({required MaidViewData item}) async {
    if (item.status != MaidStatus.available) return;

    if (_currentUser == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('请先登录后再预约'),
          action: SnackBarAction(
            label: '去登录',
            onPressed: () => AppShell.switchToTab(AppShell.meTabIndex()),
          ),
        ),
      );
      return;
    }

    if (_timeSlots.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('今日未配置排班时段')));
      return;
    }

    final myUserId = _currentUser?.id ?? '';
    final myBookedSlots = _bookedSlotsByUserId(myUserId);

    final maidVrcid = (item.maid['vrcid'] ?? '').toString().trim();
    final disabledTimeSlots = _disabledTimeSlotsFor(item.maid);
    final bookableTimeSlots = availableTimeSlots(_timeSlots, disabledTimeSlots);
    final availableSlots = availableTimeSlotsForUser(
      timeSlots: _timeSlots,
      disabledTimeSlots: disabledTimeSlots,
      bookedSlotKeys: _bookedSlotKeys,
      myBookedSlots: myBookedSlots,
      maidVrcid: maidVrcid,
    );
    if (availableSlots.isEmpty) {
      final message = bookableTimeSlots.isEmpty
          ? '今日没有可营业的预约时段'
          : '该女仆可选时段已满，或你在该时段已有预约';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      return;
    }

    String selectedSlot = availableSlots.first;
    bool withFriend = false;
    final serviceOptions = MaidServiceOptions.fromMaid(item.maid);
    Set<String> selectedServices = <String>{};
    final friendVrcidController = TextEditingController();
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final media = MediaQuery.of(sheetContext);
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final scheme = Theme.of(context).colorScheme;
            return Padding(
              padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
              child: SafeArea(
                top: false,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: media.size.height * 0.85,
                  ),
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '确认预约',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 10),
                          Text('女仆：${(item.maid['name'] ?? '未命名').toString()}'),
                          const SizedBox(height: 10),
                          const Text(
                            '选择时段',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _timeSlots.map((slot) {
                              final booked = _bookedSlotKeys.contains(
                                '$maidVrcid|$slot',
                              );
                              final alreadyBookedByMe = myBookedSlots.contains(
                                slot,
                              );
                              final notOperating = disabledTimeSlots.contains(
                                slot,
                              );
                              final isBooked = booked || alreadyBookedByMe;
                              final disabled = notOperating || isBooked;
                              final isSelected = selectedSlot == slot;
                              final statusLabel = notOperating
                                  ? '该时段不营业'
                                  : isBooked
                                  ? '已被预约'
                                  : '可预约';
                              return ChoiceChip(
                                label: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Text(slot),
                                    const SizedBox(height: 2),
                                    Text(
                                      statusLabel,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isSelected
                                            ? scheme.onPrimary
                                            : (disabled
                                                  ? Colors.grey
                                                  : scheme.primary),
                                      ),
                                    ),
                                  ],
                                ),
                                selected: isSelected,
                                showCheckmark: false,
                                selectedColor: scheme.primary,
                                labelStyle: isSelected
                                    ? TextStyle(
                                        color: scheme.onPrimary,
                                        fontWeight: FontWeight.w700,
                                      )
                                    : null,
                                onSelected: disabled
                                    ? null
                                    : (_) {
                                        setSheetState(
                                          () => selectedSlot = slot,
                                        );
                                      },
                              );
                            }).toList(),
                          ),
                          if (serviceOptions.isSelectable) ...[
                            const SizedBox(height: 12),
                            MaidServicePicker(
                              options: serviceOptions,
                              selected: selectedServices,
                              onChanged: (next) {
                                setSheetState(() => selectedServices = next);
                              },
                            ),
                          ],
                          const SizedBox(height: 8),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: withFriend,
                            onChanged: (value) {
                              setSheetState(() {
                                withFriend = value;
                              });
                            },
                            title: const Text('是否带朋友'),
                          ),
                          if (withFriend) ...[
                            const SizedBox(height: 8),
                            TextField(
                              controller: friendVrcidController,
                              textInputAction: TextInputAction.done,
                              decoration: const InputDecoration(
                                labelText: '好友 VRCID',
                                hintText: '请输入好友的 VRCID',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                              onPressed: () {
                                if (!availableSlots.contains(selectedSlot)) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('所选时段暂不可预约')),
                                  );
                                  return;
                                }
                                if (withFriend &&
                                    friendVrcidController.text.trim().isEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('请先填写好友 VRCID'),
                                    ),
                                  );
                                  return;
                                }
                                Navigator.of(sheetContext).pop(true);
                              },
                              child: const Text('确认预约'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (confirmed != true) return;

    if (!availableSlots.contains(selectedSlot)) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('所选时段暂不可预约')));
      return;
    }

    final submitKey = '${item.uniqueId}|$selectedSlot';
    final services = serviceOptions
        .sanitizeSelection(selectedServices)
        .toList();
    setState(() {
      _submittingKeys.add(submitKey);
    });

    try {
      await BookingService.addReservation(
        maid: item.maid,
        timeSlot: selectedSlot,
        withFriend: withFriend,
        friendVrcid: friendVrcidController.text,
        services: services,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('预约成功')));
      MaidCatalogCacheService.invalidate();
      await _fetchMaids(forceRefresh: true);
    } catch (e) {
      if (!mounted) return;
      final message = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message.isEmpty ? '预约失败' : message)),
      );
    } finally {
      if (mounted) {
        setState(() {
          _submittingKeys.remove(submitKey);
        });
      }
    }
  }

  Set<String> _bookedSlotsByUserId(String userId) {
    if (userId.isEmpty) return const <String>{};
    return _reservations
        .map((e) => Map<String, dynamic>.from(e))
        .where(
          (a) =>
              (a['guestUserId'] ?? '').toString().trim() == userId &&
              (a['timeSlot'] ?? '').toString().trim().isNotEmpty,
        )
        .map((a) => (a['timeSlot'] ?? '').toString().trim())
        .toSet();
  }

  @override
  Widget build(BuildContext context) {
    final visibleMaids = _buildSortedMaids();
    final totalCount = visibleMaids.length;
    final availableCount = visibleMaids
        .where((item) => item.status == MaidStatus.available)
        .length;

    return Scaffold(
      // 宽屏左栏已经承担了导航与宣传链接，顶栏不再显示。
      appBar: ShellScope.isWide(context)
          ? null
          : MainAppBar(
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '预约',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '($availableCount/$totalCount)',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () async {
                    final uri = Uri.parse('https://vrcsuki.chat/catlife');
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  },
                  child: const Text('猫生重开'),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextButton(
                    onPressed: () async {
                      final uri = Uri.parse('https://vrcsuki.chat/catking');
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    },
                    child: const Text('猫王争霸'),
                  ),
                ),
              ],
            ),
      floatingActionButton: _loading || _error != null
          ? null
          : FloatingActionButton(
              onPressed: _randomPreparing ? null : _openRandomMaid,
              tooltip: '随机女仆',
              child: _randomPreparing
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.casino_outlined),
            ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('请求失败: $_error', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _fetchMaids, child: const Text('重试')),
            ],
          ),
        ),
      );
    }

    final sortedMaids = _buildSortedMaids();
    final visibleMaids = _filterMaidsBySearch(sortedMaids);
    final totalCount = sortedMaids.length;
    final availableCount = sortedMaids
        .where((item) => item.status == MaidStatus.available)
        .length;
    return RefreshIndicator(
      onRefresh: () async {
        MaidCatalogCacheService.invalidate();
        await _fetchMaids(forceRefresh: true);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          int count = 1;
          if (width >= 1400) {
            count = 5;
          } else if (width >= 1100) {
            count = 4;
          } else if (width >= 760) {
            count = 3;
          } else if (width >= 520) {
            count = 2;
          }

          return CustomScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (ShellScope.isWide(context)) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '预约',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '($availableCount/$totalCount)',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                      ],
                      TextField(
                        controller: _searchController,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: '搜索女仆（昵称/介绍/标签）',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _searchController.text.isEmpty
                              ? null
                              : IconButton(
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() {});
                                  },
                                  icon: const Icon(Icons.clear),
                                ),
                          filled: true,
                          fillColor:
                              Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFF1E1E1E)
                              : Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_timeSlots.isEmpty)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFEAF4),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFFFA0CC)),
                          ),
                          child: const Text(
                            '今日未配置排班时段，暂不可预约',
                            style: TextStyle(
                              color: Color(0xFFD31F7C),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      if (!_bookingEnabled)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFEAF4),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFFFA0CC)),
                          ),
                          child: const Text(
                            '预约系统未开放，目前全部不可预约',
                            style: TextStyle(
                              color: Color(0xFFD31F7C),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                sliver: SliverToBoxAdapter(
                  child: LayoutBuilder(
                    builder: (context, innerConstraints) {
                      const spacing = 14.0;
                      final itemWidth =
                          (innerConstraints.maxWidth - spacing * (count - 1)) /
                          count;

                      return Wrap(
                        spacing: spacing,
                        runSpacing: spacing,
                        children: [
                          for (final item in visibleMaids)
                            SizedBox(
                              key: ValueKey(item.uniqueId),
                              width: itemWidth,
                              child: MaidCard(
                                maid: item.maid,
                                status: item.status,
                                isFavorite: item.isFavorite,
                                onToggleFavorite: () =>
                                    _toggleFavorite(item.maid),
                                onBook: () => _onBookTap(item: item),
                                submitting: _isSubmittingAnySlot(item.uniqueId),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
