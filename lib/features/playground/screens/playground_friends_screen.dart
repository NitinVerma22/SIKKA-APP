import 'dart:convert';
import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sikkaplay/features/playground/services/playground_service.dart';
import 'package:sikkaplay/features/games/shared/utils/game_notifications.dart';
import 'package:sikkaplay/features/playground/screens/playground_blocked_users_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:math';
import 'dart:ui';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sikkaplay/features/profile/controllers/user_controller.dart';
import 'package:sikkaplay/core/config/config_service.dart';
import 'package:sikkaplay/shared/layouts/main_layout.dart';

class PlaygroundFriendsScreen extends ConsumerStatefulWidget {
  const PlaygroundFriendsScreen({super.key});

  @override
  ConsumerState<PlaygroundFriendsScreen> createState() => _PlaygroundFriendsScreenState();
}

class _PlaygroundFriendsScreenState extends ConsumerState<PlaygroundFriendsScreen> {
  final PlaygroundService _service = PlaygroundService();
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;

  bool _isLoading = true;
  List<dynamic> get _friends => ref.watch(globalFriendsListProvider);
  List<dynamic> get _pendingRequests => ref.watch(globalPendingRequestsProvider);
  List<dynamic> _searchResults = [];
  bool _isSearching = false;
  Map<String, String> _chatClearTimes = {};

  // Tabs state: 0 = All Friends, 1 = Suggestions, 2 = Requests
  int _selectedTab = 0;
  bool _isSuspended = false;
  String? _suspendedUntil;
  String? _suspendedReason;

  // Suggestions state
  List<dynamic> _suggestions = [];
  int _suggestionsPage = 1;
  bool _loadingSuggestions = false;
  bool _hasMoreSuggestions = true;
  final Set<String> _sentSuggestionsRequestIds = {};

  // Friends pagination limit
  int _friendsLimit = 10;

  @override
  void initState() {
    super.initState();
    _initLocalCacheAndFetch();
  }

  Future<void> _initLocalCacheAndFetch() async {
    final inMemory = ref.read(globalFriendsListProvider);
    if (inMemory.isNotEmpty) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
      _loadFriendsData(silent: true);
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString('cached_friends_portal_list');
      if (cached != null && cached.isNotEmpty) {
        final list = json.decode(cached);
        if (list is List && list.isNotEmpty && mounted) {
          ref.read(globalFriendsListProvider.notifier).state = list;
          setState(() => _isLoading = false);
          _loadFriendsData(silent: true);
          return;
        }
      }
    } catch (e) {
      debugPrint('Error reading cached friends list: $e');
    }

    _loadFriendsData(silent: false);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _loadFriendsData({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _isLoading = true;
      });
    }

    final res = await _service.getFriendsList();
    if (!mounted) return;

    if (res['success'] == true) {
      final List<dynamic> loadedFriends = res['friends'] ?? [];
      final Map<String, String> clearTimes = {};
      final prefs = await SharedPreferences.getInstance();
      for (var f in loadedFriends) {
        final friendId = f['id']?.toString() ?? '';
        if (friendId.isNotEmpty) {
          final clearTime = prefs.getString('chat_clear_time_$friendId');
          if (clearTime != null) {
            clearTimes[friendId] = clearTime;
          }
        }
      }

      ref.read(globalFriendsListProvider.notifier).state = loadedFriends;
      ref.read(globalPendingRequestsProvider.notifier).state = res['pendingRequests'] ?? [];
      
      // Save to disk cache for instant 0ms display on next tab visit
      try {
        await prefs.setString('cached_friends_portal_list', json.encode(loadedFriends));
      } catch (e) {
        debugPrint('Error saving friends disk cache: $e');
      }

      setState(() {
        _chatClearTimes = clearTimes;
        _isSuspended = res['isSuspended'] == true;
        _suspendedUntil = res['suspendedUntil']?.toString();
        _suspendedReason = res['suspendedReason']?.toString();
        _isLoading = false;
      });
    } else {
      setState(() {
        _isLoading = false;
      });
      if (!silent) {
        GameNotifications.showCoinUpdate(context, 'Failed to load friends');
      }
    }
  }

  Future<void> _loadSuggestions({bool isRefresh = false}) async {
    if (_loadingSuggestions) return;

    setState(() {
      _loadingSuggestions = true;
      if (isRefresh) {
        _suggestionsPage = 1;
        _suggestions = [];
        _hasMoreSuggestions = true;
      }
    });

    final res = await _service.getFriendSuggestions(_suggestionsPage, limit: 8);
    if (!mounted) return;

    if (res['success'] == true) {
      final List<dynamic> loaded = res['suggestions'] ?? [];
      setState(() {
        if (isRefresh) {
          _suggestions = loaded;
        } else {
          _suggestions.addAll(loaded);
        }
        _hasMoreSuggestions = loaded.length == 8;
        _loadingSuggestions = false;
      });
    } else {
      setState(() {
        _loadingSuggestions = false;
      });
      GameNotifications.showCoinUpdate(context, res['error'] ?? 'Failed to load suggestions');
    }
  }

  void _searchFriends(String val) {
    if (_debounce?.isActive ?? false) _debounce!.cancel();

    if (val.trim().isEmpty) {
      setState(() {
        _isSearching = false;
        _searchResults = [];
      });
      return;
    }

    setState(() {
      _isSearching = true;
    });

    _debounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted || !_isSearching) return;
      final query = val.trim();
      final res = await _service.searchFriends(query);
      if (!mounted || !_isSearching) return;

      if (res['success'] == true) {
        setState(() {
          _searchResults = res['users'] ?? [];
        });
      }
    });
  }

  Future<void> _sendRequest(String targetId) async {
    final res = await _service.sendFriendRequest(targetId);
    if (!mounted) return;

    if (res['success'] == true) {
      GameNotifications.showCoinUpdate(context, 'Friend request sent!');
      _searchController.clear();
      setState(() {
        _isSearching = false;
        _searchResults = [];
      });
      _loadFriendsData(silent: true);
    } else {
      GameNotifications.showCoinUpdate(context, res['error'] ?? 'Request failed');
    }
  }

  Future<void> _acceptRequest(String friendshipId) async {
    final res = await _service.acceptFriendRequest(friendshipId);
    if (!mounted) return;

    if (res['success'] == true) {
      GameNotifications.showCoinUpdate(context, 'Request accepted!');
      _loadFriendsData(silent: true);
    } else {
      GameNotifications.showCoinUpdate(context, res['error'] ?? 'Approval failed');
    }
  }

  // --- UI Builders ---

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: const Color(0xFFFAFBFD),
      elevation: 0,
      centerTitle: false,
      actions: [
        IconButton(
          icon: const Icon(Icons.settings_rounded, color: Color(0xFF3C096C)),
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PlaygroundBlockedUsersScreen()),
            );
          },
        ),
        const SizedBox(width: 8),
      ],
      leading: IconButton(
        icon: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.black.withOpacity(0.05)),
          ),
          child: const Icon(Icons.arrow_back_ios_new_rounded, color: Color(0xFF3C096C), size: 16),
        ),
        onPressed: () => Navigator.pop(context),
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Friends Portal ',
                style: GoogleFonts.outfit(
                  color: const Color(0xFF3C096C),
                  fontWeight: FontWeight.w900,
                  fontSize: 18,
                ),
              ),
              const Text('🚀', style: TextStyle(fontSize: 18)),
            ],
          ),
          Text(
            '• Chat, Play & Win Together! •',
            style: GoogleFonts.outfit(
              color: Colors.black38,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          )
        ],
      ),
    );
  }

  Widget _buildGrowCircleBanner() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          colors: [
            const Color(0xFFF3E8FF).withOpacity(0.8),
            const Color(0xFFFAFBFD),
          ],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7B2CBF).withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          )
        ]
      ),
      child: Row(
        children: [
          // Graphic placeholder
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: const Color(0xFFE9D5FF),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.group_add_rounded, color: Color(0xFF7B2CBF), size: 32),
              ),
              Positioned(
                top: -10,
                right: -10,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF7B2CBF),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.favorite, color: Colors.white, size: 14),
                ),
              )
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('No chats found', style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w900, color: const Color(0xFF3C096C))),
                const SizedBox(height: 4),
                Text('Add friends to chat, play\nand earn exciting rewards!', style: GoogleFonts.outfit(fontSize: 11, color: Colors.black54)),
              ],
            ),
          ),
          ElevatedButton(
            onPressed: _shareReferral,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF7B2CBF),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
            ),
            child: Row(
              children: [
                Text('Invite Friends', style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
                const SizedBox(width: 4),
                const Icon(Icons.person_add_alt_1_rounded, size: 14, color: Colors.white),
              ],
            ),
          )
        ],
      ),
    );
  }

  Future<void> _shareReferral() async {
    try {
      final userState = ref.read(userProvider);
      final userData = userState.userData ?? {};
      final String referralCode = userData['referralCode']?.toString() ?? 'SIKKAPLAY';
      final appConfig = ref.read(appConfigProvider).config;
      final String appLink = appConfig?['apkDownloadUrl'] ?? 'https://sikkaplay.com';

      List<XFile> shareFiles = [];
      try {
        ByteData bytes;
        try {
          bytes = await rootBundle.load('assets/images/referral_share_banner.png');
        } catch (_) {
          bytes = await rootBundle.load('assets/images/referral_share_banner.webp');
        }
        final Uint8List list = bytes.buffer.asUint8List();
        final tempDir = await getTemporaryDirectory();
        final file = File('${tempDir.path}/referral_share_banner.png');
        await file.writeAsBytes(list);
        shareFiles.add(XFile(file.path));
      } catch (e) {
        debugPrint('Referral image asset load fallback: $e');
      }

      final String cleanCode = referralCode.trim().isNotEmpty ? referralCode.trim() : 'SIKKAGAMES';
      final String cleanLink = appLink.trim().isNotEmpty ? appLink.trim() : 'https://sikkaplay.com';

      final String shareText =
          '🚀 Join Sikka Games to play games, watch reels & win real rewards! 🎁💰\n\n'
          '🔥 Use My Referral Code: 💎 $cleanCode 💎\n\n'
          '📲 Download the app & claim your bonus now:\n$cleanLink';

      if (shareFiles.isNotEmpty) {
        await SharePlus.instance.share(
          ShareParams(
            files: shareFiles,
            text: shareText,
            subject: 'Invite Friends to Sikka Games',
          ),
        );
      } else {
        await SharePlus.instance.share(
          ShareParams(
            text: shareText,
            subject: 'Invite Friends to Sikka Games',
          ),
        );
      }
    } catch (e) {
      debugPrint('Sharing failed: $e');
    }
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.black.withOpacity(0.05)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.search_rounded, color: Colors.black38, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      style: GoogleFonts.outfit(color: const Color(0xFF3C096C)),
                      decoration: InputDecoration(
                        hintText: 'Search by name or username...',
                        hintStyle: GoogleFonts.outfit(color: Colors.black38, fontSize: 13),
                        border: InputBorder.none,
                      ),
                      onChanged: _searchFriends,
                    ),
                  ),
                  if (_searchController.text.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.black38, size: 20),
                      onPressed: () {
                        _searchController.clear();
                        _searchFriends('');
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabs() {
    final int requestCount = _pendingRequests.length;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: _buildTabItem(0, 'All', Icons.people_alt_rounded, null, false)),
          const SizedBox(width: 8),
          Expanded(child: _buildTabItem(1, 'Suggestions', Icons.explore_rounded, null, false)),
          const SizedBox(width: 8),
          Expanded(child: _buildTabItem(2, 'Requests', Icons.person_add_alt_1_rounded, requestCount > 0 ? requestCount : null, false)),
        ],
      ),
    );
  }

  Widget _buildTabItem(int index, String title, IconData icon, int? badgeCount, bool showOnlineDot) {
    final bool isSelected = _selectedTab == index;

    return GestureDetector(
      onTap: () {
        setState(() {
          _selectedTab = index;
        });
        if (index == 1 && _suggestions.isEmpty) {
          _loadSuggestions(isRefresh: true);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF7B2CBF) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: isSelected ? const Color(0xFF7B2CBF) : Colors.black.withOpacity(0.05)),
          boxShadow: isSelected ? [
            BoxShadow(
              color: const Color(0xFF7B2CBF).withOpacity(0.3),
              blurRadius: 8,
              offset: const Offset(0, 4),
            )
          ] : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: isSelected ? Colors.white : Colors.black54, size: 14),
            const SizedBox(width: 4),
            Flexible(
                child: Text(
                  title,
                  style: GoogleFonts.outfit(
                    color: isSelected ? Colors.white : Colors.black54,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (badgeCount != null) ...[
              const SizedBox(width: 4),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(
                  color: Color(0xFFFF4B4B),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  badgeCount > 9 ? '9+' : badgeCount.toString(),
                  style: GoogleFonts.outfit(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                ),
              )
            ],
            if (showOnlineDot) ...[
              const SizedBox(width: 4),
              Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                  color: Color(0xFF10B981),
                  shape: BoxShape.circle,
                ),
              )
            ]
          ],
        ),
      ),
    );
  }

  Widget _buildListHeader(int count) {
    return const SizedBox.shrink();
  }

  Widget _buildDynamicList() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF7B2CBF)));
    }

    if (_isSearching) {
      if (_searchResults.isEmpty) {
        return _buildEmptyState('No matching users found.');
      }
      return ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: _searchResults.length,
        itemBuilder: (context, index) {
          final user = _searchResults[index];
          final isFriend = _friends.any((f) => f['id']?.toString() == user['id']?.toString());
          if (isFriend) {
            final friendObj = _friends.firstWhere((f) => f['id']?.toString() == user['id']?.toString());
            return _buildFriendCard(friendObj);
          } else {
            return _buildUserCard(user, isSearch: true);
          }
        },
      );
    }

    if (_selectedTab == 2) {
      if (_pendingRequests.isEmpty) return _buildEmptyState('No pending requests.');
      return ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: _pendingRequests.length,
        itemBuilder: (context, index) => _buildRequestCard(_pendingRequests[index]),
      );
    }

    if (_selectedTab == 1) {
      if (_suggestions.isEmpty) {
        if (_loadingSuggestions) {
          return const Center(child: CircularProgressIndicator(color: Color(0xFF7B2CBF)));
        }
        return _suggestionsPage > 1 
            ? _buildEmptyState('No more suggestions available.')
            : _buildEmptyState('No suggestions available at the moment.');
      }
      return ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: _suggestions.length + (_hasMoreSuggestions ? 1 : 0),
        itemBuilder: (context, index) {
          if (index < _suggestions.length) {
            return _buildSuggestionCard(_suggestions[index]);
          } else {
            return _buildLoadMoreButton(
              isLoading: _loadingSuggestions,
              onTap: () {
                _suggestionsPage++;
                _loadSuggestions();
              },
            );
          }
        },
      );
    }

    final List<dynamic> displayList = List.from(_friends);

    // Sort by lastMessageTime descending
    displayList.sort((a, b) {
      final tA = a['lastMessageTime'] != null ? DateTime.tryParse(a['lastMessageTime']) : null;
      final tB = b['lastMessageTime'] != null ? DateTime.tryParse(b['lastMessageTime']) : null;
      if (tA == null && tB == null) return 0;
      if (tA == null) return 1;
      if (tB == null) return -1;
      return tB.compareTo(tA);
    });

    if (displayList.isEmpty) return _buildEmptyState('No friends added yet. Use the search box to find users!');

    final visibleFriends = displayList.take(_friendsLimit).toList();
    final bool hasMoreFriends = displayList.length > _friendsLimit;

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: visibleFriends.length + (hasMoreFriends ? 1 : 0),
      itemBuilder: (context, index) {
        if (index < visibleFriends.length) {
          return _buildFriendCard(visibleFriends[index]);
        } else {
          return _buildLoadMoreButton(
            isLoading: false,
            onTap: () {
              setState(() {
                _friendsLimit += 10;
              });
            },
          );
        }
      },
    );
  }

  Widget _buildLoadMoreButton({required VoidCallback onTap, required bool isLoading}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: SizedBox(
          width: 160,
            height: 40,
            child: ElevatedButton(
            onPressed: isLoading ? null : onTap,
            style: ElevatedButton.styleFrom(
              elevation: 0,
              backgroundColor: const Color(0xFFF3E8FF),
              foregroundColor: const Color(0xFF7B2CBF),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: const Color(0xFF7B2CBF).withValues(alpha: 0.15)),
              ),
            ),
            child: isLoading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF7B2CBF),
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.arrow_downward_rounded, size: 16),
                      const SizedBox(width: 6),
                      Text(
                        'Load More',
                        style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildSuggestionCard(dynamic user) {
    final String displayName = _capitalizeName(user['name'] ?? 'Sikka Games User');
    final String userId = user['id']?.toString() ?? '';
    final String username = user['username']?.toString() ?? '';
    final String gender = user['gender']?.toString().toLowerCase() ?? 'male';
    final bool isSent = _sentSuggestionsRequestIds.contains(userId);

    final openProfile = () {
      final target = username.isNotEmpty ? username : userId;
      if (target.isNotEmpty) {
        context.push('/playground/profile', extra: target);
      }
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12, left: 16, right: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
      ),
      child: Row(
        children: [
          // Left: Avatar (Zoom)
          GestureDetector(
            onTap: () => _showZoomedAvatarDialog(displayName, user['avatarUrl'], userId),
            child: Hero(
              tag: 'avatar_$userId',
              child: _buildAvatar(displayName, user['avatarUrl'], false),
            ),
          ),
          const SizedBox(width: 16),

          // Center: Name & Username (Public Profile)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: openProfile,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(
                            color: const Color(0xFF3C096C),
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: gender == 'female'
                              ? const Color(0xFFFFF0F5)
                              : const Color(0xFFE6F0FA),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          gender == 'female' ? '♀ F' : '♂ M',
                          style: GoogleFonts.outfit(
                            color: gender == 'female'
                                ? const Color(0xFFFF1493)
                                : const Color(0xFF1E90FF),
                            fontWeight: FontWeight.bold,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '@$username',
                    style: GoogleFonts.outfit(
                      color: Colors.black45,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),

          // Action Button: Add Friend
          SizedBox(
            height: 38,
            child: ElevatedButton(
              onPressed: isSent
                  ? null
                  : () {
                      _sendRequest(userId);
                      setState(() {
                        _sentSuggestionsRequestIds.add(userId);
                      });
                    },
              style: ElevatedButton.styleFrom(
                elevation: 0,
                backgroundColor: isSent ? Colors.black12 : const Color(0xFF7B2CBF),
                disabledBackgroundColor: Colors.black12,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              child: Text(
                isSent ? 'Pending' : 'Add',
                style: GoogleFonts.outfit(
                  color: isSent ? Colors.black38 : Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showZoomedAvatarDialog(String name, String? avatarUrl, String userId) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Blur effect
                BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 10.0, sigmaY: 10.0),
                  child: Container(color: Colors.transparent),
                ),
                // Center Image
                Center(
                  child: GestureDetector(
                    onTap: () {}, // Prevent closing when tapping the image itself
                    child: Hero(
                      tag: 'avatar_$userId',
                      child: Container(
                        width: MediaQuery.of(context).size.width * 0.7,
                        height: MediaQuery.of(context).size.width * 0.7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 4),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF7B2CBF).withValues(alpha: 0.3),
                              blurRadius: 20,
                              spreadRadius: 5,
                            ),
                          ],
                        ),
                        child: _buildAvatar(name, avatarUrl, false, size: MediaQuery.of(context).size.width * 0.7),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmptyState(String msg) {
    return Center(
      child: Text(
        msg,
        textAlign: TextAlign.center,
        style: GoogleFonts.outfit(color: Colors.black38, fontSize: 13),
      ),
    );
  }

  Widget _buildRequestCard(dynamic req) {
    final String displayName = _capitalizeName(req['name']);
    final String reqId = req['id']?.toString() ?? '';
    final String username = req['username']?.toString() ?? '';

    final openProfile = () {
      final target = username.isNotEmpty ? username : reqId;
      if (target.isNotEmpty) {
        context.push('/playground/profile', extra: target);
      }
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
      ),
      child: Row(
        children: [
          // Left: Avatar (Zoom)
          GestureDetector(
            onTap: () => _showZoomedAvatarDialog(displayName, req['avatarUrl'], reqId),
            child: Hero(
              tag: 'avatar_$reqId',
              child: _buildAvatar(displayName, req['avatarUrl'], false),
            ),
          ),
          const SizedBox(width: 16),

          // Center: Name & Subtitle (Public Profile)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: openProfile,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName,
                    style: GoogleFonts.outfit(color: const Color(0xFF3C096C), fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Sent you a request',
                    style: GoogleFonts.outfit(color: Colors.black38, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),

          // Action Button: Accept
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF7B2CBF),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            ),
            onPressed: () => _acceptRequest(req['friendshipId']),
            child: Text(
              'Accept',
              style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserCard(dynamic user, {required bool isSearch}) {
    final String displayName = _capitalizeName(user['name']);
    final String userId = user['id']?.toString() ?? '';
    final String username = user['username']?.toString() ?? '';

    final openProfile = () {
      final target = username.isNotEmpty ? username : userId;
      if (target.isNotEmpty) {
        context.push('/playground/profile', extra: target);
      }
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE9D5FF), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7B2CBF).withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          // Left: Avatar (Zoom)
          GestureDetector(
            onTap: () => _showZoomedAvatarDialog(displayName, user['avatarUrl'], userId),
            child: Hero(
              tag: 'avatar_$userId',
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF7B2CBF).withValues(alpha: 0.2), width: 2),
                ),
                child: _buildAvatar(displayName, user['avatarUrl'], false),
              ),
            ),
          ),
          const SizedBox(width: 16),

          // Center: Name & Username (Public Profile)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: openProfile,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          displayName,
                          style: GoogleFonts.outfit(color: const Color(0xFF3C096C), fontWeight: FontWeight.w900, fontSize: 16),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (user['gender']?.toString().toLowerCase() == 'female')
                        const Icon(Icons.female_rounded, color: Colors.pinkAccent, size: 16)
                      else if (user['gender']?.toString().toLowerCase() == 'male')
                        const Icon(Icons.male_rounded, color: Colors.blueAccent, size: 16),
                    ],
                  ),
                  if (user['username'] != null && user['username'].toString().isNotEmpty)
                    Text(
                      '@${user['username']}',
                      style: GoogleFonts.outfit(color: const Color(0xFF7B2CBF).withValues(alpha: 0.7), fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                ],
              ),
            ),
          ),
          if (isSearch)
            Container(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF9D4EDD), Color(0xFF7B2CBF)],
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF7B2CBF).withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _sendRequest(user['id']),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.person_add_rounded, color: Colors.white, size: 16),
                        const SizedBox(width: 6),
                        Text(
                          'ADD',
                          style: GoogleFonts.outfit(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFriendCard(dynamic friend) {
    final String friendId = friend['id']?.toString() ?? '';
    final String username = friend['username']?.toString() ?? '';
    final String? clearTimeStr = _chatClearTimes[friendId];
    
    bool isCleared = false;
    if (clearTimeStr != null && friend['lastMessageTime'] != null) {
      final clearTime = DateTime.tryParse(clearTimeStr);
      final lastMsgTime = DateTime.tryParse(friend['lastMessageTime']);
      if (clearTime != null && lastMsgTime != null) {
        if (lastMsgTime.isBefore(clearTime)) {
          isCleared = true;
        }
      }
    }

    final bool isOnline = friend['isOnline'] == true;
    final int unread = isCleared ? 0 : (friend['unreadCount'] ?? 0);
    
    // Parse time
    String timeStr = '';
    if (!isCleared && friend['lastMessageTime'] != null) {
      final lastMsgTimeUtc = DateTime.tryParse(friend['lastMessageTime']);
      if (lastMsgTimeUtc != null) {
        final lastMsgTime = lastMsgTimeUtc.toLocal();
        final int h = lastMsgTime.hour % 12 == 0 ? 12 : lastMsgTime.hour % 12;
        final String ampm = lastMsgTime.hour >= 12 ? 'PM' : 'AM';
        timeStr = '$h:${lastMsgTime.minute.toString().padLeft(2, '0')} $ampm';
      }
    }

    final String lastMessageText = isCleared 
        ? 'Tap to start chatting...' 
        : (friend['lastMessageText'] ?? 'Tap to start chatting...');

    final String displayName = _capitalizeName(friend['name']);

    final openChat = () async {
      GameNotifications.showCoinUpdate(context, 'Connecting to $displayName...');
      final mockMatchResult = {
        'channelName': 'friend-chat-${friend['id']}',
        'agoraToken': 'friend-chat-${friend['id']}',
        'partnerId': friend['id'],
        'partnerName': displayName,
        'partnerGender': friend['gender'] ?? 'male',
        'partnerUsername': friend['username'],
        'partnerAvatar': friend['avatarUrl'],
      };
      await GoRouter.of(context).push('/playground/studio', extra: mockMatchResult);
      // Refresh chats after coming back
      _loadFriendsData(silent: true);
    };

    final openProfile = () {
      final target = username.isNotEmpty ? username : friendId;
      if (target.isNotEmpty) {
        context.push('/playground/profile', extra: target);
      }
    };

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: openChat,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.black.withValues(alpha: 0.03)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            // Left: Avatar (Tap opens Chat)
            GestureDetector(
              onTap: openChat,
              child: Hero(
                tag: 'avatar_$friendId',
                child: _buildAvatar(displayName, friend['avatarUrl'], isOnline),
              ),
            ),
            const SizedBox(width: 16),

            // Center: Name & Subtitle (Tap opens Chat)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: openChat,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                            child: Flexible(
                            child: Text(
                              displayName,
                              style: GoogleFonts.outfit(color: const Color(0xFF1F2937), fontWeight: FontWeight.bold, fontSize: 15),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ),
                        const SizedBox(width: 8),
                        if (isOnline)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3E8FF),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Online',
                              style: GoogleFonts.outfit(color: const Color(0xFF7B2CBF), fontSize: 9, fontWeight: FontWeight.bold),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      lastMessageText,
                      style: GoogleFonts.outfit(
                        color: unread > 0 ? const Color(0xFF1F2937) : Colors.black38,
                        fontSize: 12,
                        fontWeight: unread > 0 ? FontWeight.w600 : FontWeight.normal,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),

            // Right: Message Icon & Time (Tap opens Chat)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: openChat,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (unread > 0)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: Color(0xFF7B2CBF),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '$unread',
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    )
                  else if (timeStr.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8.0),
                      child: Text(
                        timeStr,
                        style: GoogleFonts.outfit(color: const Color(0xFF7B2CBF), fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFAFBFD),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFF3E8FF)),
                    ),
                    child: const Icon(Icons.chat_bubble_outline_rounded, color: Color(0xFF7B2CBF), size: 16),
                  )
                ],
              ),
            )
          ],
        ),
      ),
    );
  }

  Widget _buildAvatar(String name, String? avatarUrl, bool isOnline, {double size = 52}) {
    final initials = _getInitials(name);
    
    final List<Color> pastelColors = [
      const Color(0xFFE9D5FF),
      const Color(0xFFBAE6FD),
      const Color(0xFFFECDD3),
      const Color(0xFFD1FAE5),
      const Color(0xFFFEF08A),
      const Color(0xFFFED7AA),
    ];
    
    final colorIndex = (name.length * 3) % pastelColors.length;
    final bgColor = pastelColors[colorIndex];

    return Stack(
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: bgColor,
            shape: BoxShape.circle,
          ),
          child: ClipOval(
            child: avatarUrl != null && avatarUrl.isNotEmpty
                ? (avatarUrl.startsWith('data:image')
                    ? Image.memory(
                        base64Decode(avatarUrl.split(',').last),
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) => Center(
                          child: Text(
                            initials,
                            style: GoogleFonts.outfit(color: const Color(0xFF1F2937), fontSize: 20, fontWeight: FontWeight.bold),
                          ),
                        ),
                      )
                    : avatarUrl.startsWith('http')
                        ? CachedNetworkImage(
                            imageUrl: avatarUrl,
                            fit: BoxFit.cover,
                            errorWidget: (context, url, error) => Center(
                              child: Text(
                                initials,
                                style: GoogleFonts.outfit(color: const Color(0xFF1F2937), fontSize: 20, fontWeight: FontWeight.bold),
                              ),
                            ),
                          )
                        : Image.asset(
                            avatarUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) => Center(
                              child: Text(
                                initials,
                                style: GoogleFonts.outfit(color: const Color(0xFF1F2937), fontSize: 20, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ))
                : Center(
                    child: Text(
                      initials,
                      style: GoogleFonts.outfit(color: const Color(0xFF1F2937), fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                  ),
          ),
        ),
        if (isOnline)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: const Color(0xFF06D6A0),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
              ),
            ),
          ),
      ],
    );
  }

  String _getInitials(String? name) {
    if (name == null || name.trim().isEmpty) return 'U';
    final clean = name.trim();
    return clean.substring(0, 1).toUpperCase();
  }

  String _capitalizeName(String? name) {
    if (name == null || name.trim().isEmpty) return '';
    return name.trim().split(' ').map((word) {
      if (word.isEmpty) return word;
      return word[0].toUpperCase() + word.substring(1).toLowerCase();
    }).join(' ');
  }


  String _formatSuspensionTime(String? untilStr) {
    if (untilStr == null) return 'N/A';
    try {
      final dt = DateTime.tryParse(untilStr);
      if (dt == null) return untilStr;
      final localDt = dt.toLocal();
      final months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      final h = localDt.hour % 12 == 0 ? 12 : localDt.hour % 12;
      final ampm = localDt.hour >= 12 ? 'PM' : 'AM';
      return '${localDt.day} ${months[localDt.month - 1]} ${localDt.year}, ${h}:${localDt.minute.toString().padLeft(2, '0')} $ampm';
    } catch (_) {
      return untilStr;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isSuspended) {
      return Scaffold(
        backgroundColor: const Color(0xFFFAFBFD),
        appBar: _buildAppBar(),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24.0),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xFFE9D5FF), width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF7B2CBF).withValues(alpha: 0.08),
                    blurRadius: 16,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 70,
                    height: 70,
                    decoration: const BoxDecoration(
                      color: Color(0xFFF3E8FF),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.lock_clock_rounded,
                      color: Color(0xFF7B2CBF),
                      size: 40,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Chat Access Suspended',
                    style: GoogleFonts.outfit(
                      color: const Color(0xFF3C096C),
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Your chat privileges have been temporarily suspended due to multiple reports from other users.',
                    style: GoogleFonts.outfit(
                      color: const Color(0xFF6B7280),
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFAFBFD),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFF3E8FF)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_suspendedReason != null && _suspendedReason!.isNotEmpty) ...[
                          Text(
                            'Reason:',
                            style: GoogleFonts.outfit(
                              color: const Color(0xFF7B2CBF),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            _suspendedReason!,
                            style: GoogleFonts.outfit(
                              color: const Color(0xFF374151),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Text(
                          'Suspension Expires:',
                          style: GoogleFonts.outfit(
                            color: const Color(0xFF7B2CBF),
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          _formatSuspensionTime(_suspendedUntil),
                          style: GoogleFonts.outfit(
                            color: const Color(0xFF374151),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Determine the list size for the header
    int currentCount = 0;
    if (_isSearching) {
      currentCount = _searchResults.length;
    } else if (_selectedTab == 0) {
      currentCount = _friends.length;
    } else if (_selectedTab == 1) {
      currentCount = _suggestions.length;
    } else if (_selectedTab == 2) {
      currentCount = _pendingRequests.length;
    }

    return Scaffold(
      backgroundColor: const Color(0xFFFAFBFD),
      appBar: _buildAppBar(),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_selectedTab == 0 && _friends.isEmpty && !_isSearching) _buildGrowCircleBanner(),
          _buildSearchBar(),
          _buildTabs(),
          _buildListHeader(currentCount),
          Expanded(
            child: _buildDynamicList(),
          ),
        ],
      ),
    );
  }
}

