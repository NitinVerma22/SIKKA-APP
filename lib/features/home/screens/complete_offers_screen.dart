import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:sikkaplay/core/constants/app_colors.dart';
import 'package:sikkaplay/core/config/config_service.dart';
import 'package:sikkaplay/core/localization/translation_provider.dart';
import 'package:sikkaplay/features/profile/controllers/user_controller.dart';
import 'package:sikkaplay/shared/widgets/native_ad_widget.dart';

class CompleteOffersScreen extends ConsumerStatefulWidget {
  const CompleteOffersScreen({super.key});

  @override
  ConsumerState<CompleteOffersScreen> createState() => _CompleteOffersScreenState();
}

class _CompleteOffersScreenState extends ConsumerState<CompleteOffersScreen> {
  void _launchOfferwallUrl(String url) {
    final uri = Uri.parse(url);
    launchUrl(uri, mode: LaunchMode.inAppBrowserView).catchError((e) {
      debugPrint('Error launching offerwall: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not open offerwall: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
      return false;
    });
  }

  void _openCpaLead(String userId) {
    final config = ref.read(appConfigProvider).config;
    if ((config?['isCpaleadEnabled'] ?? false) != true) return;
    final effectiveUserId = userId.isNotEmpty ? userId : 'guest';
    _launchOfferwallUrl('https://www.cdndn.com/wall/f4a8?subid=$effectiveUserId');
  }

  void _openPixyLabs(String userId) {
    final config = ref.read(appConfigProvider).config;
    if ((config?['isPixyLabsEnabled'] ?? true) != true) return;
    final effectiveUserId = userId.isNotEmpty ? userId : 'guest';
    _launchOfferwallUrl('https://offerwall.pixylabs.co?pid=662&uid=$effectiveUserId');
  }

  void _openYoutubeVideo(String videoUrl) {
    final effectiveUrl = videoUrl.trim().isNotEmpty
        ? videoUrl.trim()
        : 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
    final uri = Uri.parse(effectiveUrl);
    launchUrl(uri, mode: LaunchMode.externalApplication).catchError((e) {
      return launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    });
  }

  @override
  Widget build(BuildContext context) {
    final userState = ref.watch(userProvider);
    final configState = ref.watch(appConfigProvider);
    final selectedLanguage = ref.watch(languageProvider);
    final isHindi = selectedLanguage == 'Hindi';

    final userId = userState.userData?['id']?.toString() ??
        userState.userData?['_id']?.toString() ??
        '';
    final balance = (userState.userData?['balance'] as num?)?.toInt() ?? 0;

    final customHeading = (configState.config?['completeOffersHeading'] as String?)?.trim();
    final videoHeading = (customHeading != null && customHeading.isNotEmpty)
        ? customHeading
        : 'Task krne se phle ye video dekh lo aapki earning pakki ho jayegi';

    final videoUrl = (configState.config?['completeOffersYoutubeUrl'] as String?)?.trim() ??
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ';

    final bool isPixyLabsEnabled = configState.config?['isPixyLabsEnabled'] ?? true;
    final bool isCpaleadEnabled = configState.config?['isCpaleadEnabled'] ?? false;

    final List<Widget> offerwallCards = [
      if (isPixyLabsEnabled)
        _buildOfferwallGridCard(
          title: 'PixyLabs',
          subtitle: isHindi
              ? 'नए ट्रेंडिंग गेम्स और टास्क'
              : 'Trending app & game tasks',
          logoPath: 'assets/images/pixylabs_icon.png',
          fallbackIcon: Icons.workspace_premium_rounded,
          accentColor: const Color(0xFF0D9488),
          coinsText: '+20000',
          onTap: () => _openPixyLabs(userId),
        ),
      if (isCpaleadEnabled)
        _buildOfferwallGridCard(
          title: 'CPAlead',
          subtitle: isHindi
              ? 'इंस्टेंट रिवार्ड और ऐप्स ऑफ़र'
              : 'Instant apps & high rewards',
          logoPath: 'assets/images/cpalead_icon.png',
          fallbackIcon: Icons.flash_on_rounded,
          accentColor: const Color(0xFF7C3AED),
          coinsText: '+50000',
          onTap: () => _openCpaLead(userId),
        ),
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded, color: AppColors.textPrimary),
          onPressed: () {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
          },
        ),
        title: Text(
          isHindi ? 'ऑफ़र पूरे करें' : 'Complete Offers',
          style: GoogleFonts.outfit(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w900,
            fontSize: 20,
          ),
        ),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFFFF7ED), Color(0xFFFFEDD5)],
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFFED7AA)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.monetization_on_rounded, color: Color(0xFFF59E0B), size: 16),
                const SizedBox(width: 6),
                Text(
                  '$balance',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.w900,
                    fontSize: 14,
                    color: const Color(0xFF9A3412),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Top Hero Card
            _buildTopHeroCard(isHindi),
            const SizedBox(height: 22),

            // 2. Offerwall Section Title
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Container(
                    width: 4,
                    height: 20,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF7C3AED), Color(0xFF5B21B6)],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    isHindi ? 'प्रीमियम टास्क ऑफ़र' : 'Prime Offerwalls',
                    style: GoogleFonts.outfit(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: const Color(0xFF1E293B),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 3. Offerwall Grid Cards (Controlled dynamically from Admin Settings)
            if (offerwallCards.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.lock_clock_rounded, color: Color(0xFF94A3B8), size: 36),
                    const SizedBox(height: 10),
                    Text(
                      isHindi
                          ? 'अभी कोई ऑफ़रवॉल सक्रिय नहीं है। कृपया बाद में पुनः देखें।'
                          : 'No offerwalls are active right now. Please check back later.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.outfit(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              )
            else if (offerwallCards.length == 1)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: offerwallCards.first),
                  ],
                ),
              )
            else
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: offerwallCards[0]),
                    const SizedBox(width: 12),
                    Expanded(child: offerwallCards[1]),
                  ],
                ),
              ),
            const SizedBox(height: 24),

            // 4. Video Tutorial Section (Heading & Controls)
            _buildVideoSection(videoHeading, videoUrl, isHindi),
            const SizedBox(height: 26),

            // 5. Section Header for Sponsored Recommendation / Native Ad
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Container(
                    width: 4,
                    height: 18,
                    decoration: BoxDecoration(
                      color: const Color(0xFF64748B),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isHindi ? 'स्पॉन्सर्ड रिकमेंडेशन' : 'Sponsored Recommendation',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF64748B),
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // 6. Rectangular Native Ad (Medium Template)
            const NativeAdWidget(isSmallCard: false),
          ],
        ),
      ),
    );
  }

  Widget _buildTopHeroCard(bool isHindi) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF7C3AED), Color(0xFF6D28D9), Color(0xFF4C1D95)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7C3AED).withValues(alpha: 0.35),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.bolt_rounded, size: 14, color: Color(0xFFFDE047)),
                    const SizedBox(width: 4),
                    Text(
                      isHindi ? 'सुपर फास्ट अर्निंग' : 'SUPER FAST EARNING',
                      style: GoogleFonts.outfit(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFF59E0B), Color(0xFFD97706)],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Icon(Icons.stars_rounded, color: Colors.white, size: 12),
                    SizedBox(width: 4),
                    Text(
                      '20,000 COINS',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            isHindi ? '5 मिनट में 20,000 सिक्के जीतें!' : 'Win 20,000 Coins in 5 Minutes',
            style: GoogleFonts.outfit(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            isHindi
                ? 'ट्रेंडिंग ऐप्स इंस्टॉल करें, आसान टास्क पूरे करें और तुरंत अपने खाते में 20,000 तक सिक्के कमाएं।'
                : 'Download trending apps, complete simple milestones & earn thousands of coins directly to your wallet.',
            style: GoogleFonts.outfit(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.92),
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOfferwallGridCard({
    required String title,
    required String subtitle,
    required String logoPath,
    required IconData fallbackIcon,
    required Color accentColor,
    required String coinsText,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.borderLight, width: 1),
      ),
      color: Colors.white,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Image.asset(
                  logoPath,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Icon(
                    fallbackIcon,
                    color: accentColor,
                    size: 24,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: AppColors.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11,
                  height: 1.3,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const Spacer(),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      coinsText,
                      style: const TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(width: 3),
                    const Icon(Icons.monetization_on, size: 12, color: AppColors.yellowGlow),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVideoSection(String heading, String videoUrl, bool isHindi) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section Heading (Requested by user)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.play_circle_fill_rounded, color: Color(0xFFEF4444), size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      heading,
                      style: GoogleFonts.outfit(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w900,
                        color: const Color(0xFF1E293B),
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isHindi
                          ? 'ऑफ़र पूरा करने के सही नियम और ट्रैकिंग स्टेप्स समझें।'
                          : 'Watch this quick guide to make sure 100% of your task coins get credited.',
                      style: GoogleFonts.outfit(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Video Card Preview
          GestureDetector(
            onTap: () => _openYoutubeVideo(videoUrl),
            child: Container(
              width: double.infinity,
              height: 180,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 12,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Background Grid / Accent pattern
                  Positioned.fill(
                    child: Opacity(
                      opacity: 0.15,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          gradient: const RadialGradient(
                            center: Alignment.center,
                            radius: 1.0,
                            colors: [Color(0xFFEF4444), Colors.transparent],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Center Play Button
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFEF4444).withValues(alpha: 0.5),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 38,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.ondemand_video_rounded, color: Colors.white, size: 14),
                            const SizedBox(width: 6),
                            Text(
                              isHindi ? 'वीडियो गाइड देखें' : 'Watch Video Guide (YouTube)',
                              style: GoogleFonts.outfit(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  // Bottom Gradient info badge
                  Positioned(
                    bottom: 10,
                    right: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'STEP-BY-STEP',
                        style: GoogleFonts.outfit(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w900,
                          color: const Color(0xFFFDE047),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Bottom Quick Button
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _openYoutubeVideo(videoUrl),
              icon: const Icon(Icons.play_circle_outline_rounded, color: Color(0xFFEF4444), size: 18),
              label: Text(
                isHindi ? 'यूट्यूब पर वीडियो देखें' : 'Open Video in YouTube',
                style: GoogleFonts.outfit(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFFEF4444),
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFFCA5A5), width: 1.2),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
