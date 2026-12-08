import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:unity_levelplay_mediation/unity_levelplay_mediation.dart';

class LevelPlayAdService with LevelPlayInitListener {
  LevelPlayAdService._internal();
  static final LevelPlayAdService instance = LevelPlayAdService._internal();

  // Production App Key and Ad Unit ID provided by user
  static const String defaultAppKey = '2952723c5';
  static const String defaultRewardedAdUnitId = 'u77mtvbrvn54y9a4';

  bool _isInitialized = false;
  bool _isInitializing = false;
  Completer<bool>? _initCompleter;
  String? _lastInitError;
  String? _lastLoadError;
  String _currentAppKey = defaultAppKey;
  String _currentAdUnitId = defaultRewardedAdUnitId;

  LevelPlayRewardedAd? _preloadedRewardedAd;
  bool _isLoadingRewarded = false;
  bool _isRewardedReady = false;

  VoidCallback? _onRewardEarnedCallback;
  VoidCallback? _onAdClosedCallback;
  void Function(String error)? _onAdFailedCallback;

  bool get isInitialized => _isInitialized;
  bool get isRewardedReady => _isRewardedReady;
  bool get isLoadingRewarded => _isLoadingRewarded;
  String? get lastInitError => _lastInitError;
  String? get lastLoadError => _lastLoadError;

  /// Initialize LevelPlay Mediation SDK
  Future<void> init({String? appKey, String? userId}) async {
    final keyToUse = (appKey != null && appKey.trim().isNotEmpty) ? appKey.trim() : defaultAppKey;
    _currentAppKey = keyToUse;

    if (_isInitialized) {
      debugPrint('[LevelPlay] Already initialized with key: $_currentAppKey');
      return;
    }

    if (_isInitializing) return;
    _isInitializing = true;
    _lastInitError = null;
    _initCompleter = Completer<bool>();

    try {
      debugPrint('[LevelPlay] Initializing SDK with App Key: $keyToUse');
      final initBuilder = LevelPlayInitRequest.builder(keyToUse);
      if (userId != null && userId.trim().isNotEmpty) {
        initBuilder.withUserId(userId.trim());
      }
      final initRequest = initBuilder.build();

      await LevelPlay.init(
        initRequest: initRequest,
        initListener: this,
      );
    } catch (e) {
      _isInitializing = false;
      _lastInitError = e.toString();
      if (_initCompleter != null && !_initCompleter!.isCompleted) {
        _initCompleter!.complete(false);
      }
      debugPrint('[LevelPlay] Error during LevelPlay.init: $e');
    }
  }

  // --- LevelPlayInitListener Callbacks ---
  @override
  void onInitSuccess(LevelPlayConfiguration configuration) {
    _isInitialized = true;
    _isInitializing = false;
    _lastInitError = null;
    if (_initCompleter != null && !_initCompleter!.isCompleted) {
      _initCompleter!.complete(true);
    }
    debugPrint('[LevelPlay] Initialization SUCCESS. Preloading Rewarded Ad...');
    preloadRewardedAd();
  }

  @override
  void onInitFailed(LevelPlayInitError error) {
    _isInitialized = false;
    _isInitializing = false;
    _lastInitError = '${error.errorCode}: ${error.errorMessage}';
    if (_initCompleter != null && !_initCompleter!.isCompleted) {
      _initCompleter!.complete(false);
    }
    debugPrint('[LevelPlay] Initialization FAILED (${error.errorCode}): ${error.errorMessage}');
  }

  /// Preload a Rewarded Ad so it's ready when user wants to claim a scratch card
  Future<void> preloadRewardedAd({String? adUnitId}) async {
    if (!_isInitialized) {
      debugPrint('[LevelPlay] Cannot preload ad: SDK not initialized yet.');
      return;
    }

    final id = (adUnitId != null && adUnitId.trim().isNotEmpty)
        ? adUnitId.trim()
        : _currentAdUnitId;
    _currentAdUnitId = id;

    if (_isLoadingRewarded || _isRewardedReady) return;
    _isLoadingRewarded = true;

    try {
      debugPrint('[LevelPlay] Loading Rewarded Ad for AdUnit: $id');
      final ad = LevelPlayRewardedAd(adUnitId: id);

      ad.setListener(_InternalRewardedListener(
        onLoaded: (info) {
          _isLoadingRewarded = false;
          _isRewardedReady = true;
          _preloadedRewardedAd = ad;
          debugPrint('[LevelPlay] Rewarded Ad LOADED successfully (ID: ${ad.adId})');
        },
        onLoadFailed: (error) {
          _isLoadingRewarded = false;
          _isRewardedReady = false;
          _lastLoadError = 'LevelPlay Error (${error.errorCode}): ${error.errorMessage}';
          debugPrint('[LevelPlay] Rewarded Ad FAILED to load (${error.errorCode}): ${error.errorMessage}');
        },
        onDisplayed: (info) {
          debugPrint('[LevelPlay] Rewarded Ad DISPLAYED');
        },
        onDisplayFailed: (error, info) {
          _isRewardedReady = false;
          _isLoadingRewarded = false;
          debugPrint('[LevelPlay] Rewarded Ad DISPLAY FAILED (${error.errorCode}): ${error.errorMessage}');
          _onAdFailedCallback?.call(error.errorMessage);
          _clearCallbacks();
          preloadRewardedAd();
        },
        onClosed: (info) {
          _isRewardedReady = false;
          _isLoadingRewarded = false;
          debugPrint('[LevelPlay] Rewarded Ad CLOSED');
          _onAdClosedCallback?.call();
          _clearCallbacks();
          // Preload next ad immediately
          preloadRewardedAd();
        },
        onClicked: (info) {
          debugPrint('[LevelPlay] Rewarded Ad CLICKED');
        },
        onRewarded: (reward, info) {
          debugPrint('[LevelPlay] User REWARDED via LevelPlay: ${reward.amount} ${reward.name}');
          _onRewardEarnedCallback?.call();
        },
      ));

      await ad.loadAd();
    } catch (e) {
      _isLoadingRewarded = false;
      _isRewardedReady = false;
      debugPrint('[LevelPlay] Exception while loading rewarded ad: $e');
    }
  }

  /// Shows the preloaded Rewarded Ad or loads on-demand directly from Unity LevelPlay
  Future<(bool, String?)> showRewardedAd({
    required VoidCallback onUserEarnedReward,
    String? adUnitId,
    VoidCallback? onDismissed,
  }) async {
    // 1. If SDK is initializing, wait for it
    if (_isInitializing && _initCompleter != null) {
      debugPrint('[LevelPlay] Waiting for initialization to complete...');
      await _initCompleter!.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => false,
      );
    }

    if (!_isInitialized) {
      return (false, 'LevelPlay SDK not initialized${_lastInitError != null ? " ($_lastInitError)" : ""}.');
    }

    // 2. If ad is currently preloading in background, wait for it up to 10s
    if (_isLoadingRewarded && !_isRewardedReady) {
      debugPrint('[LevelPlay] Ad is currently loading in background, waiting...');
      int waitMs = 0;
      while (_isLoadingRewarded && waitMs < 10000) {
        await Future.delayed(const Duration(milliseconds: 300));
        waitMs += 300;
      }
    }

    // 3. If preloaded ad is ready, display it
    if (_preloadedRewardedAd != null && _isRewardedReady) {
      final ad = _preloadedRewardedAd!;
      _preloadedRewardedAd = null;
      _isRewardedReady = false;

      final completer = Completer<(bool, String?)>();
      bool earned = false;

      _onRewardEarnedCallback = () {
        earned = true;
        onUserEarnedReward();
      };

      _onAdClosedCallback = () {
        onDismissed?.call();
        if (!completer.isCompleted) {
          if (earned) {
            completer.complete((true, null));
          } else {
            completer.complete((false, 'Please watch the full video ad to claim your reward.'));
          }
        }
      };

      _onAdFailedCallback = (errMsg) {
        if (!completer.isCompleted) {
          completer.complete((false, 'LevelPlay display failed: $errMsg'));
        }
      };

      try {
        await ad.showAd();
        return completer.future.timeout(
          const Duration(minutes: 4),
          onTimeout: () {
            if (earned) return (true, null);
            return (false, 'Video ad timed out.');
          },
        );
      } catch (e) {
        _clearCallbacks();
        return (false, 'LevelPlay showAd error: $e');
      }
    }

    // 4. Otherwise, attempt quick on-demand load
    final id = (adUnitId != null && adUnitId.trim().isNotEmpty)
        ? adUnitId.trim()
        : _currentAdUnitId;

    try {
      debugPrint('[LevelPlay] On-demand loading Rewarded Ad for AdUnit: $id');
      final ad = LevelPlayRewardedAd(adUnitId: id);
      final loadCompleter = Completer<(bool, String?)>();
      final completer = Completer<(bool, String?)>();
      bool earned = false;

      _onRewardEarnedCallback = () {
        earned = true;
        onUserEarnedReward();
      };

      _onAdClosedCallback = () {
        onDismissed?.call();
        if (!completer.isCompleted) {
          if (earned) {
            completer.complete((true, null));
          } else {
            completer.complete((false, 'Please watch the full video ad to claim your reward.'));
          }
        }
        preloadRewardedAd();
      };

      _onAdFailedCallback = (errMsg) {
        if (!completer.isCompleted) {
          completer.complete((false, 'LevelPlay display failed: $errMsg'));
        }
      };

      ad.setListener(_InternalRewardedListener(
        onLoaded: (info) {
          debugPrint('[LevelPlay] On-demand ad LOADED successfully!');
          if (!loadCompleter.isCompleted) loadCompleter.complete((true, null));
        },
        onLoadFailed: (error) {
          final msg = 'LevelPlay load failed (${error.errorCode}): ${error.errorMessage}';
          debugPrint('[LevelPlay] $msg');
          _lastLoadError = msg;
          if (!loadCompleter.isCompleted) loadCompleter.complete((false, msg));
        },
        onDisplayed: (_) {},
        onDisplayFailed: (error, _) {
          final msg = 'LevelPlay display failed (${error.errorCode}): ${error.errorMessage}';
          debugPrint('[LevelPlay] $msg');
          if (!completer.isCompleted) completer.complete((false, msg));
        },
        onClosed: (_) {
          _onAdClosedCallback?.call();
        },
        onClicked: (_) {},
        onRewarded: (reward, _) {
          _onRewardEarnedCallback?.call();
        },
      ));

      await ad.loadAd();

      final (loaded, loadErr) = await loadCompleter.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () => (false, 'LevelPlay ad loading timed out (15s).'),
      );

      if (!loaded) {
        _clearCallbacks();
        return (false, loadErr ?? _lastLoadError ?? 'LevelPlay ad unavailable.');
      }

      await ad.showAd();
      return completer.future.timeout(
        const Duration(minutes: 4),
        onTimeout: () {
          if (earned) return (true, null);
          return (false, 'Video ad timed out.');
        },
      );
    } catch (e) {
      _clearCallbacks();
      return (false, 'LevelPlay error: $e');
    }
  }

  void _clearCallbacks() {
    _onRewardEarnedCallback = null;
    _onAdClosedCallback = null;
    _onAdFailedCallback = null;
  }
}

class _InternalRewardedListener implements LevelPlayRewardedAdListener {
  final void Function(LevelPlayAdInfo info)? onLoaded;
  final void Function(LevelPlayAdError error)? onLoadFailed;
  final void Function(LevelPlayAdInfo info)? onDisplayed;
  final void Function(LevelPlayAdError error, LevelPlayAdInfo info)? onDisplayFailed;
  final void Function(LevelPlayAdInfo info)? onClosed;
  final void Function(LevelPlayAdInfo info)? onClicked;
  final void Function(LevelPlayReward reward, LevelPlayAdInfo info)? onRewarded;

  _InternalRewardedListener({
    this.onLoaded,
    this.onLoadFailed,
    this.onDisplayed,
    this.onDisplayFailed,
    this.onClosed,
    this.onClicked,
    this.onRewarded,
  });

  @override
  void onAdLoaded(LevelPlayAdInfo adInfo) => onLoaded?.call(adInfo);

  @override
  void onAdLoadFailed(LevelPlayAdError error) => onLoadFailed?.call(error);

  @override
  void onAdDisplayed(LevelPlayAdInfo adInfo) => onDisplayed?.call(adInfo);

  @override
  void onAdDisplayFailed(LevelPlayAdError error, LevelPlayAdInfo adInfo) => onDisplayFailed?.call(error, adInfo);

  @override
  void onAdClosed(LevelPlayAdInfo adInfo) => onClosed?.call(adInfo);

  @override
  void onAdClicked(LevelPlayAdInfo adInfo) => onClicked?.call(adInfo);

  @override
  void onAdInfoChanged(LevelPlayAdInfo adInfo) {}

  @override
  void onAdRewarded(LevelPlayReward reward, LevelPlayAdInfo adInfo) => onRewarded?.call(reward, adInfo);
}
