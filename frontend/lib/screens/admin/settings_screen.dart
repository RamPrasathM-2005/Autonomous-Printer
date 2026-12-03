import '../../widgets/admin/admin_primitives.dart';
import '../../widgets/admin/admin_toolbar.dart';

import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../widgets/admin/admin_controls.dart';
import '../../widgets/ui_feedback.dart';
import '../../widgets/admin/admin_spinner.dart';
import '../../services/admin_api_service.dart';
import 'admin_shell.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;
  String? _successMessage;

  // Controllers
  final _rateCtrl = TextEditingController();
  final _colorRateCtrl = TextEditingController();
  final _feeCtrl = TextEditingController();
  final _uploadMbCtrl = TextEditingController();
  final _codeRefreshCtrl = TextEditingController();
  final _otpAttemptsCtrl = TextEditingController();
  final _printRetriesCtrl = TextEditingController();
  final _heartbeatTimeoutCtrl = TextEditingController();

  Map<String, dynamic>? _settingsData;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _rateCtrl.dispose();
    _colorRateCtrl.dispose();
    _feeCtrl.dispose();
    _uploadMbCtrl.dispose();
    _codeRefreshCtrl.dispose();
    _otpAttemptsCtrl.dispose();
    _printRetriesCtrl.dispose();
    _heartbeatTimeoutCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _successMessage = null;
    });

    try {
      final data = await AdminApiService.getSettings();
      if (mounted) {
        setState(() {
          _showSettings(data);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  void _showSettings(Map<String, dynamic> data) {
    _settingsData = data;
    _rateCtrl.text = data['per_page_rate']?.toString() ?? '';
    _colorRateCtrl.text = data['color_page_rate']?.toString() ?? '';
    _feeCtrl.text = data['base_fee']?.toString() ?? '';
    _uploadMbCtrl.text = data['max_upload_mb']?.toString() ?? '';
    _codeRefreshCtrl.text = data['release_code_refresh_hours']?.toString() ?? '';
    _otpAttemptsCtrl.text = data['max_otp_attempts']?.toString() ?? '';
    _printRetriesCtrl.text = data['max_print_retries']?.toString() ?? '';
    _heartbeatTimeoutCtrl.text =
        data['heartbeat_timeout_seconds']?.toString() ?? '';
  }

  Future<void> _handleSave() async {
    setState(() {
      _isSaving = true;
      _error = null;
      _successMessage = null;
    });

    try {
      final rate = double.tryParse(_rateCtrl.text.trim());
      final colorRate = double.tryParse(_colorRateCtrl.text.trim());
      final fee = double.tryParse(_feeCtrl.text.trim());
      final uploadMb = int.tryParse(_uploadMbCtrl.text.trim());
      final codeRefresh = int.tryParse(_codeRefreshCtrl.text.trim());
      final otpAttempts = int.tryParse(_otpAttemptsCtrl.text.trim());
      final retries = int.tryParse(_printRetriesCtrl.text.trim());
      final hbTimeout = int.tryParse(_heartbeatTimeoutCtrl.text.trim());

      if (rate == null || !rate.isFinite || rate < 0.01 || rate > 1000) {
        throw Exception('Enter a black-and-white rate from ₹0.01 to ₹1,000.');
      }
      if (colorRate == null ||
          !colorRate.isFinite ||
          colorRate < 0.01 ||
          colorRate > 1000) {
        throw Exception('Enter a colour rate from ₹0.01 to ₹1,000.');
      }
      if (fee == null || !fee.isFinite || fee < 0 || fee > 1000) {
        throw Exception('Enter a base fee from ₹0 to ₹1,000.');
      }
      if (uploadMb == null || uploadMb <= 0) {
        throw Exception('Max upload MB must be greater than zero.');
      }
      if (codeRefresh == null || codeRefresh < 1 || codeRefresh > 168) {
        throw Exception('Code refresh must be between 1 and 168 hours.');
      }
      if (otpAttempts == null || otpAttempts <= 0) {
        throw Exception('Max OTP attempts must be greater than zero.');
      }
      if (retries == null || retries < 0) {
        throw Exception('Print retries cannot be negative.');
      }
      if (hbTimeout == null || hbTimeout < 5) {
        throw Exception('Heartbeat timeout must be at least 5 seconds.');
      }

      final changes = <String, dynamic>{
        'per_page_rate': rate,
        'color_page_rate': colorRate,
        'base_fee': fee,
        'max_upload_mb': uploadMb,
        'release_code_refresh_hours': codeRefresh,
        'max_otp_attempts': otpAttempts,
        'max_print_retries': retries,
        'heartbeat_timeout_seconds': hbTimeout,
      }..removeWhere((key, value) => _settingsData?[key] == value);
      final updated = changes.isEmpty
          ? _settingsData!
          : await AdminApiService.updateSettings(changes);

      if (mounted) {
        setState(() {
          _showSettings(updated);
          _isSaving = false;
          _successMessage = 'Settings saved.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      currentSection: AdminNavSection.settings,
      title: 'Settings',
      onRefresh: _loadSettings,
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const AdminContentSkeleton();
    }

    return SingleChildScrollView(
      padding: adminPageInsets(context),
      child: Align(
        alignment: Alignment.topLeft,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_successMessage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: AdminAlert(
                    error: false,
                    child: Text(_successMessage!),
                  ),
                ),

              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: AdminAlert(error: true, child: Text(_error!)),
                ),

              // Card 1: Print Pricing Configuration
              _buildSectionCard(
                title: 'Pricing',
                children: [
                  AdminFieldRow(
                    children: [
                      _priceField(_rateCtrl, 'Black-and-white (₹/page)'),
                      _priceField(_colorRateCtrl, 'Colour (₹/page)'),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _priceField(_feeCtrl, 'Base fee (₹/order)'),
                ],
              ),
              const SizedBox(height: 12),

              // Card 2: Document & Storage Rules
              _buildSectionCard(
                title: 'Uploads',
                children: [
                  AdminInput(
                    controller: _uploadMbCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Max upload (MB)',
                      hintText: '50',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Card 3: Security & OTP Lifecycles
              _buildSectionCard(
                title: 'Codes & retries',
                children: [
                  AdminFieldRow(
                    children: [
                      AdminInput(
                        controller: _codeRefreshCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Code refresh (hours)',
                          hintText: '24',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      AdminInput(
                        controller: _otpAttemptsCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Verification attempts',
                          hintText: '5',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  AdminFieldRow(
                    children: [
                      AdminInput(
                        controller: _printRetriesCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Print retries',
                          hintText: '2',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      AdminInput(
                        controller: _heartbeatTimeoutCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Heartbeat timeout (seconds)',
                          hintText: '45',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Card 4: Administrator Profile & Mailer Status
              if (_settingsData != null)
                _buildSectionCard(
                  title: 'Email',
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceSubtle,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          _buildDetailRow(
                            'Administrator',
                            _settingsData!['current_admin_email'] ??
                                'Not configured',
                          ),
                          const Divider(height: 16),
                          _buildDetailRow(
                            'Provider',
                            '${_settingsData!['email_provider'] ?? 'Not configured'}${_settingsData!['smtp_host'] == null ? '' : ' (${_settingsData!['smtp_host']})'}',
                          ),
                          const Divider(height: 16),
                          _buildDetailRow(
                            'Sender',
                            _settingsData!['smtp_user'] ?? 'Not configured',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 12),

              const SizedBox(height: 28),

              // Save Button
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  onPressed: _isSaving || _settingsData == null
                      ? null
                      : _handleSave,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: AdminSpinner(size: 18, color: Colors.white),
                        )
                      : const Icon(Icons.save_outlined, size: 20),
                  label: Text(
                    _isSaving ? 'Saving...' : 'Save changes',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }

  Widget _priceField(TextEditingController controller, String label) {
    return AdminInput(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  Widget _buildSectionCard({
    required String title,
    required List<Widget> children,
  }) {
    return AdminSection(title: title, children: children);
  }

  Widget _buildDetailRow(String label, String value) => LayoutBuilder(
    builder: (context, constraints) {
      final caption = Text(
        label,
        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
      );
      final content = Text(
        value,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      );
      if (constraints.maxWidth < 480) {
        return Align(
          alignment: Alignment.centerLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [caption, const SizedBox(height: 6), content],
          ),
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: caption),
          const SizedBox(width: 24),
          Flexible(flex: 2, child: content),
        ],
      );
    },
  );
}
