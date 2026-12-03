import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../config/theme.dart';

class AdminField extends StatelessWidget {
  final String? label;
  final bool enabled;
  final Widget child;
  const AdminField({
    super.key,
    this.label,
    this.enabled = true,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => label == null
      ? child
      : Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (label != null) ...[
              ExcludeSemantics(
                child: Text(
                  label!,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.3,
                    fontWeight: FontWeight.w500,
                    color: enabled
                        ? AppTheme.textPrimary
                        : AppTheme.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Semantics(label: label, child: child),
          ],
        );
}

InputDecoration _inputDecoration(InputDecoration? source) => InputDecoration(
  hintText: source?.hintText,
  helperText: source?.helperText,
  errorText: source?.errorText,
  prefixIcon: source?.prefixIcon,
  suffixIcon: source?.suffixIcon,
  prefixText: source?.prefixText,
  suffixText: source?.suffixText,
  filled: true,
  fillColor: Colors.white,
  isDense: true,
  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
  prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
  suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
);

/// Native editing, selection and keyboard behavior with external field labels.
class AdminInput extends StatefulWidget {
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final int? maxLines;
  final bool obscureText;
  final bool enabled;
  final TextCapitalization textCapitalization;

  /// Shows a clear button beside the field while it has text.
  final bool clearable;
  const AdminInput({
    super.key,
    this.controller,
    this.decoration,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
    this.maxLines = 1,
    this.obscureText = false,
    this.enabled = true,
    this.textCapitalization = TextCapitalization.none,
    this.clearable = false,
  });

  @override
  State<AdminInput> createState() => _AdminInputState();
}

class _AdminInputState extends State<AdminInput> {
  TextEditingController? _own;
  TextEditingController get _controller =>
      widget.controller ?? (_own ??= TextEditingController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    if (widget.onChanged != null) {
      widget.onChanged!('');
    } else {
      widget.onSubmitted?.call('');
    }
  }

  @override
  Widget build(BuildContext context) => AdminField(
    label: widget.decoration?.labelText,
    enabled: widget.enabled,
    child: ValueListenableBuilder<TextEditingValue>(
      valueListenable: _controller,
      builder: (context, value, _) => Row(
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              decoration: _inputDecoration(widget.decoration),
              keyboardType: widget.keyboardType,
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
              maxLines: widget.maxLines,
              obscureText: widget.obscureText,
              enabled: widget.enabled,
              textCapitalization: widget.textCapitalization,
              style: const TextStyle(
                fontFamily: 'Manrope',
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),
          if (widget.clearable && widget.enabled && value.text.isNotEmpty) ...[
            const SizedBox(width: 4),
            IconButton(
              onPressed: _clear,
              tooltip: 'Clear search',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              padding: EdgeInsets.zero,
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class AdminFormInput extends StatelessWidget {
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onFieldSubmitted;
  final FormFieldValidator<String>? validator;
  final bool obscureText;
  final bool? enabled;
  final bool autocorrect;
  final bool enableSuggestions;
  final Iterable<String>? autofillHints;
  final TextInputAction? textInputAction;
  const AdminFormInput({
    super.key,
    this.controller,
    this.decoration,
    this.keyboardType,
    this.onFieldSubmitted,
    this.validator,
    this.obscureText = false,
    this.enabled,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.autofillHints,
    this.textInputAction,
  });

  @override
  Widget build(BuildContext context) => AdminField(
    label: decoration?.labelText,
    enabled: enabled ?? true,
    child: TextFormField(
      controller: controller,
      decoration: _inputDecoration(decoration),
      keyboardType: keyboardType,
      onFieldSubmitted: onFieldSubmitted,
      validator: validator,
      obscureText: obscureText,
      enabled: enabled,
      autocorrect: autocorrect,
      enableSuggestions: enableSuggestions,
      autofillHints: autofillHints,
      textInputAction: textInputAction,
      style: const TextStyle(fontFamily: 'Manrope', fontSize: 13, height: 1.4),
    ),
  );
}

/// Dialog route focus trapping and dismissal remain controlled by showDialog.
class AdminDialog extends StatelessWidget {
  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final ShapeBorder? shape;
  const AdminDialog({
    super.key,
    this.title,
    this.content,
    this.actions,
    this.shape,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final bodyWidth = content is SizedBox ? (content as SizedBox).width : null;
    final width = math.min(
      math.max(bodyWidth ?? 432.0, 432.0) + 48,
      size.width - 32,
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: AppTheme.adminBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width,
          maxHeight: size.height - 48,
        ),
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 16, 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DefaultTextStyle.merge(
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                          child: title!,
                        ),
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        tooltip: 'Close dialog',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                ),
              if (content != null)
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    child: DefaultTextStyle.merge(
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: AppTheme.textSecondary,
                      ),
                      child: content!,
                    ),
                  ),
                ),
              if (actions?.isNotEmpty == true)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    border: Border(
                      top: BorderSide(color: AppTheme.adminBorder),
                    ),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: actions!,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class AdminToast extends SnackBar {
  AdminToast({
    super.key,
    super.width,
    required Widget content,
    Color? backgroundColor,
    super.duration,
  }) : super(
         content: _ToastContent(accent: backgroundColor, child: content),
         backgroundColor: Colors.white,
         behavior: SnackBarBehavior.floating,
         showCloseIcon: true,
         closeIconColor: AppTheme.textSecondary,
       );
}

class AdminToggle extends StatelessWidget {
  final Widget? title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense;
  const AdminToggle({
    super.key,
    this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.contentPadding,
    this.dense,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: contentPadding ?? const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null)
                DefaultTextStyle.merge(
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                  child: title!,
                ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                DefaultTextStyle.merge(
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                  child: subtitle!,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 16),
        SizedBox(
          width: 44,
          height: 40,
          child: FittedBox(
            child: Switch(
              value: value,
              onChanged: onChanged,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
      ],
    ),
  );
}

class _ToastContent extends StatelessWidget {
  final Widget child;
  final Color? accent;
  const _ToastContent({required this.child, this.accent});
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      children: [
        Icon(
          Icons.info_outline,
          size: 18,
          color: accent ?? AppTheme.primaryDark,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: DefaultTextStyle.merge(
            style: const TextStyle(
              fontFamily: 'Manrope',
              fontSize: 13,
              height: 1.4,
              color: AppTheme.textPrimary,
            ),
            child: child,
          ),
        ),
      ],
    ),
  );
}

class AdminAlert extends StatelessWidget {
  final Widget child;
  final bool error;
  const AdminAlert({super.key, required this.child, this.error = true});
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: error ? const Color(0xFFFEF3F2) : const Color(0xFFECFDF3),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: error ? const Color(0xFFFEDCD7) : const Color(0xFFCEEADB),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            error ? Icons.error_outline : Icons.check_circle_outline,
            size: 18,
            color: error ? const Color(0xFFB42318) : const Color(0xFF067647),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: error
                    ? const Color(0xFFB42318)
                    : const Color(0xFF067647),
              ),
              child: child,
            ),
          ),
        ],
      ),
    ),
  );
}
