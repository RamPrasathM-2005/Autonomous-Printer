import 'package:flutter/material.dart';

import '../../config/theme.dart';

/// A consistent select using Flutter's native focus, menu and form behavior.
class AdminSelect<T> extends StatelessWidget {
  final T? value;
  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final InputDecoration? decoration;
  final FormFieldValidator<T>? validator;
  final String? label;
  const AdminSelect({
    super.key,
    this.value,
    required this.items,
    required this.onChanged,
    this.decoration,
    this.validator,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    final caption = label ?? decoration?.labelText;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (caption != null) ...[
          ExcludeSemantics(
            child: Text(
              caption,
              style: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 6),
        ],
        Semantics(
          label: caption,
          child: DropdownButtonFormField<T>(
            initialValue: value,
            isExpanded: true,
            isDense: true,
            menuMaxHeight: 288,
            dropdownColor: Colors.white,
            borderRadius: BorderRadius.circular(8),
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: AppTheme.textSecondary,
            ),
            style: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 13,
              fontWeight: FontWeight.w400,
              color: AppTheme.textPrimary,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: Colors.white,
              isDense: true,
              hintText: decoration?.hintText,
              helperText: decoration?.helperText,
              errorText: decoration?.errorText,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(7),
                borderSide: const BorderSide(color: AppTheme.adminBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(7),
                borderSide: const BorderSide(color: AppTheme.adminBorder),
              ),
            ),
            selectedItemBuilder: items == null
                ? null
                : (context) => items!
                      .map(
                        (item) => Align(
                          alignment: Alignment.centerLeft,
                          child: DefaultTextStyle.merge(
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            child: item.child,
                          ),
                        ),
                      )
                      .toList(),
            items: items
                ?.map(
                  (item) => DropdownMenuItem<T>(
                    value: item.value,
                    enabled: item.enabled,
                    onTap: item.onTap,
                    child: Row(
                      children: [
                        Expanded(
                          child: DefaultTextStyle.merge(
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            child: item.child,
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (item.value == value)
                          const Icon(
                            Icons.check_rounded,
                            color: AppTheme.primary,
                            size: 16,
                          )
                        else
                          const SizedBox(width: 16),
                      ],
                    ),
                  ),
                )
                .toList(),
            validator: validator,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

/// Tabs use text labels, with a restrained blue selected state.
class AdminTabs extends StatelessWidget {
  final TabController controller;
  final List<String> labels;
  const AdminTabs({super.key, required this.controller, required this.labels});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AppTheme.surfaceSubtle,
      borderRadius: BorderRadius.circular(8),
    ),
    padding: const EdgeInsets.all(4),
    child: TabBar(
      controller: controller,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      labelPadding: const EdgeInsets.symmetric(horizontal: 16),
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: Colors.transparent,
      labelColor: AppTheme.primaryDark,
      unselectedLabelColor: AppTheme.textSecondary,
      indicator: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: AppTheme.adminBorder),
      ),
      tabs: labels.map((label) => Tab(height: 34, text: label)).toList(),
    ),
  );
}

/// Secondary settings can collapse without disposing their controllers or state.
class AdminSection extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const AdminSection({super.key, required this.title, required this.children});

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: const BorderSide(color: AppTheme.adminBorder),
    ),
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      key: PageStorageKey('admin-section-$title'),
      initiallyExpanded: true,
      maintainState: true,
      dense: true,
      tilePadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
      childrenPadding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
      shape: const Border(),
      collapsedShape: const Border(),
      iconColor: AppTheme.textSecondary,
      collapsedIconColor: AppTheme.textSecondary,
      title: Text(
        title,
        style: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppTheme.textPrimary,
        ),
      ),
      children: children,
    ),
  );
}

class AdminFieldRow extends StatelessWidget {
  final List<Widget> children;
  const AdminFieldRow({super.key, required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth < 480
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(height: 14),
                children[i],
              ],
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                Expanded(child: children[i]),
              ],
            ],
          ),
  );
}
