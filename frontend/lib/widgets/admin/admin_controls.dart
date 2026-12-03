import 'package:flutter/material.dart';

import '../../config/theme.dart';
import 'admin_primitives.dart';

/// Button-triggered listbox with native menu focus, dismissal and arrow keys.
class AdminSelect<T> extends StatefulWidget {
  final T? value;
  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final InputDecoration? decoration;
  final FormFieldValidator<T>? validator;
  final String? label;

  /// Shows a clear button beside the field while the value differs from [clearValue].
  final bool clearable;
  final T? clearValue;
  const AdminSelect({
    super.key,
    this.value,
    required this.items,
    required this.onChanged,
    this.decoration,
    this.validator,
    this.label,
    this.clearable = false,
    this.clearValue,
  });
  @override
  State<AdminSelect<T>> createState() => _AdminSelectState<T>();
}

class _AdminSelectState<T> extends State<AdminSelect<T>> {
  final _form = GlobalKey<FormFieldState<T>>();
  final _focus = FocusNode();
  final _menu = MenuController();
  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _SelectFormField<T>(
    key: _form,
    initialValue: widget.value,
    validator: widget.validator,
    enabled: widget.onChanged != null,
    builder: (field) {
      final selected = widget.items
          ?.where((item) => item.value == field.value)
          .firstOrNull;
      final caption = widget.label ?? widget.decoration?.labelText;
      return AdminField(
        label: caption,
        enabled: widget.onChanged != null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) => MenuAnchor(
                      controller: _menu,
                      childFocusNode: _focus,
                      consumeOutsideTap: true,
                      alignmentOffset: const Offset(0, 4),
                      style: MenuStyle(
                        backgroundColor: const WidgetStatePropertyAll(
                          Colors.white,
                        ),
                        surfaceTintColor: const WidgetStatePropertyAll(
                          Colors.transparent,
                        ),
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.all(4),
                        ),
                        elevation: const WidgetStatePropertyAll(2),
                        shadowColor: const WidgetStatePropertyAll(
                          Color(0x24101828),
                        ),
                        minimumSize: WidgetStatePropertyAll(
                          Size(constraints.maxWidth, 0),
                        ),
                        maximumSize: WidgetStatePropertyAll(
                          Size(constraints.maxWidth, 296),
                        ),
                        shape: WidgetStatePropertyAll(
                          RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                            side: const BorderSide(color: AppTheme.adminBorder),
                          ),
                        ),
                      ),
                      builder: (context, controller, child) => Semantics(
                        label: caption,
                        expanded: controller.isOpen,
                        child: OutlinedButton(
                          focusNode: _focus,
                          style: OutlinedButton.styleFrom(
                            backgroundColor: Colors.white,
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
                            side: BorderSide(
                              color: field.hasError
                                  ? const Color(0xFFB42318)
                                  : AppTheme.adminBorder,
                            ),
                          ),
                          onPressed:
                              widget.onChanged == null ||
                                  widget.items?.isNotEmpty != true
                              ? null
                              : () {
                                  controller.isOpen
                                      ? controller.close()
                                      : controller.open();
                                },
                          child: Row(
                            children: [
                              Expanded(
                                child: DefaultTextStyle.merge(
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w400,
                                    color: AppTheme.textPrimary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  child:
                                      selected?.child ??
                                      Text(
                                        widget.decoration?.hintText ?? 'Select',
                                      ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Icon(
                                Icons.unfold_more_rounded,
                                size: 16,
                                color: AppTheme.textSecondary,
                              ),
                            ],
                          ),
                        ),
                      ),
                      menuChildren: [
                        for (final item
                            in widget.items ?? <DropdownMenuItem<T>>[])
                          MenuItemButton(
                            onPressed: !item.enabled || widget.onChanged == null
                                ? null
                                : () {
                                    field.didChange(item.value);
                                    item.onTap?.call();
                                    widget.onChanged?.call(item.value);
                                  },
                            style: ButtonStyle(
                              minimumSize: WidgetStatePropertyAll(
                                Size(
                                  (constraints.maxWidth - 8).clamp(
                                    0,
                                    double.infinity,
                                  ),
                                  36,
                                ),
                              ),
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 9,
                                ),
                              ),
                              backgroundColor: WidgetStateProperty.resolveWith(
                                (states) =>
                                    states.contains(WidgetState.focused) ||
                                        states.contains(WidgetState.hovered)
                                    ? AppTheme.primarySurface
                                    : null,
                              ),
                              shape: WidgetStatePropertyAll(
                                RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                            trailingIcon: item.value == field.value
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                    color: AppTheme.primaryDark,
                                  )
                                : const SizedBox(width: 16),
                            child: DefaultTextStyle.merge(
                              style: const TextStyle(
                                fontFamily: 'Manrope',
                                fontSize: 13,
                                color: AppTheme.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              child: item.child,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (widget.clearable &&
                    widget.onChanged != null &&
                    field.value != widget.clearValue) ...[
                  const SizedBox(width: 4),
                  AdminClearButton(
                    label: caption,
                    onPressed: () {
                      field.didChange(widget.clearValue);
                      widget.onChanged?.call(widget.clearValue);
                    },
                  ),
                ],
              ],
            ),
            if (field.hasError)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  field.errorText!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFB42318),
                  ),
                ),
              ),
            if (!field.hasError && widget.decoration?.helperText != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  widget.decoration!.helperText!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _SelectFormField<T> extends FormField<T> {
  const _SelectFormField({
    super.key,
    super.initialValue,
    super.validator,
    super.enabled,
    required super.builder,
  });
  @override
  FormFieldState<T> createState() => _SelectFormFieldState<T>();
}

class _SelectFormFieldState<T> extends FormFieldState<T> {
  @override
  void didUpdateWidget(covariant FormField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialValue != widget.initialValue) {
      setValue(widget.initialValue);
    }
  }
}

/// Tabs use text labels, with a restrained blue selected state.
class AdminTabs extends StatelessWidget {
  final TabController controller;
  final List<String> labels;
  const AdminTabs({super.key, required this.controller, required this.labels});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const labelStyle = TextStyle(
        fontFamily: 'Manrope',
        fontSize: 13,
        fontWeight: FontWeight.w600,
      );
      var width = 8.0;
      for (final label in labels) {
        final painter = TextPainter(
          text: TextSpan(text: label, style: labelStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        width += painter.width + 32;
        painter.dispose();
      }
      if (constraints.hasBoundedWidth) {
        width = width.clamp(0, constraints.maxWidth);
      }
      return Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: width,
          child: Container(
            decoration: BoxDecoration(
              color: AppTheme.surfaceSubtle,
              borderRadius: BorderRadius.circular(8),
            ),
            padding: const EdgeInsets.all(4),
            child: TabBar(
              controller: controller,
              isScrollable: true,
              padding: EdgeInsets.zero,
              tabAlignment: TabAlignment.start,
              labelStyle: labelStyle,
              unselectedLabelStyle: labelStyle.copyWith(
                fontWeight: FontWeight.w500,
              ),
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
              tabs: labels
                  .map((label) => Tab(height: 32, text: label))
                  .toList(),
            ),
          ),
        ),
      );
    },
  );
}

/// Settings use a label column and a form column, with preserved collapsed state.
class AdminSection extends StatefulWidget {
  final String title;
  final List<Widget> children;
  const AdminSection({super.key, required this.title, required this.children});
  @override
  State<AdminSection> createState() => _AdminSectionState();
}

class _AdminSectionState extends State<AdminSection> {
  bool _expanded = true;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 20),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: AppTheme.adminBorder)),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final heading = Semantics(
          expanded: _expanded,
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.textPrimary,
              padding: EdgeInsets.zero,
              alignment: Alignment.centerLeft,
            ),
            onPressed: () => setState(() => _expanded = !_expanded),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    widget.title,
                    style: const TextStyle(
                      fontFamily: 'Manrope',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Icon(
                  _expanded
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  size: 18,
                ),
              ],
            ),
          ),
        );
        final content = ExcludeFocus(
          excluding: !_expanded,
          child: Offstage(
            offstage: !_expanded,
            child: TickerMode(
              enabled: _expanded,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.children,
              ),
            ),
          ),
        );
        if (constraints.maxWidth < 720) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading,
              if (_expanded) const SizedBox(height: 12),
              content,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 180, child: heading),
            const SizedBox(width: 28),
            Expanded(child: content),
          ],
        );
      },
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

/// Compact clear control shown beside an active admin filter.
class AdminClearButton extends StatelessWidget {
  final VoidCallback onPressed;
  final String? label;
  const AdminClearButton({super.key, required this.onPressed, this.label});
  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: label == null ? 'Clear' : 'Clear $label',
    visualDensity: VisualDensity.compact,
    constraints: const BoxConstraints.tightFor(width: 32, height: 32),
    padding: EdgeInsets.zero,
    icon: const Icon(
      Icons.close_rounded,
      size: 18,
      color: AppTheme.textSecondary,
    ),
  );
}
