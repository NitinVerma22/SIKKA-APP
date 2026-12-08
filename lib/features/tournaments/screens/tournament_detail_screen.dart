import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/tournament_models.dart';
import '../providers/tournament_providers.dart';
import '../widgets/tournament_join_dialog.dart';
import '../widgets/prize_distribution_table.dart';

class TournamentDetailScreen extends ConsumerStatefulWidget {
  final String tournamentId;

  const TournamentDetailScreen({
    super.key,
    required this.tournamentId,
  });

  @override
  ConsumerState<TournamentDetailScreen> createState() => _TournamentDetailScreenState();
}

class _TournamentDetailScreenState extends ConsumerState<TournamentDetailScreen> {
  Timer? _countdownTimer;
  bool _isJoinedLocally = false;

  void _handleJoinSuccess(Tournament tournament) {
    if (mounted) {
      setState(() {
        _isJoinedLocally = true;
      });
    }
    ref.read(joinedTournamentIdsProvider.notifier).markJoined(widget.tournamentId);
    ref.read(joinedTournamentIdsProvider.notifier).markJoined(tournament.id);
    ref.invalidate(tournamentDetailProvider(widget.tournamentId));
    ref.invalidate(liveTournamentsProvider);
    ref.invalidate(myTournamentsProvider);
  }

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  void _startCountdown() {
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  String _formatDetailedCountdown(Duration d) {
    if (d.isNegative || d.inSeconds <= 0) return '00:00:00';
    final days = d.inDays;
    final hours = (d.inHours % 24).toString().padLeft(2, '0');
    final minutes = (d.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
    if (days > 0) {
      return '${days}d ${hours}h ${minutes}m ${seconds}s';
    } else {
      return '${hours}h ${minutes}m ${seconds}s';
    }
  }

  String _formatTournamentDate(DateTime dt) {
    final now = DateTime.now();
    final isToday = dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final isTomorrow = dt.year == now.year && dt.month == now.month && dt.day == now.day + 1;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final monthStr = months[dt.month - 1];

    if (isToday) {
      return 'Today, ${dt.day} $monthStr';
    } else if (isTomorrow) {
      return 'Tomorrow, ${dt.day} $monthStr';
    } else {
      return '${dt.day} $monthStr';
    }
  }

  String _formatNumber(num value) {
    final str = value.toInt().toString();
    final reg = RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))');
    return str.replaceAllMapped(reg, (Match m) => '${m[1]},');
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(tournamentDetailProvider(widget.tournamentId));
    final joinedIds = ref.watch(joinedTournamentIdsProvider);
    final isOptimisticallyJoined = _isJoinedLocally ||
        joinedIds.any((id) => id.trim().toLowerCase() == widget.tournamentId.trim().toLowerCase());

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Color(0xFF1E293B), size: 20),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/tournaments');
            }
          },
        ),
        title: Column(
          children: [
            Text(
              'Tournament Arena',
              style: GoogleFonts.outfit(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: const Color(0xFF0F172A),
              ),
            ),
            Text(
              'Compete in games and win exciting rewards!',
              style: GoogleFonts.outfit(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF64748B),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.bar_chart_rounded, color: Color(0xFF5B1FE6), size: 24),
            onPressed: () => context.push('/tournaments/${widget.tournamentId}/leaderboard'),
          ),
        ],
      ),
      body: detailAsync.when(
        skipLoadingOnReload: true,
        data: (tournament) {
          if (tournament == null) {
            return Center(
              child: Text(
                'Tournament not found',
                style: GoogleFonts.outfit(fontSize: 16, color: const Color(0xFF64748B)),
              ),
            );
          }

          final isJoined = tournament.isJoined || isOptimisticallyJoined;

          return RefreshIndicator(
            color: const Color(0xFF5B1FE6),
            onRefresh: () async {
              ref.invalidate(tournamentDetailProvider(widget.tournamentId));
            },
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              physics: const AlwaysScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1. Hero Card (Deep Purple Banner with Prize Pool & Trophy)
                  _buildHeroCard(tournament, isOptimisticallyJoined),
                  const SizedBox(height: 14),

                  // 2. User Status Bar (Green Entered Pill if joined)
                  _buildUserStatusBar(tournament, isJoined),
                  const SizedBox(height: 16),

                  // 3. Prize Distribution Section (Rank #1, #2, #3, #4-#10, #11-#50)
                  _buildPrizeDistributionSection(tournament),
                  const SizedBox(height: 16),

                  // 4. Allowed Arena Games (2-Column Grid)
                  _buildAllowedGamesSection(tournament, isJoined),
                  const SizedBox(height: 16),

                  // 5. Fair Play & Scoring Rules
                  _buildFairPlayRulesCard(tournament),
                  const SizedBox(height: 100), // Padding for sticky bottom navigation bar
                ],
              ),
            ),
          );
        },
        loading: () => const Center(
          child: CircularProgressIndicator(color: Color(0xFF5B1FE6)),
        ),
        error: (err, _) => Center(
          child: Text('Error: $err', style: GoogleFonts.outfit(color: Colors.red)),
        ),
      ),
      bottomNavigationBar: () {
        final tournament = detailAsync.valueOrNull;
        if (tournament == null) return const SizedBox.shrink();
        final isJoined = tournament.isJoined || isOptimisticallyJoined;
        return _buildStickyBottomBar(tournament, isJoined);
      }(),
    );
  }

  Widget _buildStickyBottomBar(Tournament tournament, bool isJoined) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        child: Row(
          children: [
            // View Leaderboard CTA (White with purple border)
            Expanded(
              child: SizedBox(
                height: 50,
                child: OutlinedButton(
                  onPressed: () => context.push('/tournaments/${tournament.id}/leaderboard'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF5B1FE6),
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xFF5B1FE6), width: 1.8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(26),
                    ),
                    padding: EdgeInsets.zero,
                    elevation: 0,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('🏆', style: TextStyle(fontSize: 16)),
                      const SizedBox(width: 8),
                      Text(
                        'Leaderboard',
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                          color: const Color(0xFF5B1FE6),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),

            // Play / Countdown / Join CTA
            Expanded(
              child: () {
                final hasStarted = tournament.hasStarted;
                final hasEnded = tournament.hasEnded;
                final isFull = tournament.maxParticipants != null &&
                    tournament.maxParticipants! > 0 &&
                    tournament.currentParticipants >= tournament.maxParticipants!;

                final countdownText = _formatDetailedCountdown(tournament.timeUntilStart);

                Color gradStart;
                Color gradEnd;
                Color shadowCol;
                IconData btnIcon;
                String btnText;
                VoidCallback? btnAction;

                if (hasEnded) {
                  gradStart = const Color(0xFF64748B);
                  gradEnd = const Color(0xFF475569);
                  shadowCol = const Color(0xFF64748B);
                  btnIcon = Icons.emoji_events_rounded;
                  btnText = 'Tournament Ended 🏆';
                  btnAction = () => context.push('/tournaments/${tournament.id}/leaderboard');
                } else if (tournament.isUpcoming) {
                  // Upcoming: Coming Soon ⏰
                  gradStart = const Color(0xFF94A3B8);
                  gradEnd = const Color(0xFF64748B);
                  shadowCol = const Color(0xFF94A3B8);
                  btnIcon = Icons.alarm_on_rounded;
                  btnText = 'Coming Soon ⏰';
                  btnAction = () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '⏰ This tournament is upcoming. Registration will open once it goes live!',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                        ),
                        backgroundColor: const Color(0xFF5B1FE6),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  };
                } else if (isJoined) {
                  if (!hasStarted) {
                    // Joined but tournament has not started yet
                    gradStart = const Color(0xFF4F46E5);
                    gradEnd = const Color(0xFF7C3AED);
                    shadowCol = const Color(0xFF6366F1);
                    btnIcon = Icons.alarm_on_rounded;
                    btnText = 'Starts in $countdownText';
                    btnAction = () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '⏰ Tournament starts in $countdownText! Game arena unlocks at start time.',
                            style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                          ),
                          backgroundColor: const Color(0xFF5B1FE6),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    };
                  } else {
                    if (tournament.isPaused) {
                      gradStart = const Color(0xFFF59E0B);
                      gradEnd = const Color(0xFFD97706);
                      shadowCol = const Color(0xFFF59E0B);
                      btnIcon = Icons.pause_circle_filled_rounded;
                      btnText = 'Paused (Resumes Tomorrow)';
                      btnAction = () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              '⏸️ ${tournament.pauseMessage.isNotEmpty ? tournament.pauseMessage : "Tournament is paused and will resume tomorrow."} Your joined spot is safe!',
                              style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                            ),
                            backgroundColor: const Color(0xFFD97706),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      };
                    } else {
                      // Joined and tournament is live & started: Play Now 🎮
                      gradStart = const Color(0xFF00C06D);
                      gradEnd = const Color(0xFF00A859);
                      shadowCol = const Color(0xFF00C06D);
                      btnIcon = Icons.play_circle_fill_rounded;
                      btnText = 'Play Now 🎮';
                      btnAction = () => context.push('/tournaments/${tournament.id}/games');
                    }
                  }
                } else {
                  // Not joined yet
                  if (isFull) {
                    gradStart = const Color(0xFF94A3B8);
                    gradEnd = const Color(0xFF64748B);
                    shadowCol = const Color(0xFF94A3B8);
                    btnIcon = Icons.lock_rounded;
                    btnText = 'Arena Full 🔒';
                    btnAction = null;
                  } else {
                    final isFree = tournament.entryFeeCoins == 0;
                    gradStart = isFree ? const Color(0xFF00C06D) : const Color(0xFF5B1FE6);
                    gradEnd = isFree ? const Color(0xFF00A859) : const Color(0xFF8B5CF6);
                    shadowCol = isFree ? const Color(0xFF00C06D) : const Color(0xFF5B1FE6);
                    btnIcon = isFree ? Icons.ondemand_video_rounded : Icons.monetization_on_rounded;
                    btnText = isFree ? 'Join Free 🎬' : 'Join • 🪙 ${tournament.entryFeeCoins}';
                    btnAction = () {
                      TournamentJoinDialog.show(
                        context: context,
                        ref: ref,
                        tournament: tournament,
                        onJoinSuccess: () => _handleJoinSuccess(tournament),
                      );
                    };
                  }
                }

                return Container(
                  height: 50,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [gradStart, gradEnd],
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                    ),
                    borderRadius: BorderRadius.circular(26),
                    boxShadow: [
                      BoxShadow(
                        color: shadowCol.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ElevatedButton(
                    onPressed: btnAction,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(26),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(btnIcon, color: Colors.white, size: 20),
                        const SizedBox(width: 6),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              btnText,
                              style: GoogleFonts.outfit(
                                fontWeight: FontWeight.w900,
                                fontSize: 14.5,
                                color: Colors.white,
                                letterSpacing: 0.3,
                              ),
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }(),
            ),
          ],
        ),
      ),
    );
  }

  // 1. Hero Card (Sleek ~3:1 aspect ratio card with enlarged podium image, clean prize pool, royal sapphire theme)
  Widget _buildHeroCard(Tournament tournament, bool isOptimisticallyJoined) {
    final int cashRupees = tournament.prizePoolRupees > 0 ? tournament.prizePoolRupees : 0;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF0F172A), // Deep Slate
            Color(0xFF1E3A8A), // Royal Blue
            Color(0xFF1D4ED8), // Cobalt
          ],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: const Color(0xFF60A5FA).withValues(alpha: 0.35),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1E3A8A).withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          children: [
            // Background subtle glow circles
            Positioned(
              right: -20,
              top: -20,
              child: Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF3B82F6).withValues(alpha: 0.2),
                ),
              ),
            ),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Left Content (~7 flex)
                  Expanded(
                    flex: 7,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Top Row: Tag & Status Pills + Timer
                        Row(
                          children: [
                            // Tag Pill
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    () {
                                      final rawTag = tournament.tag?.trim() ?? '';
                                      if (rawTag.isEmpty || rawTag.contains(':')) {
                                        return 'MEGA';
                                      }
                                      return rawTag
                                          .replaceAll('⚡', '')
                                          .replaceAll('🔥', '')
                                          .replaceAll('🏆', '')
                                          .trim()
                                          .toUpperCase();
                                    }(),
                                    style: GoogleFonts.outfit(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  const Text('🏆', style: TextStyle(fontSize: 10)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),

                            // Status Pill
                            () {
                              if (tournament.isPaused) {
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text('⏸️', style: TextStyle(fontSize: 9.5)),
                                      const SizedBox(width: 3),
                                      Text(
                                        'PAUSED',
                                        style: GoogleFonts.outfit(
                                          color: const Color(0xFFD97706),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }
                              final hasEnded = tournament.hasEnded;
                              final isLiveNow = (tournament.isLive || tournament.status == TournamentStatus.live) && !tournament.isUpcoming && !hasEnded;
                              final isUpcomingSoon = tournament.isUpcoming;

                              if (isLiveNow) {
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: const BoxDecoration(
                                          color: Color(0xFFE11D48),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'LIVE',
                                        style: GoogleFonts.outfit(
                                          color: const Color(0xFFE11D48),
                                          fontSize: 10,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              } else if (isUpcomingSoon) {
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text('⏰', style: TextStyle(fontSize: 9.5)),
                                      const SizedBox(width: 3),
                                      Text(
                                        'UPCOMING',
                                        style: GoogleFonts.outfit(
                                          color: const Color(0xFF2563EB),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              } else {
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    'ENDED',
                                    style: GoogleFonts.outfit(
                                      color: Colors.white,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                );
                              }
                            }(),

                            const SizedBox(width: 8),

                            // Countdown Timer & Date
                            Expanded(
                              child: Text(
                                !tournament.hasStarted
                                    ? '${_formatTournamentDate(tournament.startTime)} • Starts in ${_formatDetailedCountdown(tournament.timeUntilStart)}'
                                    : (!tournament.hasEnded
                                        ? '${_formatTournamentDate(tournament.endTime)} • Ends in ${_formatDetailedCountdown(tournament.timeUntilEnd)}'
                                        : 'Ended'),
                                style: GoogleFonts.outfit(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white.withValues(alpha: 0.85),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 7),

                        // Tournament Title
                        Text(
                          tournament.title,
                          style: GoogleFonts.outfit(
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            letterSpacing: -0.3,
                            height: 1.15,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),

                        if (tournament.minPointsToWin > 0) ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFFFECACA), width: 1),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('🎯', style: TextStyle(fontSize: 10)),
                                const SizedBox(width: 4),
                                Text(
                                  'Score min. ${_formatNumber(tournament.minPointsToWin)} pts to win rewards',
                                  style: GoogleFonts.outfit(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: const Color(0xFFDC2626), // Eye-catching Red
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        const SizedBox(height: 8),

                        // Total Prize Pool (Clean format like tournament cards, no separate box)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Image.asset(
                                'assets/images/games_hub/coins_stack.png',
                                width: 24,
                                height: 24,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Text('🪙', style: TextStyle(fontSize: 18)),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _formatNumber(tournament.prizePool),
                                style: GoogleFonts.outfit(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  color: const Color(0xFFFDE047),
                                  letterSpacing: -0.4,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Coins',
                                style: GoogleFonts.outfit(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white.withValues(alpha: 0.9),
                                ),
                              ),
                              if (cashRupees > 0) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF22C55E).withValues(alpha: 0.25),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: const Color(0xFF4ADE80), width: 1.0),
                                  ),
                                  child: Text(
                                    '₹${_formatNumber(cashRupees)} EXTRA',
                                    style: GoogleFonts.outfit(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w900,
                                      color: const Color(0xFF4ADE80),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 8),

                  // Right 3D Trophy/Podium Image (Enlarged)
                  Expanded(
                    flex: 4,
                    child: SizedBox(
                      height: 105,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 85,
                            height: 85,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFFFFB800).withValues(alpha: 0.25),
                            ),
                          ),
                          Image.asset(
                            'assets/images/games_hub/levelrewards.png',
                            height: 105,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => Image.asset(
                              'assets/images/water_sort/trophy_gold.png',
                              height: 100,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const Center(
                                child: Text('🏆', style: TextStyle(fontSize: 60)),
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
          ],
        ),
      ),
    );
  }

  // 2. User Status Bar (Green Entered Pill if joined)
  Widget _buildUserStatusBar(Tournament tournament, bool isJoined) {
    if (!isJoined) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: const BoxDecoration(
                color: Color(0xFFEDE9FE),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.sports_esports_rounded, color: Color(0xFF5B1FE6), size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Join Tournament Arena ⚔️',
                    style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.w800, color: const Color(0xFF0F172A)),
                  ),
                  Text(
                    'Compete in games and climb the leaderboard for rewards!',
                    style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.w500, color: const Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final p = tournament.userParticipation;
    final rankText = (p != null && p.rank != null) ? 'Rank #${p.rank}' : 'Rank #1';
    final score = p?.score ?? 0;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFEDFCF2),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF86EFAC), width: 1.2),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: const BoxDecoration(
                  color: Color(0xFF16A34A),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'You are Entered!',
                        style: GoogleFonts.outfit(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          color: const Color(0xFF15803D),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Text('🎉', style: TextStyle(fontSize: 13)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tournament.hasStarted
                        ? 'Current Score: $score Points'
                        : 'Starts in: ${_formatDetailedCountdown(tournament.timeUntilStart)}',
                    style: GoogleFonts.outfit(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF166534),
                    ),
                  ),
                ],
              ),
            ],
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: tournament.hasStarted
                    ? const [Color(0xFF00C06D), Color(0xFF16A34A)]
                    : const [Color(0xFF4F46E5), Color(0xFF7C3AED)],
              ),
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                BoxShadow(
                  color: (tournament.hasStarted ? const Color(0xFF16A34A) : const Color(0xFF6366F1))
                      .withValues(alpha: 0.3),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tournament.hasStarted ? '👑' : '⏳', style: const TextStyle(fontSize: 12)),
                const SizedBox(width: 5),
                Text(
                  tournament.hasStarted ? rankText : 'Ready',
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 3. Prize Distribution Section (Rank #1, #2, #3, #4-#10, #11-#50)
  Widget _buildPrizeDistributionSection(Tournament tournament) {
    return PrizeDistributionTable(tournament: tournament);
  }

  // 4. Allowed Arena Games (2-Column Grid)
  Widget _buildAllowedGamesSection(Tournament tournament, bool isJoined) {
    final gameInfoMap = {
      'treasure_grid': {'title': 'Treasure Grid', 'icon': '💎', 'bg': const Color(0xFFE0F2FE)},
      'emoji_memory': {'title': 'Emoji Memory', 'icon': '😃', 'bg': const Color(0xFFFEF3C7)},
      'math_rush': {'title': 'Math Rush', 'icon': '➕', 'bg': const Color(0xFFDCFCE7)},
      'water_sort': {'title': 'Colour Sort', 'icon': '🧪', 'bg': const Color(0xFFF3E8FF)},
      'bubble_shooter': {'title': 'Bubble Sort', 'icon': '🫧', 'bg': const Color(0xFFE0E7FF)},
      'arrow_escape': {'title': 'Arrow Escape', 'icon': '🏹', 'bg': const Color(0xFFFFEDD5)},
    };

    final games = tournament.allowedGames.isNotEmpty
        ? tournament.allowedGames
        : gameInfoMap.keys.toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFF1F5F9), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFEDE9FE),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Center(
                  child: Icon(Icons.sports_esports_rounded, color: Color(0xFF5B1FE6), size: 20),
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Allowed Arena Games',
                    style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  Text(
                    '${games.length} casual games available to score points',
                    style: GoogleFonts.outfit(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 14),

          // 2-Column Grid
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: games.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 2.7,
            ),
            itemBuilder: (context, index) {
              final gameId = games[index];
              final info = gameInfoMap[gameId] ?? {
                'title': gameId.replaceAll('_', ' ').toUpperCase(),
                'icon': '🎮',
                'bg': const Color(0xFFF1F5F9),
              };

              return InkWell(
                onTap: () {
                  if (isJoined) {
                    if (!tournament.hasStarted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '⏰ Tournament starts in ${_formatDetailedCountdown(tournament.timeUntilStart)}! Game arena will open then.',
                            style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                          ),
                          backgroundColor: const Color(0xFF5B1FE6),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                      return;
                    }
                    context.push('/tournaments/${tournament.id}/games');
                  } else if (tournament.isUpcoming) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '⏰ This tournament is upcoming. Registration will open once it goes live!',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                        ),
                        backgroundColor: const Color(0xFF5B1FE6),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  } else {
                    TournamentJoinDialog.show(
                      context: context,
                      ref: ref,
                      tournament: tournament,
                      onJoinSuccess: () => _handleJoinSuccess(tournament),
                    );
                  }
                },
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFF1F5F9), width: 1.5),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: info['bg'] as Color,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Center(
                          child: Text(
                            info['icon'] as String,
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          info['title'] as String,
                          style: GoogleFonts.outfit(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFF1E293B),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  // 5. Fair Play & Scoring Rules
  Widget _buildFairPlayRulesCard(Tournament tournament) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFF1F5F9), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFEDE9FE),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Center(
                  child: Icon(Icons.shield_rounded, color: Color(0xFF5B1FE6), size: 20),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'Fair Play & Scoring Rules',
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFF0F172A),
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          // Single-column Checkmark List (1 per row)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (tournament.minPointsToWin > 0) ...[
                _buildRuleCheckItem('🎯 Minimum ${_formatNumber(tournament.minPointsToWin)} Points Required to win rewards (even for Rank #1)'),
                const SizedBox(height: 10),
              ],
              _buildRuleCheckItem('1 Coin = 1 Tournament Point'),
              const SizedBox(height: 10),
              _buildRuleCheckItem('Instant score update'),
              const SizedBox(height: 10),
              _buildRuleCheckItem('Prizes credited to wallet directly'),
              const SizedBox(height: 10),
              _buildRuleCheckItem("Daily bonuses don't count towards tournament score"),
              const SizedBox(height: 10),
              _buildRuleCheckItem('In case of tie, player reaching score earlier wins'),
              const SizedBox(height: 10),
              _buildRuleCheckItem('Fair play strictly enforced • Anti-cheat active'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRuleCheckItem(String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.check_circle_rounded, color: Color(0xFF5B1FE6), size: 16),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: GoogleFonts.outfit(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF475569),
              height: 1.3,
            ),
          ),
        ),
      ],
    );
  }
}
