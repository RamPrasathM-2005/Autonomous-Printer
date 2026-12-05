import '../config/messages.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/api_config.dart';
import '../config/theme.dart';
import 'ui_feedback.dart';
import '../models/user_profile.dart';
import '../services/customer_auth_service.dart';
import '../services/api_error.dart';

class AuthDialog extends StatefulWidget {
  final bool initialIsSignUp;
  final String? reason;
  final CustomerAuthService? auth;

  const AuthDialog({
    super.key,
    this.initialIsSignUp = false,
    this.reason,
    this.auth,
  });

  static Future<UserProfile?> show(
    BuildContext context, {
    bool initialIsSignUp = false,
    String? reason,
  }) {
    return showDialog<UserProfile?>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) =>
          AuthDialog(initialIsSignUp: initialIsSignUp, reason: reason),
    );
  }

  @override
  State<AuthDialog> createState() => _AuthDialogState();
}

class _AuthDialogState extends State<AuthDialog> {
  late final CustomerAuthService _auth;

  late bool _isSignUp;

  // Controllers
  final _emailController = TextEditingController();
  final _otpController = TextEditingController();
  final _nameController = TextEditingController();
  final _rollController = TextEditingController();

  String? _selectedDepartment;
  List<Map<String, dynamic>> _dbDepartments = [];

  bool _isBusy = false;
  bool _otpSent = false;
  int _otpCooldown = 0;
  Timer? _cooldownTimer;
  Timer? _infoDismissTimer;
  String? _error;
  String? _info;

  @override
  void initState() {
    super.initState();
    _auth = widget.auth ?? CustomerAuthService();
    _isSignUp = widget.initialIsSignUp;
    _loadDepartments();
  }

  Future<void> _loadDepartments() async {
    try {
      final depts = await _auth.getDepartments();
      if (!mounted) return;
      setState(() {
        _dbDepartments = depts;
        // Drop a stale choice that is no longer offered; never preselect one.
        if (!_dbDepartments.any((d) => d['name'] == _selectedDepartment)) {
          _selectedDepartment = null;
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _infoDismissTimer?.cancel();
    _emailController.dispose();
    _otpController.dispose();
    _nameController.dispose();
    _rollController.dispose();
    super.dispose();
  }

  void _switchTab(bool isSignUp) {
    if (_isBusy || _isSignUp == isSignUp) return;
    _infoDismissTimer?.cancel();
    _otpController.clear();
    setState(() {
      _isSignUp = isSignUp;
      _error = null;
      _info = null;
      _otpSent = false;
    });
  }

  void _startCooldown() {
    _otpCooldown = 30;
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        if (_otpCooldown > 1) {
          _otpCooldown--;
        } else {
          _otpCooldown = 0;
          timer.cancel();
        }
      });
    });
  }

  Future<void> _handleSendOtp() async {
    if (_isBusy || _otpCooldown > 0) return;
    final email = _emailController.text.trim().toLowerCase();
    final emailRegex = RegExp(
      r'^[a-zA-Z0-9_.+-]+@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+$',
    );
    if (email.length > 254 || !emailRegex.hasMatch(email)) {
      setState(() {
        _error = 'Enter a valid email address';
        _info = null;
      });
      return;
    }
    if (!ApiConfig.isAllowedEmail(email)) {
      setState(() {
        _error =
            'Only institutional email addresses ending with @${ApiConfig.allowedStudentDomain} are allowed';
        _info = null;
      });
      return;
    }

    setState(() {
      _isBusy = true;
      _error = null;
      _info = null;
    });

    try {
      final purpose = _isSignUp ? 'signup' : 'login';
      await _auth.sendOtp(email, purpose: purpose);
      if (!mounted) return;
      _otpController.clear();
      setState(() {
        _otpSent = true;
        _info = AppMessages.codeSent(email);
      });
      _startCooldown();

      // Automatically auto-dismiss floating notification after 4 seconds
      _infoDismissTimer?.cancel();
      _infoDismissTimer = Timer(const Duration(milliseconds: 4000), () {
        if (mounted) {
          setState(() => _info = null);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = userError(e);
        _info = null;
      });
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleSubmit() async {
    if (_isBusy) return;
    final email = _emailController.text.trim().toLowerCase();
    final otp = _otpController.text.trim();

    final emailRegex = RegExp(
      r'^[a-zA-Z0-9_.+-]+@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+$',
    );
    if (email.length > 254 || !emailRegex.hasMatch(email)) {
      setState(() => _error = 'Enter a valid email address');
      return;
    }
    if (!ApiConfig.isAllowedEmail(email)) {
      setState(
        () => _error =
            'Only institutional email addresses ending with @${ApiConfig.allowedStudentDomain} are allowed',
      );
      return;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
      setState(() => _error = 'Enter the 6-digit verification code');
      return;
    }

    setState(() {
      _isBusy = true;
      _error = null;
    });

    try {
      UserProfile user;
      if (_isSignUp) {
        final name = _nameController.text.trim();
        final roll = _rollController.text.trim();
        if (name.length < 2 || name.length > 100) {
          setState(() {
            _error = 'Enter your full name (2–100 characters)';
            _isBusy = false;
          });
          return;
        }
        if (roll.length < 2 || roll.length > 50) {
          setState(() {
            _error = 'Enter your roll number (2–50 characters)';
            _isBusy = false;
          });
          return;
        }
        if (_selectedDepartment == null) {
          setState(() {
            _error = 'Select your department';
            _isBusy = false;
          });
          return;
        }

        user = await _auth.studentSignup(
          fullName: name,
          rollNumber: roll,
          email: email,
          department: _selectedDepartment!,
          otp: otp,
        );
      } else {
        user = await _auth.studentLogin(email: email, otp: otp);
      }

      if (!mounted) return;
      Navigator.of(context).pop(user);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = userError(e));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  InputDecoration _googleStyleInputDecoration({
    required String label,
    Widget? prefixIcon,
    Widget? suffix,
  }) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        color: AppTheme.textSecondary,
      ),
      floatingLabelStyle: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: Color(0xFF1A56DB),
      ),
      prefixIcon: prefixIcon,
      suffixIcon: suffix,
      suffixIconConstraints: const BoxConstraints(minHeight: 40, minWidth: 0),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFFD1D5DB)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFFD1D5DB)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFF1A56DB), width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppTheme.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppTheme.danger, width: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Container(
              decoration: BoxDecoration(
                color: AppTheme.surfaceWhite,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header branding
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Image.asset(
                          'assets/images/achuppori-logo.png',
                          width: 42,
                          height: 42,
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stackTrace) =>
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: AppTheme.primary,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(
                                  Icons.print_rounded,
                                  color: Colors.white,
                                  size: 24,
                                ),
                              ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Image.asset(
                                'assets/images/achuppori-wordmark.png',
                                height: 26,
                                fit: BoxFit.contain,
                                alignment: Alignment.centerLeft,
                                semanticLabel: 'Achuppori',
                                errorBuilder: (context, error, stackTrace) =>
                                    const Text(
                                      'Achuppori',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.textPrimary,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Campus Self-Service Printing',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w400,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded, size: 20),
                          visualDensity: VisualDensity.compact,
                          splashRadius: 18,
                        ),
                      ],
                    ),
                  ),

                  // Divider
                  const Divider(height: 1, color: AppTheme.border),

                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 16, 22, 8),
                    child: UiSegmentedTabs<bool>(
                      value: _isSignUp,
                      options: const {false: 'Sign in', true: 'Sign up'},
                      onChanged: _isBusy ? null : _switchTab,
                    ),
                  ),

                  // Form content
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Error message
                        if (_error != null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.dangerSurface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppTheme.dangerBorder),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  size: 16,
                                  color: AppTheme.danger,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _error!,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.danger,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Floating transient info notification (auto-dismisses in 3.5s)
                        if (_info != null) ...[
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFBBF7D0),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF16A34A)
                                      .withValues(alpha: 0.08),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.check_circle_rounded,
                                  size: 16,
                                  color: Color(0xFF16A34A),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _info!,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF15803D),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () {
                                    _infoDismissTimer?.cancel();
                                    setState(() => _info = null);
                                  },
                                  child: const Icon(
                                    Icons.close_rounded,
                                    size: 14,
                                    color: Color(0xFF15803D),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Registration fields
                        if (_isSignUp) ...[
                          TextField(
                            controller: _nameController,
                            enabled: !_isBusy,
                            textCapitalization: TextCapitalization.words,
                            decoration: _googleStyleInputDecoration(
                              label: 'Full Name',
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _rollController,
                            enabled: !_isBusy,
                            textCapitalization: TextCapitalization.characters,
                            decoration: _googleStyleInputDecoration(
                              label: 'Roll Number',
                            ),
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            value: _selectedDepartment,
                            isExpanded: true,
                            menuMaxHeight: 280,
                            borderRadius: BorderRadius.circular(10),
                            dropdownColor: Colors.white,
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 18,
                            ),
                            hint: const Text(
                              'Select department',
                              style: TextStyle(fontSize: 13),
                            ),
                            // Keep the label up so the placeholder stays visible.
                            decoration:
                                _googleStyleInputDecoration(label: 'Department')
                                    .copyWith(
                                      floatingLabelBehavior:
                                          FloatingLabelBehavior.always,
                                    ),
                            items: _dbDepartments.map((dept) {
                              final name = dept['name'] as String? ?? '';
                              final code = dept['code'] as String? ?? '';
                              final label = code.isNotEmpty
                                  ? '$name ($code)'
                                  : name;
                              return DropdownMenuItem(
                                value: name,
                                child: Text(
                                  label,
                                  style: const TextStyle(fontSize: 13),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }).toList(),
                            onChanged: _isBusy
                                ? null
                                : (val) {
                                    if (val != null) {
                                      setState(() => _selectedDepartment = val);
                                    }
                                  },
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Email Address with prominent Get OTP button
                        TextField(
                          controller: _emailController,
                          enabled: !_isBusy,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: _googleStyleInputDecoration(
                            label: 'Institutional email',
                            suffix: Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: OutlinedButton(
                                onPressed: (_isBusy || _otpCooldown > 0)
                                    ? null
                                    : _handleSendOtp,
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: const Color(0xFFEFF6FF),
                                  foregroundColor: const Color(0xFF1D4ED8),
                                  side: const BorderSide(
                                    color: Color(0xFFBFDBFE),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 0,
                                  ),
                                  minimumSize: const Size(0, 32),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: Text(
                                  _otpCooldown > 0
                                      ? '${_otpCooldown}s'
                                      : (_otpSent ? 'Resend' : 'Get OTP'),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // OTP Code
                        TextField(
                          controller: _otpController,
                          enabled: !_isBusy,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(6),
                          ],
                          decoration: _googleStyleInputDecoration(
                            label: 'Verification code (OTP)',
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Action Button
                        SizedBox(
                          height: 46,
                          child: FilledButton(
                            onPressed: _isBusy ? null : _handleSubmit,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.primary,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            child: _isBusy
                                ? const UiSpinner(
                                    size: 18,
                                    color: Colors.white,
                                    label: 'Signing in',
                                  )
                                : Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        _isSignUp
                                            ? 'Create account'
                                            : 'Sign in',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      const Icon(
                                        Icons.arrow_forward_rounded,
                                        size: 16,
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
          ),
        ),
      ),
    );
  }
}
