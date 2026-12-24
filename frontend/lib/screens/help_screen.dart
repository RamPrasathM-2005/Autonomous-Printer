import 'package:flutter/material.dart';

import '../config/help_topics.dart';
import '../config/theme.dart';
import '../widgets/app_scaffold.dart';
import '../widgets/developer_team.dart';
import 'about_screen.dart';

class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key});

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _show(String query) => _search.value = TextEditingValue(
    text: query,
    selection: TextSelection.collapsed(offset: query.length),
  );

  @override
  Widget build(BuildContext context) => AppScaffold(
    appBar: AppBar(title: const Text('Help')),
    body: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 40, 16, 40),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: ListenableBuilder(
            listenable: _search,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'How can we help?',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineLarge,
                  ),
                ),
                const SizedBox(height: 24),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: _SearchBox(controller: _search),
                  ),
                ),
                const SizedBox(height: 16),
                _CommonQuestions(onSelected: _show),
                const SizedBox(height: 40),
                ..._results(context),
                _Contact(showAbout: !usesPhoneLayout(context)),
                if (usesPhoneLayout(context)) ...[
                  const SizedBox(height: 32),
                  const DeveloperTeam(),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _results(BuildContext context) {
    final query = _search.text.trim();
    if (query.isEmpty) {
      return [
        for (final section in helpSections)
          _Section(title: section.title, topics: section.topics),
      ];
    }
    final found = [
      for (final section in helpSections)
        ...section.topics.where((topic) => topic.matches(query)),
    ];
    return [
      Semantics(
        liveRegion: true,
        child: _Section(
          title: switch (found.length) {
            0 => 'No results',
            1 => '1 result',
            final count => '$count results',
          },
          topics: found,
        ),
      ),
    ];
  }
}

class _SearchBox extends StatelessWidget {
  const _SearchBox({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color, width: width),
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primary.withValues(alpha: 0.08),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: TextField(
        controller: controller,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search help',
          filled: true,
          fillColor: AppTheme.surfaceWhite,
          contentPadding: const EdgeInsets.symmetric(vertical: 18),
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: controller.clear,
                ),
          border: border(AppTheme.primaryBorder),
          enabledBorder: border(AppTheme.primaryBorder),
          focusedBorder: border(AppTheme.primary, 1.5),
        ),
      ),
    );
  }
}

class _CommonQuestions extends StatelessWidget {
  const _CommonQuestions({required this.onSelected});

  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    runSpacing: 8,
    children: [
      const Text(
        'Common questions:',
        style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
      ),
      for (final topic in commonHelpTopics)
        OutlinedButton(
          onPressed: () => onSelected(topic.question),
          style: OutlinedButton.styleFrom(
            backgroundColor: AppTheme.surfaceWhite,
            foregroundColor: AppTheme.textPrimary,
            side: const BorderSide(color: AppTheme.primaryBorder),
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            textStyle: const TextStyle(
              fontFamily: AppTheme.userFont,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          child: Text(topic.question, textAlign: TextAlign.center),
        ),
    ],
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.topics});

  final String title;
  final List<HelpTopic> topics;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 32),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        if (topics.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    _rows(constraints.maxWidth >= 640 ? 2 : 1),
              ),
            ),
          ),
        ],
      ],
    ),
  );

  Widget _rows(int columns) => Column(
    children: [
      for (var i = 0; i < topics.length; i += columns) ...[
        if (i > 0) const Divider(height: 1, color: AppTheme.border),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var column = 0; column < columns; column++) ...[
              if (column > 0) const SizedBox(width: 32),
              Expanded(
                child: i + column < topics.length
                    ? _Topic(number: i + column + 1, topic: topics[i + column])
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      ],
    ],
  );
}

class _Topic extends StatelessWidget {
  const _Topic({required this.number, required this.topic});

  final int number;
  final HelpTopic topic;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          ExcludeSemantics(
            child: Text(
              '$number'.padLeft(2, '0'),
              // Equal digit widths keep the questions lined up.
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textMuted,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  topic.question,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  topic.answer,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.45,
                    color: AppTheme.textSecondary,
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

class _Contact extends StatelessWidget {
  const _Contact({required this.showAbout});

  final bool showAbout;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Column(
      children: [
        const ListTile(
          leading: Icon(Icons.support_agent_rounded),
          title: Text('Need assistance?'),
          subtitle: Text('Contact the print station staff.'),
        ),
        if (showAbout) ...[
          const Divider(height: 1, color: AppTheme.border),
          ListTile(
            leading: const Icon(Icons.info_outline_rounded),
            title: const Text('About Achuppori'),
            subtitle: const Text('Meet the developers'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const AboutScreen()),
            ),
          ),
        ],
      ],
    ),
  );
}
