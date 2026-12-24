import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/theme.dart';
import '../models/developer_profile.dart';
import '../widgets/app_scaffold.dart';
import '../widgets/developer_carousel.dart';
import '../widgets/developer_team.dart';

class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  int? _open;

  Future<void> _openLink(String url) async {
    try {
      if (await launchUrl(Uri.parse(url), mode: LaunchMode.platformDefault)) {
        return;
      }
    } catch (_) {
      // Missing browser or mail handlers must not break navigation.
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Unable to open link.')));
    }
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
    appBar: AppBar(title: const Text('About Achuppori')),
    body: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            setState(() => _open = null),
      },
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: LayoutBuilder(
          builder: (context, constraints) => usesPhoneLayout(context)
              ? const SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(16, 24, 16, 40),
                  child: DeveloperTeam(),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 24, bottom: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Heading(onOpenLink: _openLink),
                      const SizedBox(height: 16),
                      _carousel(constraints),
                    ],
                  ),
                ),
        ),
      ),
    ),
  );

  Widget _carousel(BoxConstraints constraints) {
    const headingHeight = 160.0;
    final room =
        (constraints.maxHeight - headingHeight) / DeveloperCarousel.stageHeight;
    return DeveloperCarousel(
      developers: achupporiDevelopers,
      initialIndex: achupporiDevelopers.indexWhere(
        (developer) => developer.name == 'Hari Muthu Ganesh',
      ),
      open: _open,
      scale: room.clamp(0.88, 1.25),
      // Pulling by touch would block scrolling when the page is taller.
      touchPull: room >= 0.88,
      onFlip: (i) => setState(() => _open = _open == i ? null : i),
      onOpenLink: _openLink,
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.onOpenLink});

  final ValueChanged<String> onOpenLink;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Column(
      children: [
        const Text(
          'ACHUPPORI · TEN PEOPLE',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            letterSpacing: 3,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Semantics(
          header: true,
          child: Text(
            'Meet the developers',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineLarge,
          ),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: () => onOpenLink('https://achuppori.vercel.app/'),
          icon: const Icon(Icons.north_east_rounded, size: 16),
          label: const Text('Achuppori website'),
        ),
      ],
    ),
  );
}
