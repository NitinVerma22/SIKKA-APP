import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sikkaplay/core/constants/app_colors.dart';
import 'package:sikkaplay/core/constants/app_sizes.dart';
import 'package:sikkaplay/features/profile/controllers/user_controller.dart';
import 'package:sikkaplay/features/home/controllers/home_controller.dart';
import 'package:sikkaplay/core/localization/app_translations.dart';
import 'package:sikkaplay/core/localization/translation_provider.dart';
import 'package:sikkaplay/features/playground/services/playground_service.dart';
import 'package:sikkaplay/features/playground/screens/playground_studio_screen.dart';
import 'package:sikkaplay/core/config/app_config.dart';
import 'package:sikkaplay/features/games/shared/utils/game_notifications.dart';
import 'package:socket_io_client/socket_io_client.dart' as IO;
import 'package:sikkaplay/core/auth/auth_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:sikkaplay/core/services/socket_provider.dart';
import 'package:sikkaplay/core/navigation/app_navigator.dart';
import 'package:sikkaplay/features/notifications/providers/notification_provider.dart';

class MainLayout extends ConsumerStatefulWidget {
  final Widget child;

  const MainLayout({
    super.key,
    required this.child,
  });

  @override
  ConsumerState<MainLayout> createState() => _MainLayoutState();
}

class _MainLayoutState extends ConsumerState<MainLayout> with WidgetsBindingObserver {
  DateTime? _lastPressedAt;
  
  IO.Socket? _globalSocket;
  final PlaygroundService _service = PlaygroundService();
  final Map<String, String> _lastMsgTimes = {};
  
  bool _isOffline = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initGlobalSocket();
    unawaited(_consumePendingRoutes());
    unawaited(_preloadFriendsFromDisk());
    
    Connectivity().checkConnectivity().then((results) {
      if (mounted) {
        setState(() => _isOffline = results.contains(ConnectivityResult.none));
      }
    });
    
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> results) {
      final offline = results.contains(ConnectivityResult.none);
      if (mounted && _isOffline != offline) {
        setState(() => _isOffline = offline);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySubscription?.cancel();
    _globalSocket?.disconnect();
    _globalSocket?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_consumePendingRoutes());
    }
  }

  Future<void> _consumePendingRoutes() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // 1. Pending chat route (Highest priority: opens friend's chat immediately)
      final raw = prefs.getString('pending_chat_route');
      if (raw != null && raw.isNotEmpty) {
        await prefs.remove('pending_chat_route');
        if (mounted) {
          try {
            final data = json.decode(raw) as Map<String, dynamic>;
            final channelName = data['channelName']?.toString().trim() ?? '';
            final partnerId = data['partnerId']?.toString().trim() ?? '';
            final partnerName = data['partnerName']?.toString().trim().isNotEmpty == true
                ? data['partnerName'].toString()
                : 'Sikka Games Friend';
            final partnerAvatar = data['senderAvatar']?.toString() ?? data['partnerAvatar']?.toString() ?? '';

            if (partnerId.isNotEmpty) {
              final effectiveChannel = channelName.isNotEmpty ? channelName : 'friend-chat-$partnerId';
              GoRouter.of(context).push('/playground/studio', extra: {
                'channelName': effectiveChannel,
                'agoraToken': effectiveChannel,
                'partnerId': partnerId,
                'partnerName': partnerName,
                'partnerUsername': '',
                'partnerAvatar': partnerAvatar,
              });
              debugPrint('[MainLayout] Consumed pending chat for partner: $partnerId');
            } else {
              GoRouter.of(context).push('/playground/friends');
              debugPrint('[MainLayout] Consumed pending chat portal');
            }
            return;
          } catch (e) {
            debugPrint('[MainLayout] Error parsing pending chat route: $e');
          }
        }
      }

      // 2. Pending tournament route
      final tournamentId = prefs.getString('pending_tournament_route')?.trim();
      if (tournamentId != null && tournamentId.isNotEmpty) {
        await prefs.remove('pending_tournament_route');
        if (mounted) {
          if (tournamentId == 'hub' || tournamentId.isEmpty) {
            GoRouter.of(context).push('/tournaments');
          } else {
            GoRouter.of(context).push('/tournaments/$tournamentId');
          }
          debugPrint('[MainLayout] Consumed pending tournament: $tournamentId');
          return;
        }
      }

      // 3. Pending general route (Wallet, My Network, Games, Scratch, Offers, Home)
      final generalRoute = prefs.getString('pending_general_route')?.trim();
      if (generalRoute != null && generalRoute.isNotEmpty) {
        await prefs.remove('pending_general_route');
        if (mounted) {
          if (generalRoute == '/home') {
            GoRouter.of(context).go('/home');
          } else {
            GoRouter.of(context).push(generalRoute);
          }
          debugPrint('[MainLayout] Consumed pending general route: $generalRoute');
          return;
        }
      }
    } catch (e) {
      debugPrint('[MainLayout] Error consuming pending routes: $e');
    }
  }

  Future<void> _initGlobalSocket() async {
    const storage = FlutterSecureStorage();
    final token = await storage.read(key: 'jwt_token');
    
    // Connect to WebSocket server using the base URL
    final wsUrl = AuthService.baseUrl.replaceAll('/api/auth', '');
    
    _globalSocket = IO.io(wsUrl, IO.OptionBuilder()
      .setTransports(['websocket'])
      .disableAutoConnect()
      .setAuth({'token': token})
      .build());

    // Expose socket via provider
    Future.microtask(() {
      ref.read(globalSocketProvider.notifier).state = _globalSocket;
    });

    _globalSocket?.connect();

    _globalSocket?.onConnect((_) {
      debugPrint('[Socket] Connected globally');
      final myUserId = ref.read(userProvider).userData?['id']?.toString() ?? '';
      if (myUserId.isNotEmpty) {
        debugPrint('[Socket] Joining room on connect: friend-chat-$myUserId');
        _globalSocket!.emit('join_room', 'friend-chat-$myUserId');
      }
      _fetchFriendsAndCheckMessages();
    });

    _globalSocket?.on('friends_update', (_) {
      _fetchFriendsAndCheckMessages();
    });

    _globalSocket?.on('new_message', (data) {
      _handleIncomingMessageSocket(data);
    });
  }

  Future<void> _fetchFriendsAndCheckMessages() async {
    if (!mounted) return;
    
    final res = await _service.getFriendsList();
    if (!mounted) return;

    if (res['success'] == true) {
      final friendsList = res['friends'] as List? ?? [];
      final pendingRequests = res['pendingRequests'] as List? ?? [];

      ref.read(globalFriendsListProvider.notifier).state = friendsList;
      ref.read(globalPendingRequestsProvider.notifier).state = pendingRequests;

      for (final friend in friendsList) {
        final friendId = friend['id']?.toString() ?? '';
        final channelName = friend['channelName'] ?? '';
        final unreadCount = friend['unreadCount'] as int? ?? 0;
        final lastMsgTime = friend['lastMessageTime']?.toString() ?? '';
        final lastMsgText = friend['lastMessageText']?.toString() ?? '';
        final friendName = friend['friendName'] ?? friend['name'] ?? 'Sikka Games Friend';
        
        if (friendId.isEmpty || lastMsgTime.isEmpty || unreadCount == 0) {
          continue;
        }

        final cachedTime = _lastMsgTimes[friendId];
        if (cachedTime != null && cachedTime != lastMsgTime) {
          final activeChannel = PlaygroundStudioScreen.activeChannelName ?? '';
          final activePartner = PlaygroundStudioScreen.activePartnerId ?? '';
          final isCurrentChat = (activeChannel.isNotEmpty && (activeChannel == channelName || activeChannel.contains(friendId))) ||
                                (activePartner.isNotEmpty && activePartner == friendId);
          if (!isCurrentChat) {
            if (lastMsgText == '__CALL_REQUEST__') {
              context.push('/playground/call', extra: {
                'isIncoming': true,
                'matchDetails': {
                  'channelName': channelName,
                  'partnerId': friendId,
                  'partnerName': friendName,
                  'agoraAppId': AppConfig.agoraAppId,
                  'agoraToken': channelName,
                }
              });
            } else {
              GameNotifications.showChatNotification(
                context, friendName, lastMsgText,
                onTap: () {
                  final String effectiveChannel = friendId.isNotEmpty ? 'friend-chat-$friendId' : channelName;
                  context.push('/playground/studio', extra: {
                    'channelName': effectiveChannel,
                    'agoraToken': effectiveChannel,
                    'partnerId': friendId,
                    'partnerName': friendName,
                    'partnerUsername': friend['username'] ?? '',
                    'partnerAvatar': friend['avatarUrl'] ?? '',
                  });
                },
              );
              _showSystemLocalNotification(friendName, lastMsgText, channelName, friendId);
            }
          }
        }
        _lastMsgTimes[friendId] = lastMsgTime;
      }
    }
  }

  void _handleIncomingMessageSocket(dynamic data) {
    try {
      final msg = data as Map<String, dynamic>;
      final senderId = msg['senderId']?.toString() ?? '';
      final channelName = msg['channelName']?.toString() ?? '';
      final text = msg['text']?.toString() ?? '';
      
      final myUserId = ref.read(userProvider).userData?['id']?.toString() ?? '';
      if (senderId == myUserId) return;

      final activeChannel = PlaygroundStudioScreen.activeChannelName ?? '';
      final activePartner = PlaygroundStudioScreen.activePartnerId ?? '';
      final isCurrentChat = (activeChannel.isNotEmpty && (activeChannel == channelName || (channelName.isNotEmpty && activeChannel.contains(channelName)) || (channelName.isNotEmpty && channelName.contains(activeChannel)) || activeChannel.contains(senderId))) ||
                            (activePartner.isNotEmpty && (activePartner == senderId || (channelName.isNotEmpty && channelName.contains(activePartner))));
      if (isCurrentChat) {
        debugPrint('[Socket] Suppressed in-app notification because user is in active chat with $senderId / $channelName');
        return;
      }

      final friends = ref.read(globalFriendsListProvider);
      String friendName = 'Sikka Games Friend';
      final friend = friends.firstWhere(
        (f) => f['id']?.toString() == senderId, 
        orElse: () => null
      );
      if (friend != null) {
        friendName = friend['friendName'] ?? friend['name'] ?? 'Sikka Games Friend';
      }

      if (mounted) {
        if (!text.startsWith('__')) {
          GameNotifications.showChatNotification(
            context,
            friendName,
            text.startsWith('[Reply to:') ? text.split('\n').sublist(1).join('\n') : text,
            onTap: () {
              final String effectiveChannel = senderId.isNotEmpty ? 'friend-chat-$senderId' : channelName;
              context.push('/playground/studio', extra: {
                'channelName': effectiveChannel,
                'agoraToken': effectiveChannel,
                'partnerId': senderId,
                'partnerName': friendName,
              });
            },
          );
          _showSystemLocalNotification(friendName, text, channelName, senderId);
        }
      }
      
      _fetchFriendsAndCheckMessages();
    } catch (e) {
      debugPrint('Error handling incoming message socket: $e');
    }
  }

  Future<void> _showSystemLocalNotification(
      String friendName, String text, String channelName, String friendId) async {
    try {
      final payloadData = json.encode({
        'channelName': channelName,
        'partnerId': friendId,
        'partnerName': friendName,
      });

      const androidDetails = AndroidNotificationDetails(
        'sikkaplay_high_channel_v4',
        'Sikka Games Notifications',
        channelDescription: 'Main notification channel for Sikka Games',
        importance: Importance.max,
        priority: Priority.high,
        color: Color(0xFF7C3AED),
        icon: '@mipmap/ic_launcher',
        playSound: true,
        enableVibration: true,
      );
      const details = NotificationDetails(android: androidDetails);

      final FlutterLocalNotificationsPlugin localPlugin = FlutterLocalNotificationsPlugin();
      await localPlugin.show(
        id: (friendId.isNotEmpty ? friendId.hashCode : (channelName.hashCode ^ text.hashCode)).abs() % 100000,
        title: friendName,
        body: text,
        notificationDetails: details,
        payload: payloadData,
      );
    } catch (e) {
      debugPrint('Error showing system notification inside poll: $e');
    }
  }

  int _getSelectedIndex(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    
    if (location.startsWith('/home')) return 0;
    if (location.startsWith('/playground/friends')) return 3;
    if (location.startsWith('/playground')) return 1;
    if (location.startsWith('/games')) return 2;
    if (location.startsWith('/profile')) return 4;
    return 0;
  }

  Future<void> _preloadFriendsFromDisk() async {
    try {
      if (ref.read(globalFriendsListProvider).isEmpty) {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString('cached_friends_portal_list');
        if (cached != null && cached.isNotEmpty) {
          final list = json.decode(cached);
          if (list is List && list.isNotEmpty && mounted) {
            ref.read(globalFriendsListProvider.notifier).state = list;
          }
        }
      }
    } catch (e) {
      debugPrint('Error preloading friends disk cache: $e');
    }
  }

  void _onItemTapped(int index, WidgetRef ref) async {
    // Asynchronously refresh corresponding tab data silently in background to keep transitions buttery smooth
    if (index == 0) {
      ref.read(homeProvider.notifier).refresh(silent: true);
      ref.read(userProvider.notifier).refresh(silent: true);
    } else if (index == 3) {
      if (ref.read(globalFriendsListProvider).isEmpty) {
        _fetchFriendsAndCheckMessages();
      }
    } else if (index == 4) {
      ref.read(userProvider.notifier).refresh(silent: true);
    }

    if (mounted) _navigateToIndex(index, ref);
  }

  String _routeForIndex(int index) {
    if (index == 0) return '/home';
    if (index == 1) return '/playground';
    if (index == 2) return '/games';
    if (index == 3) return '/playground/friends';
    if (index == 4) return '/profile';
    return '/home';
  }

  void _navigateToIndex(int index, WidgetRef ref) {
    final route = _routeForIndex(index);
    final current = currentLocationOf(context);
    if (current == route) return;
    AppNavigator.go(context, ref, route);
  }

  @override
  Widget build(BuildContext context) {
    final selectedIndex = _getSelectedIndex(context);
    final location = GoRouterState.of(context).matchedLocation;
    final isNavHidden = location.contains('/matchmaking') || 
                        location.contains('/playground/shop') || 
                        location.contains('/playground/studio') ||
                        location.contains('/playground/profile') ||
                        location.contains('/search');
    final isKeyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    final selectedLanguage = ref.watch(languageProvider);
    
    int profileBadgeCount = ref.watch(notificationProvider).unreadCount;
    int chatBadgeCount = ref.watch(globalPendingRequestsProvider).length;
    for (final friend in ref.watch(globalFriendsListProvider)) {
      chatBadgeCount += (friend['unreadCount'] as int? ?? 0);
    }

    ref.listen<UserState>(userProvider, (previous, next) {
      final myUserId = next.userData?['id']?.toString() ?? '';
      if (myUserId.isNotEmpty && _globalSocket != null && _globalSocket!.connected) {
        debugPrint('[Socket] User ID loaded, joining room: friend-chat-$myUserId');
        _globalSocket!.emit('join_room', 'friend-chat-$myUserId');
      }
    });

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        if (AppNavigator.handleSystemBack(context, ref)) {
          return;
        }

        // Only exit when already on Home with an empty back stack (double-tap).
        final now = DateTime.now();
        if (_lastPressedAt == null || now.difference(_lastPressedAt!) > const Duration(seconds: 2)) {
          _lastPressedAt = now;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.tr('press_back_exit', selectedLanguage), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              backgroundColor: Colors.black87,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              duration: const Duration(seconds: 2),
            ),
          );
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        clipBehavior: Clip.none,
        children: [
          // Content Area
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.only(bottom: (isNavHidden || isKeyboardOpen) ? 0.0 : 80.0), // Room for bottom nav bar only when visible and keyboard closed
              child: widget.child,
            ),
          ),
          
          if (_isOffline)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Container(
                  width: double.infinity,
                  color: Colors.redAccent,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: const Text(
                    'No Internet Connection',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),

          // Bottom Navigation Bar
          if (!isNavHidden && !isKeyboardOpen)
            Positioned(
              left: AppSizes.md,
              right: AppSizes.md,
              bottom: AppSizes.md,
              child: Container(
                color: Colors.transparent,
                child: SafeArea(
                  top: false,
                  bottom: true, // Always apply safe area padding at the bottom so buttons stay above the system gesture bar
                  child: Container(
                    height: 64,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppSizes.radiusCircular),
                      border: Border.all(
                        color: AppColors.primary.withValues(alpha: 0.08),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primary.withValues(alpha: 0.1),
                          blurRadius: 20,
                          offset: const Offset(0, 10),
                        ),
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.02),
                          blurRadius: 4,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: AppSizes.sm),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildNavItem(context, ref, 0, Icons.home_rounded, context.tr('home', selectedLanguage), selectedIndex, false),
                        _buildNavItem(context, ref, 1, Icons.people_alt_rounded, selectedLanguage == 'Hindi' ? 'फ़्रेंड्स' : 'Friends', selectedIndex, false),
                        _buildNavItem(context, ref, 2, Icons.monetization_on_rounded, selectedLanguage == 'Hindi' ? 'अर्न' : 'Earn', selectedIndex, false),
                        _buildNavItem(context, ref, 3, Icons.chat_bubble_rounded, selectedLanguage == 'Hindi' ? 'चैट्स' : 'Chats', selectedIndex, false, badgeCount: chatBadgeCount),
                        _buildNavItem(context, ref, 4, Icons.person_rounded, context.tr('profile', selectedLanguage), selectedIndex, false, badgeCount: profileBadgeCount),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ));
  }

  Widget _buildNavItem(
    BuildContext context,
    WidgetRef ref,
    int index,
    IconData icon,
    String label,
    int selectedIndex,
    bool isReels,
    {int badgeCount = 0}
  ) {
    if (index == 2) {
      // Big Center Earn Button
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _onItemTapped(index, ref),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Transform.translate(
                offset: const Offset(0, -18), // moved up
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.15),
                        blurRadius: 15,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Image.asset(
                        'assets/images/games_hub/coins_stack.png', // coins stack image
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) => const Icon(
                          Icons.monetization_on_rounded,
                          color: Color(0xFFE91E63),
                          size: 32,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Removed text below the circle
            ],
          ),
        ),
      );
    }

    final isSelected = index == selectedIndex;
    final color = isSelected 
        ? (isReels ? AppColors.secondary : AppColors.primary)
        : (isReels ? Colors.white60 : AppColors.textSecondary);

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _onItemTapped(index, ref),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSizes.md,
                vertical: 4,
              ),
              decoration: BoxDecoration(
                color: isSelected
                    ? (isReels ? Colors.white.withValues(alpha: 0.15) : AppColors.primary.withValues(alpha: 0.08))
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    icon,
                    color: color,
                    size: 24,
                  ),
                  if (badgeCount > 0)
                    Positioned(
                      top: -4,
                      right: -6,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE91E63), // Pink badge color
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 16,
                          minHeight: 16,
                        ),
                        child: Center(
                          child: Text(
                            badgeCount > 99 ? '99+' : badgeCount.toString(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: AppSizes.getResponsiveFontSize(context, 10),
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
