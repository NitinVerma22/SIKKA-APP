import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:sikkaplay/core/ads/ad_service.dart';
import 'package:sikkaplay/core/constants/app_colors.dart';
import 'package:sikkaplay/core/navigation/app_navigator.dart';
import 'package:sikkaplay/core/sync/sync_coordinator.dart';
import 'package:sikkaplay/features/profile/controllers/user_controller.dart';
import 'package:sikkaplay/services/levelplay_ad_service.dart';

class ScratchCardItem {
  final int index;
  final int coins;
  bool isClaimed;
  final String? claimedAt;

  ScratchCardItem({
    required this.index,
    required this.coins,
    required this.isClaimed,
    this.claimedAt,
  });

  factory ScratchCardItem.fromJson(Map<String, dynamic> json) {
    return ScratchCardItem(
      index: (json['index'] as num?)?.toInt() ?? 0,
      coins: (json['coins'] as num?)?.toInt() ?? 50,
      isClaimed: json['isClaimed'] == true,
      claimedAt: json['claimedAt']?.toString(),
    );
  }
}

class ScratchWinScreen extends ConsumerStatefulWidget {
  const ScratchWinScreen({super.key});

  @override
  ConsumerState<ScratchWinScreen> createState() => _ScratchWinScreenState();
}

class _ScratchWinScreenState extends ConsumerState<ScratchWinScreen> {
  bool _isLoading = true;
  String? _error;

  // Dynamic Admin-Controlled Config
  bool _isEnabled = true;
  String _heading = 'Scratch All Cards & Win Upto 3000 Coins';
  String _popupButtonText = 'Watch Video to Claim';
  int _minCoins = 50;
  int _maxCoins = 500;
  int _bannerMaxCoins = 3000;
  String _rewardedAdNetwork = 'levelplay'; // 'levelplay' | 'admob' | 'off'
  String _nativeAdNetwork = 'admob'; // 'admob' | 'off'
  int _nativeAdEveryNCards = 4;
  int _scratchThresholdPercent = 70;
  String _admobRewardedId = '';
  String _admobNativeId = '';
  String _levelplayAppKey = LevelPlayAdService.defaultAppKey; // '2952723c5'
  String _levelplayRewardedId = LevelPlayAdService.defaultRewardedAdUnitId; // 'u77mtvbrvn54y9a4'

  // Cooldown & Batch Settings (3-4 scratch cards -> 5 mins cooldown)
  int _cooldownBatchCards = 3;
  int _cooldownMinutes = 5;
  bool _isCooldownActive = false;
  int _cooldownRemainingSeconds = 0;
  Timer? _cooldownTimer;

  // Cached Rewarded Ad for instantaneous playback
  RewardedAd? _preloadedRewardedAd;
  bool _isLoadingRewardedAd = false;

  int _totalClaimedCoinsToday = 0;
  List<ScratchCardItem> _cards = [];

  @override
  void initState() {
    super.initState();
    _loadScratchCards();
    // Preload interstitial ad so switching away from Scratch & Win triggers smoothly
    AdService.instance.loadInterstitialAd();
  }

  void _exitScreenWithInterstitial(VoidCallback onProceed) {
    AppNavigator.runWithScratchExitInterstitial(context, () {
      if (mounted) onProceed();
    });
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _preloadedRewardedAd?.dispose();
    super.dispose();
  }

  void _startCooldownTimer(int seconds) {
    _cooldownTimer?.cancel();
    if (seconds <= 0) {
      if (mounted && _isCooldownActive) {
        setState(() {
          _isCooldownActive = false;
          _cooldownRemainingSeconds = 0;
        });
      }
      return;
    }

    setState(() {
      _isCooldownActive = true;
      _cooldownRemainingSeconds = seconds;
    });

    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownRemainingSeconds <= 1) {
        timer.cancel();
        setState(() {
          _isCooldownActive = false;
          _cooldownRemainingSeconds = 0;
        });
        _loadScratchCards();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.stars_rounded, color: Colors.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '🎉 Cooldown over! Scratch cards are unlocked now.',
                    style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF059669),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        setState(() {
          _cooldownRemainingSeconds--;
        });
      }
    });
  }

  String _formatCooldownTime(int totalSeconds) {
    final m = (totalSeconds ~/ 60).clamp(0, 999);
    final s = (totalSeconds % 60).clamp(0, 59);
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  void _loadSingleRewardedAd({
    required String adUnitId,
    required void Function(RewardedAd ad) onLoaded,
    required void Function(LoadAdError error) onFailed,
  }) {
    RewardedAd.load(
      adUnitId: adUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: onLoaded,
        onAdFailedToLoad: onFailed,
      ),
    );
  }

  void _preloadRewardedAd() {
    if (_rewardedAdNetwork == 'off') return;

    // 1. If LevelPlay is active, preload LevelPlay Rewarded Video
    if (_rewardedAdNetwork == 'levelplay') {
      LevelPlayAdService.instance.preloadRewardedAd(adUnitId: _levelplayRewardedId);
    }

    // 2. Warm up AdService (AdMob) as primary or reliable fallback
    AdService.instance.loadRewardedAd(
      customAdUnitId: _admobRewardedId.isNotEmpty
          ? _admobRewardedId
          : AdService.scratchRewardedAdUnitId,
    );

    if (_isLoadingRewardedAd || _preloadedRewardedAd != null) return;
    _isLoadingRewardedAd = true;

    final primaryId = _admobRewardedId.isNotEmpty
        ? _admobRewardedId
        : AdService.scratchRewardedAdUnitId;

    _loadSingleRewardedAd(
      adUnitId: primaryId,
      onLoaded: (ad) {
        _isLoadingRewardedAd = false;
        _preloadedRewardedAd = ad;
        debugPrint('ScratchWin: Primary Rewarded Ad preloaded successfully.');
      },
      onFailed: (error) {
        debugPrint('ScratchWin: Primary Rewarded Ad failed (${error.code}): ${error.message}. Trying fallback.');
        if (primaryId != AdService.rewardedAdUnitId) {
          _loadSingleRewardedAd(
            adUnitId: AdService.rewardedAdUnitId,
            onLoaded: (fallbackAd) {
              _isLoadingRewardedAd = false;
              _preloadedRewardedAd = fallbackAd;
              debugPrint('ScratchWin: Fallback Rewarded Ad preloaded successfully.');
            },
            onFailed: (fallbackErr) {
              _isLoadingRewardedAd = false;
              debugPrint('ScratchWin: Fallback Rewarded Ad failed (${fallbackErr.code}): ${fallbackErr.message}');
            },
          );
        } else {
          _isLoadingRewardedAd = false;
        }
      },
    );
  }

  Future<void> _loadScratchCards() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final userService = ref.read(userServiceProvider);
      final data = await userService.getScratchCards();

      if (data != null && data['success'] == true) {
        final cfg = (data['config'] as Map<String, dynamic>?) ?? {};
        final rawCards = (data['cards'] as List?) ?? [];

        if (mounted) {
          setState(() {
            _isEnabled = cfg['isEnabled'] ?? true;
            _heading = (cfg['heading'] as String?)?.trim().isNotEmpty == true
                ? cfg['heading'] as String
                : 'Scratch All Cards & Win Upto 3000 Coins';
            _popupButtonText =
                (cfg['popupButtonText'] as String?)?.trim().isNotEmpty == true
                    ? cfg['popupButtonText'] as String
                    : 'Watch Video to Claim';
            _minCoins = (cfg['minCoins'] as num?)?.toInt() ?? 50;
            _maxCoins = (cfg['maxCoins'] as num?)?.toInt() ?? 500;
            _bannerMaxCoins = (cfg['bannerMaxCoins'] as num?)?.toInt() ?? 3000;
            _rewardedAdNetwork =
                (cfg['rewardedAdNetwork'] as String?)?.trim().isNotEmpty == true
                    ? (cfg['rewardedAdNetwork'] as String).trim()
                    : 'levelplay';
            _nativeAdNetwork = (cfg['nativeAdNetwork'] as String?) ?? 'admob';
            _nativeAdEveryNCards =
                ((cfg['nativeAdEveryNCards'] as num?)?.toInt() ?? 4)
                    .clamp(1, 20);
            _scratchThresholdPercent =
                ((cfg['scratchThresholdPercent'] as num?)?.toInt() ?? 70)
                    .clamp(10, 95);
            _admobRewardedId = (cfg['admobRewardedId'] as String?)?.trim().isNotEmpty == true
                ? (cfg['admobRewardedId'] as String).trim()
                : AdService.scratchRewardedAdUnitId;
            _admobNativeId = (cfg['admobNativeId'] as String?)?.trim() ?? '';
            _levelplayAppKey = (cfg['levelplayAppKey'] as String?)?.trim().isNotEmpty == true
                ? (cfg['levelplayAppKey'] as String).trim()
                : LevelPlayAdService.defaultAppKey;
            _levelplayRewardedId = (cfg['levelplayRewardedId'] as String?)?.trim().isNotEmpty == true
                ? (cfg['levelplayRewardedId'] as String).trim()
                : LevelPlayAdService.defaultRewardedAdUnitId;
            _cooldownBatchCards = (cfg['cooldownBatchCards'] as num?)?.toInt() ?? 3;
            _cooldownMinutes = (cfg['cooldownMinutes'] as num?)?.toInt() ?? 5;

            // Initialize Unity LevelPlay SDK
            final currentUserId = ref.read(userProvider).userData?['id']?.toString();
            LevelPlayAdService.instance.init(
              appKey: _levelplayAppKey,
              userId: currentUserId,
            );

            _totalClaimedCoinsToday =
                (data['totalClaimedCoinsToday'] as num?)?.toInt() ?? 0;
            final loadedCards = rawCards
                .map((e) => ScratchCardItem.fromJson(Map<String, dynamic>.from(e)))
                .toList();
            // On screen load/re-entry: keep unscratched cards at the top, claimed cards at the bottom
            loadedCards.sort((a, b) {
              if (a.isClaimed != b.isClaimed) {
                return a.isClaimed ? 1 : -1;
              }
              return a.index.compareTo(b.index);
            });
            _cards = loadedCards;
            _isLoading = false;
          });

          // Check Cooldown status from server
          final cooldown = (data['cooldown'] as Map<String, dynamic>?) ?? {};
          final bool isCdActive = cooldown['isActive'] == true;
          final int cdSec = (cooldown['remainingSeconds'] as num?)?.toInt() ?? 0;
          if (isCdActive && cdSec > 0) {
            _startCooldownTimer(cdSec);
          } else {
            _cooldownTimer?.cancel();
            if (mounted) {
              setState(() {
                _isCooldownActive = false;
                _cooldownRemainingSeconds = 0;
              });
            }
          }

          _preloadRewardedAd();
        }
      } else {
        if (mounted) {
          setState(() {
            _error = 'Could not load Scratch & Win cards. Please try again.';
            _isLoading = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Connection error: $e';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _openScratchPopup(ScratchCardItem card) async {
    if (_isCooldownActive) {
      _showEngagingCooldownDialog();
      return;
    }

    if (card.isClaimed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Card #${card.index + 1} already claimed (+${card.coins} Coins)!'),
          backgroundColor: const Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    HapticFeedback.lightImpact();

    final claimedCoins = await showDialog<int>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => _ScratchCardPopupDialog(
        card: card,
        buttonText: _popupButtonText,
        scratchThresholdPercent: _scratchThresholdPercent,
        rewardedAdNetwork: _rewardedAdNetwork,
        onUnlockAdRequested: _playUnlockRewardedAd,
        onClaimAfterScratch: () => _claimScratchedCard(card),
      ),
    );

    if (claimedCoins != null && claimedCoins > 0 && mounted) {
      setState(() {
        card.isClaimed = true;
        _totalClaimedCoinsToday += claimedCoins;
      });
      ref.read(syncCoordinatorProvider).triggerSync([
        SyncEvent.balanceChanged,
        SyncEvent.tasksUpdated,
      ]);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.monetization_on_rounded, color: Colors.amber),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '+$claimedCoins Coins credited to your wallet!',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF059669),
          behavior: SnackBarBehavior.floating,
        ),
      );

      _preloadRewardedAd();
    }
  }

  void _showEngagingCooldownDialog({bool isJustTriggered = false}) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) => _EngagingCooldownDialog(
        initialSeconds: _cooldownRemainingSeconds > 0
            ? _cooldownRemainingSeconds
            : (_cooldownMinutes * 60),
        cooldownMinutes: _cooldownMinutes,
        cooldownBatchCards: _cooldownBatchCards,
        isJustTriggered: isJustTriggered,
        onPlayGames: () => _exitScreenWithInterstitial(() => context.push('/games')),
      ),
    );
  }

  /// Plays Google AdMob Rewarded Ad (using preloaded ad, AdService, or fresh on-demand load with fallback) and returns (success, errorMessage).
  Future<(bool, String?)> _playAdMobRewardedAd() async {
    final completer = Completer<(bool, String?)>();
    bool rewardEarned = false;
    DateTime? adShowTime;

    void setupAndShowAd(RewardedAd ad) {
      adShowTime = DateTime.now();

      ad.fullScreenContentCallback = FullScreenContentCallback(
        onAdDismissedFullScreenContent: (adToDismiss) {
          adToDismiss.dispose();
          _preloadedRewardedAd = null;

          final watchedSeconds = adShowTime != null
              ? DateTime.now().difference(adShowTime!).inSeconds
              : 0;

          // Preload next ad immediately in the background
          _preloadRewardedAd();

          if (!completer.isCompleted) {
            // If reward was registered OR user watched video for at least 8 seconds
            if (rewardEarned || watchedSeconds >= 8) {
              completer.complete((true, null));
            } else {
              completer.complete((
                false,
                'Please watch the full video ad to claim your coins!',
              ));
            }
          }
        },
        onAdFailedToShowFullScreenContent: (adToDismiss, error) {
          adToDismiss.dispose();
          _preloadedRewardedAd = null;
          _preloadRewardedAd();

          if (!completer.isCompleted) {
            completer.complete(
              (false, 'Ad failed to display: ${error.message}'),
            );
          }
        },
      );

      ad.show(
        onUserEarnedReward: (_, __) {
          rewardEarned = true;
        },
      ).catchError((e) {
        debugPrint('ScratchWin: Ad show failed: $e');
        ad.dispose();
        _preloadedRewardedAd = null;
        if (!completer.isCompleted) {
          completer.complete((false, 'Ad failed to display: $e'));
        }
      });
    }

    // 1. If ad is already preloaded on this screen, show it immediately!
    if (_preloadedRewardedAd != null) {
      final ad = _preloadedRewardedAd!;
      _preloadedRewardedAd = null;
      setupAndShowAd(ad);

      // Give user up to 4 minutes to watch and dismiss without prematurely timing out
      return completer.future.timeout(
        const Duration(minutes: 4),
        onTimeout: () {
          if (rewardEarned) return (true, null);
          return (false, 'Video ad timed out. Please try again.');
        },
      );
    }

    // 2. Also check if AdService instance has a loaded rewarded ad
    if (AdService.instance.isRewardedAdLoaded()) {
      final userId = ref.read(userProvider).userData?['id']?.toString() ??
          'scratch_user';
      final showTime = DateTime.now();

      final shown = await AdService.instance.showRewardedAd(
        context: context,
        userId: userId,
        customAdUnitId: _admobRewardedId.isNotEmpty
            ? _admobRewardedId
            : AdService.scratchRewardedAdUnitId,
        onUserEarnedReward: (_) {
          rewardEarned = true;
        },
        onAdDismissed: () {
          final watchedSeconds =
              DateTime.now().difference(showTime).inSeconds;
          _preloadRewardedAd();

          if (!completer.isCompleted) {
            if (rewardEarned || watchedSeconds >= 8) {
              completer.complete((true, null));
            } else {
              completer.complete((
                false,
                'Please watch the full video ad to claim your coins!',
              ));
            }
          }
        },
      );

      if (shown) {
        return completer.future.timeout(
          const Duration(minutes: 4),
          onTimeout: () {
            if (rewardEarned) return (true, null);
            return (false, 'Video ad timed out. Please try again.');
          },
        );
      }
    }

    // 3. Otherwise, load fresh on-demand with primary unit (and fallback unit if needed)
    final primaryId = _admobRewardedId.isNotEmpty
        ? _admobRewardedId
        : AdService.scratchRewardedAdUnitId;

    bool loadTimedOut = false;
    final loadTimer = Timer(const Duration(seconds: 15), () {
      loadTimedOut = true;
      if (!completer.isCompleted) {
        completer.complete((
          false,
          'Ad loading is taking longer than usual. Please tap again to retry.',
        ));
      }
    });

    _loadSingleRewardedAd(
      adUnitId: primaryId,
      onLoaded: (ad) {
        loadTimer.cancel();
        if (loadTimedOut) {
          ad.dispose();
          return;
        }
        setupAndShowAd(ad);
      },
      onFailed: (primaryError) {
        debugPrint('ScratchWin: On-demand load failed (${primaryError.code}): ${primaryError.message}. Trying fallback.');
        if (primaryId != AdService.rewardedAdUnitId) {
          _loadSingleRewardedAd(
            adUnitId: AdService.rewardedAdUnitId,
            onLoaded: (fallbackAd) {
              loadTimer.cancel();
              if (loadTimedOut) {
                fallbackAd.dispose();
                return;
              }
              setupAndShowAd(fallbackAd);
            },
            onFailed: (fallbackError) {
              loadTimer.cancel();
              if (!completer.isCompleted && !loadTimedOut) {
                completer.complete((
                  false,
                  'Ad unavailable (${primaryError.code}): ${primaryError.message}',
                ));
              }
            },
          );
        } else {
          loadTimer.cancel();
          if (!completer.isCompleted && !loadTimedOut) {
            completer.complete((
              false,
              'Ad unavailable (${primaryError.code}): ${primaryError.message}',
            ));
          }
        }
      },
    );

    return completer.future.timeout(
      const Duration(minutes: 4),
      onTimeout: () {
        loadTimer.cancel();
        if (rewardEarned) return (true, null);
        return (false, 'Video ad timed out. Please try again.');
      },
    );
  }

  /// Plays Rewarded Video Ad first so user unlocks the scratch card.
  Future<(bool, String?)> _playUnlockRewardedAd() async {
    bool adSuccess = false;
    String? adError;

    if (_rewardedAdNetwork == 'off') {
      adSuccess = true;
    } else if (_rewardedAdNetwork == 'levelplay') {
      debugPrint('[ScratchWin] Requesting Rewarded Ad (AdUnit: $_levelplayRewardedId)...');
      final (lpOk, lpErr) = await LevelPlayAdService.instance.showRewardedAd(
        adUnitId: _levelplayRewardedId,
        onUserEarnedReward: () {
          adSuccess = true;
        },
      );

      if (lpOk) {
        adSuccess = true;
      } else {
        debugPrint('[ScratchWin] Rewarded Ad Failed: $lpErr');
        adSuccess = false;
        adError = lpErr ?? 'Video ad could not be loaded. Please try again.';
      }
    } else {
      final (ok, err) = await _playAdMobRewardedAd();
      adSuccess = ok;
      adError = err;
    }

    if (!adSuccess) {
      _preloadRewardedAd();
      return (false, adError ?? 'Please watch the complete video to unlock.');
    }

    return (true, null);
  }

  /// Credits coins via backend after user unlocked (watched video) and scratched the card.
  Future<(bool, int, String?)> _claimScratchedCard(ScratchCardItem card) async {
    final userService = ref.read(userServiceProvider);
    final res = await userService.claimScratchCard(card.index);
    if (res['success'] == true) {
      final earned = (res['coinsEarned'] as num?)?.toInt() ?? card.coins;
      // Log impression for analytics with 0 additional coins (reward is already credited above via claimScratchCard)
      if (_rewardedAdNetwork != 'off') {
        unawaited(userService.recordAdImpression(
          'rewarded_scratch',
          _rewardedAdNetwork == 'levelplay' ? 'levelplay' : 'admob',
          coinsAwarded: 0,
        ));
      }

      final cd = res['cooldown'] as Map<String, dynamic>?;
      if (cd != null && cd['isActive'] == true) {
        final cdSec = (cd['remainingSeconds'] as num?)?.toInt() ?? (_cooldownMinutes * 60);
        _startCooldownTimer(cdSec);
        Future.delayed(const Duration(milliseconds: 450), () {
          if (mounted) _showEngagingCooldownDialog(isJustTriggered: true);
        });
      }

      return (true, earned, null);
    }

    if (res['isCooldown'] == true) {
      final cdSec = (res['remainingSeconds'] as num?)?.toInt() ?? (_cooldownMinutes * 60);
      _startCooldownTimer(cdSec);
      return (false, 0, 'Cooldown active: Please wait ${_formatCooldownTime(cdSec)}');
    }

    return (
      false,
      0,
      res['error']?.toString() ?? 'Failed to claim reward. Please try again.'
    );
  }

  int get _claimedCount => _cards.where((c) => c.isClaimed).length;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _exitScreenWithInterstitial(() => AppNavigator.safePop(context));
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: const Color(0xFF3B0764),
          foregroundColor: Colors.white,
          iconTheme: const IconThemeData(color: Colors.white),
          actionsIconTheme: const IconThemeData(color: Colors.white),
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            onPressed: () => _exitScreenWithInterstitial(
              () => AppNavigator.safePop(context),
            ),
          ),
          title: Text(
            'Scratch & Win',
            style: GoogleFonts.outfit(
              fontWeight: FontWeight.w900,
              fontSize: 20,
              color: Colors.white,
            ),
          ),
          actions: [
            IconButton(
              onPressed: _loadScratchCards,
              icon: const Icon(Icons.refresh_rounded, color: Colors.white),
              tooltip: 'Refresh Cards',
            ),
          ],
        ),
        body: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: Color(0xFF7C3AED)),
              )
            : _error != null
                ? _buildErrorState()
                : !_isEnabled
                    ? _buildPausedState()
                    : RefreshIndicator(
                        onRefresh: _loadScratchCards,
                        color: const Color(0xFF7C3AED),
                        child: SingleChildScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildTopHeroBanner(),
                              if (_isCooldownActive) ...[
                                const SizedBox(height: 16),
                                _buildCooldownEngagingBanner(),
                              ],
                              const SizedBox(height: 18),
                              ..._buildCardChunksWithNativeAds(),
                            ],
                          ),
                        ),
                      ),
      ),
    );
  }

  Widget _buildTopHeroBanner() {
    final total = _cards.isEmpty ? 1 : _cards.length;
    final progress = (_claimedCount / total).clamp(0.0, 1.0);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF4C1D95), Color(0xFF7C3AED), Color(0xFF9333EA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7C3AED).withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFFBBF24),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.auto_awesome_rounded,
                        size: 13, color: Color(0xFF451A03)),
                    const SizedBox(width: 4),
                    Text(
                      '$_minCoins - $_maxCoins COINS / SCRATCH',
                      style: GoogleFonts.outfit(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: const Color(0xFF451A03),
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'UPTO $_bannerMaxCoins COINS',
                  style: GoogleFonts.outfit(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFFFDE68A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _heading,
            style: GoogleFonts.outfit(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              height: 1.18,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Tap any card, watch a short video to unlock & scratch $_scratchThresholdPercent% to win coins!',
            style: GoogleFonts.outfit(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Progress: $_claimedCount / ${_cards.length} Cards',
                        style: GoogleFonts.outfit(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.monetization_on_rounded,
                            size: 16, color: Color(0xFFFBBF24)),
                        const SizedBox(width: 4),
                        Text(
                          'Earned: $_totalClaimedCoinsToday',
                          style: GoogleFonts.outfit(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFFFDE68A),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                    backgroundColor: Colors.white.withValues(alpha: 0.18),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFFFBBF24),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Groups cards into chunks of [_nativeAdEveryNCards] (default 4) and inserts dynamic Native Ad after each chunk.
  List<Widget> _buildCardChunksWithNativeAds() {
    final List<Widget> widgets = [];
    final step = _nativeAdEveryNCards.clamp(1, 20);

    for (int start = 0; start < _cards.length; start += step) {
      final end = math.min(start + step, _cards.length);
      final chunk = _cards.sublist(start, end);

      widgets.add(
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: chunk.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: 0.92,
          ),
          itemBuilder: (context, idx) => _buildScratchGridCard(chunk[idx]),
        ),
      );

      // Insert Dynamic Native Ad after every N cards (default 4) unless turned off
      if (_nativeAdNetwork != 'off' && chunk.length == step) {
        widgets.add(const SizedBox(height: 16));
        widgets.add(
          _ScratchWinAdMobNativeAd(
            key: ValueKey('scratch_admob_native_${start ~/ step}'),
            admobUnitId:
                _admobNativeId.isNotEmpty ? _admobNativeId : AdService.nativeAdUnitId,
          ),
        );
        widgets.add(const SizedBox(height: 16));
      } else {
        widgets.add(const SizedBox(height: 14));
      }
    }

    return widgets;
  }

  Widget _buildCooldownEngagingBanner() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF2E1065), Color(0xFF4C1D95), Color(0xFF3B0764)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFFF59E0B),
          width: 1.8,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFF59E0B).withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.hourglass_top_rounded, size: 13, color: Color(0xFF451A03)),
                    const SizedBox(width: 4),
                    Text(
                      'COOLDOWN: ${_formatCooldownTime(_cooldownRemainingSeconds)}',
                      style: GoogleFonts.outfit(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: const Color(0xFF451A03),
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '$_cooldownBatchCards Cards = $_cooldownMinutes Min Pause',
                style: GoogleFonts.outfit(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFFFDE68A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Wait kyu karna? Cooldown mein bhi kamao! 💰',
            style: GoogleFonts.outfit(
              fontSize: 16.5,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Play this game and earn 250 coins in 5 minutes only!',
            style: GoogleFonts.outfit(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: const Color(0xFFFDE047),
            ),
          ),
          const SizedBox(height: 14),
          ElevatedButton(
            onPressed: () =>
                _exitScreenWithInterstitial(() => context.push('/games')),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF59E0B),
              foregroundColor: const Color(0xFF1E103C),
              elevation: 4,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.sports_esports_rounded, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Play Game & Earn 250 Coins ➔',
                  style: GoogleFonts.outfit(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScratchGridCard(ScratchCardItem card) {
    final isClaimed = card.isClaimed;
    final isLockedByCooldown = !isClaimed && _isCooldownActive;

    return GestureDetector(
      onTap: () => _openScratchPopup(card),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        decoration: BoxDecoration(
          gradient: isClaimed
              ? const LinearGradient(
                  colors: [Color(0xFF065F46), Color(0xFF10B981)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : isLockedByCooldown
                  ? const LinearGradient(
                      colors: [Color(0xFF241438), Color(0xFF381A54), Color(0xFF1B0B2E)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : const LinearGradient(
                      colors: [
                        Color(0xFFFDE047),
                        Color(0xFFF59E0B),
                        Color(0xFFD97706),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isClaimed
                ? const Color(0xFF6EE7B7)
                : isLockedByCooldown
                    ? const Color(0xFFF59E0B).withValues(alpha: 0.7)
                    : const Color(0xFFFEF08A),
            width: 2,
          ),
          boxShadow: [
            BoxShadow(
              color: (isClaimed
                      ? const Color(0xFF10B981)
                      : isLockedByCooldown
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFFD97706))
                  .withValues(alpha: isLockedByCooldown ? 0.2 : 0.28),
              blurRadius: 12,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned(
              right: -18,
              top: -18,
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.14),
                ),
              ),
            ),
            Positioned(
              left: -14,
              bottom: -14,
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.10),
                ),
              ),
            ),
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '#${card.index + 1}',
                  style: GoogleFonts.outfit(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            if (isLockedByCooldown)
              Positioned(
                top: 10,
                right: 10,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.timer_rounded, size: 10, color: Color(0xFF451A03)),
                      const SizedBox(width: 3),
                      Text(
                        _formatCooldownTime(_cooldownRemainingSeconds),
                        style: GoogleFonts.outfit(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w900,
                          color: const Color(0xFF451A03),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: isClaimed
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.check_circle_rounded,
                              color: Colors.white,
                              size: 32,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '+${card.coins} Coins',
                            style: GoogleFonts.outfit(
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              'CLAIMED',
                              style: GoogleFonts.outfit(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                        ],
                      )
                    : isLockedByCooldown
                        ? Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 50,
                                height: 50,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B).withValues(alpha: 0.18),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: const Color(0xFFF59E0B).withValues(alpha: 0.5),
                                    width: 1.5,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.hourglass_top_rounded,
                                  color: Color(0xFFFDE68A),
                                  size: 26,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'COOLDOWN',
                                style: GoogleFonts.outfit(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                  color: const Color(0xFFFDE047),
                                  letterSpacing: 0.6,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  'Play & Earn 250',
                                  style: GoogleFonts.outfit(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w900,
                                    color: const Color(0xFF1E103C),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF451A03)
                                      .withValues(alpha: 0.16),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.55),
                                    width: 1.5,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.card_giftcard_rounded,
                                  color: Color(0xFF451A03),
                                  size: 30,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'SCRATCH ME',
                                style: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                  color: const Color(0xFF451A03),
                                  letterSpacing: 0.5,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF451A03),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Text(
                                  'Win $_minCoins-$_maxCoins',
                                  style: GoogleFonts.outfit(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: const Color(0xFFFDE047),
                                  ),
                                ),
                              ),
                            ],
                          ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 56, color: Colors.redAccent),
            const SizedBox(height: 12),
            Text(
              _error ?? 'Something went wrong',
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _loadScratchCards,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try Again'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF7C3AED),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPausedState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.pause_circle_filled_rounded,
                size: 64, color: Color(0xFFF59E0B)),
            const SizedBox(height: 14),
            Text(
              'Scratch & Win Paused',
              style: GoogleFonts.outfit(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'This offer is temporarily unavailable. Check back shortly!',
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 14,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Google AdMob Native Ad block rendered after every N cards
class _ScratchWinAdMobNativeAd extends StatefulWidget {
  final String admobUnitId;

  const _ScratchWinAdMobNativeAd({
    super.key,
    required this.admobUnitId,
  });

  @override
  State<_ScratchWinAdMobNativeAd> createState() =>
      _ScratchWinAdMobNativeAdState();
}

class _ScratchWinAdMobNativeAdState extends State<_ScratchWinAdMobNativeAd> {
  NativeAd? _adMobNativeAd;
  bool _isAdMobLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadAdMobNative();
  }

  void _loadAdMobNative() {
    _adMobNativeAd?.dispose();
    _adMobNativeAd = NativeAd(
      adUnitId: widget.admobUnitId,
      request: const AdRequest(),
      listener: NativeAdListener(
        onAdLoaded: (ad) {
          if (mounted) {
            setState(() => _isAdMobLoaded = true);
          }
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('ScratchWin AdMob Native failed: $error');
          ad.dispose();
          if (mounted) {
            setState(() => _isAdMobLoaded = false);
          }
        },
      ),
      nativeTemplateStyle: NativeTemplateStyle(
        templateType: TemplateType.medium,
        mainBackgroundColor: const Color(0xFF161330),
        cornerRadius: 16.0,
        callToActionTextStyle: NativeTemplateTextStyle(
          textColor: Colors.black,
          backgroundColor: const Color(0xFFF59E0B),
          style: NativeTemplateFontStyle.bold,
          size: 14.0,
        ),
        primaryTextStyle: NativeTemplateTextStyle(
          textColor: Colors.white,
          backgroundColor: const Color(0xFF161330),
          style: NativeTemplateFontStyle.bold,
          size: 15.0,
        ),
        secondaryTextStyle: NativeTemplateTextStyle(
          textColor: const Color(0xFFC7C4DA),
          backgroundColor: const Color(0xFF161330),
          style: NativeTemplateFontStyle.normal,
          size: 12.0,
        ),
        tertiaryTextStyle: NativeTemplateTextStyle(
          textColor: const Color(0xFFFBBF24),
          backgroundColor: const Color(0xFF161330),
          style: NativeTemplateFontStyle.normal,
          size: 11.0,
        ),
      ),
    )..load();
  }

  @override
  void dispose() {
    _adMobNativeAd?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isAdMobLoaded || _adMobNativeAd == null) {
      return const SizedBox.shrink();
    }
    return Container(
      height: 320,
      decoration: BoxDecoration(
        color: const Color(0xFF161330),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFF7C3AED).withValues(alpha: 0.35),
          width: 1.2,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: AdWidget(ad: _adMobNativeAd!),
    );
  }
}

/// Interactive finger-scratch dialog requiring user to watch a video first to unlock,
/// then scratch [scratchThresholdPercent] (default 70%) coverage to win and claim coins.
class _ScratchCardPopupDialog extends StatefulWidget {
  final ScratchCardItem card;
  final String buttonText;
  final int scratchThresholdPercent;
  final String rewardedAdNetwork;
  final Future<(bool, String?)> Function() onUnlockAdRequested;
  final Future<(bool, int, String?)> Function() onClaimAfterScratch;

  const _ScratchCardPopupDialog({
    required this.card,
    required this.buttonText,
    required this.scratchThresholdPercent,
    required this.rewardedAdNetwork,
    required this.onUnlockAdRequested,
    required this.onClaimAfterScratch,
  });

  @override
  State<_ScratchCardPopupDialog> createState() =>
      _ScratchCardPopupDialogState();
}

class _ScratchCardPopupDialogState extends State<_ScratchCardPopupDialog> {
  final List<Offset?> _scratchPoints = [];
  // Accurate 20x20 coverage grid (400 fine cells)
  static const int _gridDivisions = 20;
  static const double _cardSize = 240.0;
  static const double _brushRadius = 18.0;

  final Set<int> _scratchedCells = {};
  Offset? _lastPoint;
  late bool _isUnlockedByAd;
  bool _isUnlockingAd = false;
  bool _isRevealed = false;
  bool _isClaiming = false;
  int? _claimedCoins;
  String? _statusError;

  @override
  void initState() {
    super.initState();
    _isUnlockedByAd = widget.rewardedAdNetwork == 'off';
  }

  int get _scratchedPercent {
    const totalCells = _gridDivisions * _gridDivisions;
    return ((_scratchedCells.length / totalCells) * 100).round().clamp(0, 100);
  }

  String get _unlockButtonLabel {
    final trimmed = widget.buttonText.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'watch video to claim') {
      return 'Watch Video to Unlock';
    }
    return trimmed;
  }

  void _markCircleAt(Offset center) {
    const cellSize = _cardSize / _gridDivisions;
    const radiusSq = _brushRadius * _brushRadius;

    final minX = ((center.dx - _brushRadius) / cellSize)
        .floor()
        .clamp(0, _gridDivisions - 1);
    final maxX = ((center.dx + _brushRadius) / cellSize)
        .ceil()
        .clamp(0, _gridDivisions - 1);
    final minY = ((center.dy - _brushRadius) / cellSize)
        .floor()
        .clamp(0, _gridDivisions - 1);
    final maxY = ((center.dy + _brushRadius) / cellSize)
        .ceil()
        .clamp(0, _gridDivisions - 1);

    for (int gx = minX; gx <= maxX; gx++) {
      final cellCenterX = (gx + 0.5) * cellSize;
      final dx = cellCenterX - center.dx;
      for (int gy = minY; gy <= maxY; gy++) {
        final cellCenterY = (gy + 0.5) * cellSize;
        final dy = cellCenterY - center.dy;
        if (dx * dx + dy * dy <= radiusSq) {
          _scratchedCells.add(gy * _gridDivisions + gx);
        }
      }
    }
  }

  void _recordScratch(Offset localPos, {required bool isStart}) {
    if (!_isUnlockedByAd || _isRevealed) return;
    final clamped = Offset(
      localPos.dx.clamp(0.0, _cardSize),
      localPos.dy.clamp(0.0, _cardSize),
    );

    bool shouldReveal = false;
    setState(() {
      _scratchPoints.add(clamped);

      if (isStart || _lastPoint == null) {
        _markCircleAt(clamped);
      } else {
        // Interpolate along fast finger drag so coverage stays smooth & accurate
        final delta = clamped - _lastPoint!;
        final dist = delta.distance;
        final steps = math.max(1, (dist / (_brushRadius * 0.5)).ceil());
        for (int s = 1; s <= steps; s++) {
          final t = s / steps;
          _markCircleAt(Offset(
            _lastPoint!.dx + delta.dx * t,
            _lastPoint!.dy + delta.dy * t,
          ));
        }
      }
      _lastPoint = clamped;

      if (_scratchedPercent >= widget.scratchThresholdPercent) {
        shouldReveal = true;
      }
    });

    if (shouldReveal) {
      _revealAndClaimCard();
    }
  }

  void _revealAndClaimCard() {
    if (_isRevealed) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _isRevealed = true;
    });
    _claimAfterReveal();
  }

  Future<void> _onUnlockVideoTap() async {
    if (_isUnlockingAd || _isUnlockedByAd) return;
    setState(() {
      _isUnlockingAd = true;
      _statusError = null;
    });

    final (success, errorMsg) = await widget.onUnlockAdRequested();

    if (!mounted) return;
    if (success) {
      HapticFeedback.mediumImpact();
      setState(() {
        _isUnlockingAd = false;
        _isUnlockedByAd = true;
        _statusError = null;
      });
    } else {
      setState(() {
        _isUnlockingAd = false;
        _statusError = errorMsg ?? 'Please watch the complete video to unlock.';
      });
      if (errorMsg != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMsg),
            backgroundColor: Colors.red.shade800,
            duration: const Duration(seconds: 5),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _claimAfterReveal() async {
    if (_isClaiming || _claimedCoins != null) return;
    setState(() {
      _isClaiming = true;
      _statusError = null;
    });

    final (success, coinsEarned, errorMsg) = await widget.onClaimAfterScratch();

    if (!mounted) return;
    if (success) {
      HapticFeedback.heavyImpact();
      setState(() {
        _isClaiming = false;
        _claimedCoins = coinsEarned;
        _statusError = null;
      });
    } else {
      setState(() {
        _isClaiming = false;
        _statusError = errorMsg ?? 'Could not credit coins. Tap Retry.';
      });
    }
  }

  void _closeDialog() {
    if (_isUnlockingAd || _isClaiming) return;
    Navigator.of(context).pop(_claimedCoins);
  }

  @override
  Widget build(BuildContext context) {
    final targetPct = widget.scratchThresholdPercent;
    final currentPct = _isRevealed ? 100 : _scratchedPercent;
    final progressRatio = (currentPct / targetPct).clamp(0.0, 1.0);
    final isBusy = _isUnlockingAd || _isClaiming;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        // Ensure parent always receives _claimedCoins on system back or barrier dismiss
        if (!didPop && !isBusy) {
          Navigator.of(context).pop(_claimedCoins);
        }
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 22),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF1E103C), Color(0xFF120A26)],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(
              color: const Color(0xFFFBBF24).withValues(alpha: 0.5),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF7C3AED).withValues(alpha: 0.45),
                blurRadius: 28,
                spreadRadius: 2,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF7C3AED).withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Scratch Card #${widget.card.index + 1}',
                      style: GoogleFonts.outfit(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFFE9D5FF),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: isBusy ? null : _closeDialog,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.close_rounded,
                          size: 18, color: Colors.white70),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                _isRevealed
                    ? '🎉 Congratulations!'
                    : _isUnlockedByAd
                        ? 'Scratch to Reveal Prize'
                        : 'Unlock Scratch Card',
                style: GoogleFonts.outfit(
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _isRevealed
                    ? (_claimedCoins != null
                        ? 'Coins credited to your wallet!'
                        : 'Adding coins to your wallet...')
                    : _isUnlockedByAd
                        ? 'Scratch at least $targetPct% of the golden card below'
                        : 'Watch a short video first to unlock & scratch this card!',
                textAlign: TextAlign.center,
                style: GoogleFonts.outfit(
                  fontSize: 12.5,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 18),

              // Interactive Scratch Surface
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  width: _cardSize,
                  height: _cardSize,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Underlying Prize Layer
                      Container(
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFFFBEB), Color(0xFFFEF3C7)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          border: Border.all(
                            color: const Color(0xFFF59E0B),
                            width: 3,
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [Color(0xFFFDE047), Color(0xFFD97706)],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFD97706)
                                        .withValues(alpha: 0.4),
                                    blurRadius: 16,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.monetization_on_rounded,
                                size: 42,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'YOU WON',
                              style: GoogleFonts.outfit(
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                color: const Color(0xFF92400E),
                                letterSpacing: 1.2,
                              ),
                            ),
                            Text(
                              '${_claimedCoins ?? widget.card.coins}',
                              style: GoogleFonts.outfit(
                                fontSize: 44,
                                fontWeight: FontWeight.w900,
                                color: const Color(0xFF78350F),
                                height: 1.05,
                              ),
                            ),
                            Text(
                              'SIKKA COINS',
                              style: GoogleFonts.outfit(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFFB45309),
                                letterSpacing: 0.8,
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Metallic Scratch-Off Foil Overlay (stays until target% scratched!)
                      if (!_isRevealed)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanStart: _isUnlockedByAd
                              ? (details) => _recordScratch(
                                  details.localPosition,
                                  isStart: true)
                              : null,
                          onPanUpdate: _isUnlockedByAd
                              ? (details) => _recordScratch(
                                  details.localPosition,
                                  isStart: false)
                              : null,
                          onPanEnd: _isUnlockedByAd
                              ? (_) {
                                  _lastPoint = null;
                                  setState(() => _scratchPoints.add(null));
                                }
                              : null,
                          child: CustomPaint(
                            painter: _ScratchFoilPainter(
                              points: _scratchPoints,
                              brushRadius: _brushRadius,
                            ),
                            size: const Size(_cardSize, _cardSize),
                          ),
                        ),

                      // Pre-Ad Lock Overlay: user watches video first before scratching
                      if (!_isUnlockedByAd && !_isRevealed)
                        Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF140B29).withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    colors: [Color(0xFFFDE047), Color(0xFFF59E0B)],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFFF59E0B).withValues(alpha: 0.4),
                                      blurRadius: 16,
                                    ),
                                  ],
                                ),
                                child: const Icon(
                                  Icons.lock_rounded,
                                  size: 32,
                                  color: Color(0xFF1E103C),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'CARD LOCKED',
                                style: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                  color: const Color(0xFFFDE047),
                                  letterSpacing: 1.0,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 20),
                                child: Text(
                                  'Watch a short video below to unlock & scratch',
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.outfit(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white.withValues(alpha: 0.85),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),

              if (_statusError != null) ...[
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.redAccent.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    _statusError!,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFFFCA5A5),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],

              if (!_isUnlockedByAd)
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _isUnlockingAd ? null : _onUnlockVideoTap,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF59E0B),
                      foregroundColor: const Color(0xFF1E103C),
                      disabledBackgroundColor:
                          const Color(0xFFF59E0B).withValues(alpha: 0.5),
                      elevation: 6,
                      shadowColor: const Color(0xFFF59E0B).withValues(alpha: 0.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: _isUnlockingAd
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Color(0xFF1E103C),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'Loading Video...',
                                style: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFF1E103C),
                                ),
                              ),
                            ],
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.play_circle_filled_rounded,
                                  size: 24),
                              const SizedBox(width: 8),
                              Text(
                                _unlockButtonLabel,
                                style: GoogleFonts.outfit(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                  ),
                )
              else if (!_isRevealed)
                Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Scratched: $currentPct%',
                          style: GoogleFonts.outfit(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFFFDE047),
                          ),
                        ),
                        Text(
                          'Target: $targetPct%',
                          style: GoogleFonts.outfit(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white60,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: progressRatio,
                        minHeight: 7,
                        backgroundColor: Colors.white.withValues(alpha: 0.14),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Color(0xFFFBBF24),
                        ),
                      ),
                    ),
                  ],
                )
              else
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _isClaiming
                        ? null
                        : _claimedCoins != null
                            ? _closeDialog
                            : _claimAfterReveal,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _claimedCoins != null
                          ? const Color(0xFF10B981)
                          : const Color(0xFFF59E0B),
                      foregroundColor: _claimedCoins != null
                          ? Colors.white
                          : const Color(0xFF1E103C),
                      disabledBackgroundColor:
                          const Color(0xFFF59E0B).withValues(alpha: 0.5),
                      elevation: 6,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: _isClaiming
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Color(0xFF1E103C),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'Crediting Coins...',
                                style: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFF1E103C),
                                ),
                              ),
                            ],
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                _claimedCoins != null
                                    ? Icons.check_circle_rounded
                                    : Icons.refresh_rounded,
                                size: 22,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _claimedCoins != null
                                    ? 'Collect +$_claimedCoins Coins'
                                    : 'Retry Claim',
                                style: GoogleFonts.outfit(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScratchFoilPainter extends CustomPainter {
  final List<Offset?> points;
  final double brushRadius;

  _ScratchFoilPainter({
    required this.points,
    required this.brushRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.saveLayer(rect, Paint());

    // Shimmering metallic gold foil background
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        colors: [
          Color(0xFFFACC15),
          Color(0xFFEAB308),
          Color(0xFFD97706),
          Color(0xFFF59E0B),
        ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(rect);
    canvas.drawRect(rect, bgPaint);

    // Subtle diagonal foil stripes
    final stripePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..strokeWidth = 14;
    for (double x = -size.height; x < size.width + size.height; x += 36) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x + size.height, size.height),
        stripePaint,
      );
    }

    // Center "SCRATCH HERE" prompt on foil
    final textPainter = TextPainter(
      text: TextSpan(
        text: 'SCRATCH HERE\n✨',
        style: GoogleFonts.outfit(
          fontSize: 22,
          fontWeight: FontWeight.w900,
          color: const Color(0xFF451A03),
          height: 1.3,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width - 24);
    textPainter.paint(
      canvas,
      Offset(
        (size.width - textPainter.width) / 2,
        (size.height - textPainter.height) / 2,
      ),
    );

    // Erase scratched finger strokes
    final erasePaint = Paint()
      ..blendMode = BlendMode.clear
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = brushRadius * 2
      ..style = PaintingStyle.stroke;

    for (int i = 0; i < points.length - 1; i++) {
      final p1 = points[i];
      final p2 = points[i + 1];
      if (p1 != null && p2 != null) {
        canvas.drawLine(p1, p2, erasePaint);
      } else if (p1 != null && p2 == null) {
        canvas.drawCircle(p1, brushRadius, Paint()..blendMode = BlendMode.clear);
      }
    }
    if (points.length == 1 && points.first != null) {
      canvas.drawCircle(
          points.first!, brushRadius, Paint()..blendMode = BlendMode.clear);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ScratchFoilPainter oldDelegate) => true;
}

/// Engaging dialog displayed during cooldown encouraging the user to play games & earn 250 coins in 5 minutes
class _EngagingCooldownDialog extends StatefulWidget {
  final int initialSeconds;
  final int cooldownMinutes;
  final int cooldownBatchCards;
  final bool isJustTriggered;
  final VoidCallback onPlayGames;

  const _EngagingCooldownDialog({
    required this.initialSeconds,
    required this.cooldownMinutes,
    required this.cooldownBatchCards,
    required this.isJustTriggered,
    required this.onPlayGames,
  });

  @override
  State<_EngagingCooldownDialog> createState() => _EngagingCooldownDialogState();
}

class _EngagingCooldownDialogState extends State<_EngagingCooldownDialog> {
  late int _remaining;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _remaining = widget.initialSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_remaining <= 1) {
        t.cancel();
        if (mounted) {
          Navigator.of(context).pop();
        }
      } else {
        setState(() {
          _remaining--;
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _formatTime(int sec) {
    final m = (sec ~/ 60).clamp(0, 999);
    final s = (sec % 60).clamp(0, 59);
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF240D4A), Color(0xFF14072B)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: const Color(0xFFF59E0B),
            width: 2,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
              blurRadius: 30,
              spreadRadius: 2,
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Top close + mini badge
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.bolt_rounded, size: 14, color: Color(0xFFFBBF24)),
                      const SizedBox(width: 4),
                      Text(
                        'QUICK EARN CHALLENGE',
                        style: GoogleFonts.outfit(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFFFDE68A),
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.close_rounded, size: 18, color: Colors.white70),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Big Eye-Catching Pulsing Game Icon
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFF59E0B), Color(0xFFEA580C)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFEA580C).withValues(alpha: 0.45),
                    blurRadius: 20,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: const Icon(
                Icons.sports_esports_rounded,
                size: 42,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 12),

            // Catchy headline matching user sentiment
            Text(
              widget.isJustTriggered
                  ? '${widget.cooldownBatchCards} Cards Ho Gaye! 🎉'
                  : 'Wait Kyu Karna? ⏱️',
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                height: 1.15,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Kuch aur kaam liya jaye!',
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: const Color(0xFFFBBF24),
              ),
            ),
            const SizedBox(height: 14),

            // Live Cooldown Box
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.15),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.hourglass_top_rounded, size: 18, color: Color(0xFFFDE68A)),
                  const SizedBox(width: 8),
                  Text(
                    'Next Scratch Unlocks in: ',
                    style: GoogleFonts.outfit(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                    ),
                  ),
                  Text(
                    _formatTime(_remaining),
                    style: GoogleFonts.outfit(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: const Color(0xFFFDE047),
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Core Engaging Pitch Card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    const Color(0xFF7C3AED).withValues(alpha: 0.25),
                    const Color(0xFF9333EA).withValues(alpha: 0.15),
                  ],
                ),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: const Color(0xFFC084FC).withValues(alpha: 0.4),
                  width: 1.2,
                ),
              ),
              child: Column(
                children: [
                  Text(
                    'Play this game and earn 250 coins in 5 minutes only! ⚡',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Cooldown time waste mat karo. Quick game khelo aur extra coins kamao!',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Colors.white70,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildMiniBenefit(Icons.monetization_on_rounded, '+250 Coins', const Color(0xFFFBBF24)),
                      Container(width: 1, height: 20, color: Colors.white24),
                      _buildMiniBenefit(Icons.timer_rounded, '5 Mins Only', const Color(0xFF67E8F9)),
                      Container(width: 1, height: 20, color: Colors.white24),
                      _buildMiniBenefit(Icons.verified_rounded, 'Instant Credit', const Color(0xFF86EFAC)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // Big CTA Button to /games
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onPlayGames();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF59E0B),
                  foregroundColor: const Color(0xFF1E103C),
                  elevation: 6,
                  shadowColor: const Color(0xFFF59E0B).withValues(alpha: 0.6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.sports_esports_rounded, size: 24),
                    const SizedBox(width: 8),
                    Text(
                      'Play Game & Earn 250 Coins',
                      style: GoogleFonts.outfit(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),

            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                'Wait karo (I will wait here)',
                style: GoogleFonts.outfit(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.white54,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMiniBenefit(IconData icon, String text, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          text,
          style: GoogleFonts.outfit(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
      ],
    );
  }
}
