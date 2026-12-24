import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../config/theme.dart';
import '../models/developer_profile.dart';
import 'developer_badge_faces.dart';

/// True on phones in either orientation and in phone-width windows. They show
/// [DeveloperTeam] in Help instead of the About page with its moving badges.
bool usesPhoneLayout(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final mobile =
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  return size.width < 600 || (mobile && size.shortestSide < 600);
}

/// Photo, name and role of every developer, two to a row, split by hairlines.
///
/// Layout adapted from https://21st.dev/@shaban/components/team-1
class DeveloperTeam extends StatelessWidget {
  const DeveloperTeam({super.key});

  static const _line = BorderSide(color: AppTheme.border);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        header: true,
        child: Text(
          'Developers',
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
      const SizedBox(height: 12),
      // A table keeps both cells of a row equally tall when a role wraps, so
      // the centre line stays unbroken.
      Card(
        margin: EdgeInsets.zero,
        child: Table(
          border: const TableBorder(
            horizontalInside: _line,
            verticalInside: _line,
          ),
          children: [
            for (var i = 0; i < achupporiDevelopers.length; i += 2)
              TableRow(
                children: [
                  _Person(achupporiDevelopers[i]),
                  if (i + 1 < achupporiDevelopers.length)
                    _Person(achupporiDevelopers[i + 1])
                  else
                    const SizedBox.shrink(),
                ],
              ),
          ],
        ),
      ),
    ],
  );
}

class _Person extends StatelessWidget {
  const _Person(this.developer);

  final DeveloperProfile developer;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 20),
      child: Column(
        children: [
          DeveloperPortrait(developer: developer),
          const SizedBox(height: 10),
          Text(
            developer.name,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            developer.role,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.35,
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    ),
  );
}
