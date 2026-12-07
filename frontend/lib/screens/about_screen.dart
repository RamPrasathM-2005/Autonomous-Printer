import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/theme.dart';
import '../models/developer_profile.dart';
import '../widgets/app_scaffold.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) => AppScaffold(
    appBar: AppBar(title: const Text('About Achuppori')),
    body: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 48),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Meet the developers',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ),
              const SizedBox(height: 12),
              const Align(
                alignment: Alignment.centerLeft,
                child: _ProfileLink(
                  label: 'Achuppori website',
                  icon: Icons.north_east_rounded,
                  url: 'https://achuppori.vercel.app/',
                ),
              ),
              const SizedBox(height: 32),
              for (var i = 0; i < achupporiDevelopers.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: _DeveloperRow(
                    developer: achupporiDevelopers[i],
                    photoOnRight: i.isOdd,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _DeveloperRow extends StatelessWidget {
  const _DeveloperRow({required this.developer, required this.photoOnRight});
  final DeveloperProfile developer;
  final bool photoOnRight;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AppTheme.surfaceWhite,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: AppTheme.primaryBorder),
      boxShadow: AppTheme.cardShadow,
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 620;
        final portrait = Padding(
          padding: const EdgeInsets.all(28),
          child: Container(
            key: ValueKey(developer.imageAsset),
            width: 164,
            height: 164,
            decoration: BoxDecoration(
              color: AppTheme.surfaceWhite,
              shape: BoxShape.circle,
              border: Border.all(color: AppTheme.surfaceWhite, width: 3),
              boxShadow: [
                BoxShadow(
                  color: AppTheme.primary.withValues(alpha: 0.12),
                  spreadRadius: 4,
                ),
              ],
            ),
            child: ClipOval(
              child: Transform.scale(
                scale: developer.portraitZoom,
                alignment: Alignment(0, developer.portraitFocusY),
                child: Image.asset(
                  developer.imageAsset,
                  // Preserve the source framing; zoom is tuned per portrait.
                  fit: BoxFit.contain,
                  alignment: Alignment.center,
                  excludeFromSemantics: true,
                  errorBuilder: (_, error, stackTrace) => const ColoredBox(
                    color: AppTheme.primarySurface,
                    child: Icon(Icons.person_outline, size: 64),
                  ),
                ),
              ),
            ),
          ),
        );
        final details = Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            crossAxisAlignment: compact
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Text(
                developer.name,
                textAlign: compact ? TextAlign.center : TextAlign.start,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                developer.role,
                textAlign: compact ? TextAlign.center : TextAlign.start,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
              if (developer.githubUrl != null || developer.email != null) ...[
                const SizedBox(height: 24),
                Wrap(
                  alignment: compact
                      ? WrapAlignment.center
                      : WrapAlignment.start,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    if (developer.githubUrl case final github?)
                      _ProfileLink(
                        label: 'GitHub',
                        icon: Icons.code_rounded,
                        url: github,
                      ),
                    if (developer.email case final email?)
                      _ProfileLink(
                        label: 'Email',
                        icon: Icons.mail_outline_rounded,
                        url: Uri(scheme: 'mailto', path: email).toString(),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
        // Stack consistently on phones; alternate portraits on wider screens.
        final body = compact
            ? Column(children: [portrait, details])
            : Row(
                children: photoOnRight
                    ? [Expanded(child: details), portrait]
                    : [portrait, Expanded(child: details)],
              );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [body],
        );
      },
    ),
  );
}

class _ProfileLink extends StatelessWidget {
  const _ProfileLink({
    required this.label,
    required this.icon,
    required this.url,
  });
  final String label;
  final IconData icon;
  final String url;

  Future<void> _open(BuildContext context) async {
    try {
      if (await launchUrl(Uri.parse(url), mode: LaunchMode.platformDefault)) {
        return;
      }
    } catch (_) {
      // Missing browser or mail handlers must not break navigation.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Unable to open link.')));
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () => _open(context),
    icon: Icon(icon, size: 18),
    label: Text(label),
    style: OutlinedButton.styleFrom(
      side: const BorderSide(color: AppTheme.primaryBorder),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    ),
  );
}
