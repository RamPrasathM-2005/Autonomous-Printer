import '../widgets/payment_notice.dart';
import '../config/order_limits.dart';
import '../widgets/checkout_motion.dart';
import '../widgets/app_scaffold.dart';
import '../widgets/real_document_preview.dart';
import 'document_editor_screen.dart';
import '../widgets/help_action.dart';

import 'package:flutter/material.dart';

import '../config/theme.dart';
import '../models/document.dart';
import '../models/order.dart';
import '../services/api_error.dart';
import '../services/api_service.dart';
import '../services/order_recovery_service.dart';
import '../services/razorpay_web_service.dart';
import 'otp_release_screen.dart';
import 'print_progress_screen.dart';
import 'upload_screen.dart';
import '../widgets/ui_state.dart';
import '../services/customer_auth_service.dart';
import '../widgets/auth_dialog.dart';
import '../widgets/user_action.dart';
import '../widgets/department_picker.dart';
import '../config/api_config.dart';
import '../models/print_server.dart';

class OrderSummaryScreen extends StatefulWidget {
  final PrintOrder? order;
  final List<DocumentPrintConfig> configs;
  final UploadedDocument primaryDocument;
  final Future<List<PrintServer>> Function()? loadStations;
  final Future<List<Map<String, dynamic>>> Function()? loadDepartments;

  const OrderSummaryScreen({
    super.key,
    this.order,
    required this.configs,
    required this.primaryDocument,
    this.loadStations,
    this.loadDepartments,
  });

  @override
  State<OrderSummaryScreen> createState() => _OrderSummaryScreenState();
}

class _OrderSummaryScreenState extends State<OrderSummaryScreen> {
  final ApiService _api = ApiService();

  late List<DocumentPrintConfig> _configs;
  bool _filesExpanded = true;
  PrintOrder? _currentOrder;
  bool _busy = false;
  bool _allowCheckout = true;
  String _busyLabel = 'Preparing checkout';
  String? _message;
  PaymentNoticeKind _notice = PaymentNoticeKind.update;

  List<Map<String, dynamic>> _departments = [];
  List<PrintServer> _stations = [];
  String? _departmentKey;
  bool _loadingStations = true;
  bool _stationsFailed = false;
  int _stationRequest = 0;

  bool get _orderColour => _configs.any((c) => c.isColor);
  bool get _orderDuplex => _configs.any((c) => c.sides != 'one-sided');

  List<DepartmentOption> get _departmentOptions => buildDepartmentOptions(
    departments: _departments,
    stations: _stations,
    colour: _orderColour,
    duplex: _orderDuplex,
    preferredStationId: ApiConfig.selectedStationId,
  );

  DepartmentOption? get _selectedDepartment {
    final options = _departmentOptions;
    if (_currentOrder != null) {
      return options
          .where((o) => o.stationIds.contains(_currentOrder!.printServerId))
          .firstOrNull;
    }
    return options.where((o) => o.key == _departmentKey).firstOrNull;
  }

  bool get _departmentReady =>
      _currentOrder != null || _selectedDepartment?.station != null;

  Future<void> _loadStations() async {
    final request = ++_stationRequest;
    setState(() {
      _loadingStations = _stations.isEmpty;
      _stationsFailed = false;
    });
    try {
      final results = await Future.wait<Object>([
        widget.loadDepartments?.call() ?? _api.fetchDepartments(),
        widget.loadStations?.call() ?? _api.fetchPrintServers(),
      ]);
      if (!mounted || request != _stationRequest) return;
      setState(() {
        _departments = results[0] as List<Map<String, dynamic>>;
        _stations = results[1] as List<PrintServer>;
        _loadingStations = false;
        final options = _departmentOptions;
        if (!options.any((o) => o.key == _departmentKey)) {
          // The front-page department choice comes first.
          final chosen = 'd${ApiConfig.selectedDepartmentId}';
          final preferred = ApiConfig.selectedStationId;
          _departmentKey =
              options.where((o) => o.key == chosen).firstOrNull?.key ??
              options
                  .where((o) => o.stationIds.contains(preferred))
                  .firstOrNull
                  ?.key ??
              (options.length == 1 ? options.first.key : null);
        }
      });
    } catch (_) {
      if (!mounted || request != _stationRequest) return;
      setState(() {
        _loadingStations = false;
        _stationsFailed = _stations.isEmpty;
      });
    }
  }

  String? get _fileLimitError =>
      _currentOrder == null && _configs.length > maxOrderFiles
      ? orderFileLimitMessage
      : null;

  @override
  void initState() {
    super.initState();
    _configs = widget.configs.map((c) => c.copyWith()).toList();
    _currentOrder = widget.order;
    _loadStations();
    if (_currentOrder != null) {
      final s = _currentOrder!.status.toUpperCase();
      if (s == 'COMPLETED' || s == 'SUCCESS') {
        OrderRecoveryService().markCompleted(_currentOrder!.id);
      } else if (['WAITING_FOR_OTP', 'PAID', 'JOB_QUEUED'].contains(s)) {
        OrderRecoveryService().setActiveOrder(
          _currentOrder!.id,
          stage: 'WAITING_FOR_OTP',
        );
      } else if (['PRINTING', 'RELEASED'].contains(s)) {
        OrderRecoveryService().updateActiveStage('PRINTING');
      } else {
        OrderRecoveryService().setActiveOrder(
          _currentOrder!.id,
          stage: 'UNPAID',
        );
      }
    }
  }

  int get _totalCalculatedPages =>
      _configs.fold(0, (sum, c) => sum + (c.calculatedPages * c.copies));

  double get _totalEstimatedTotal =>
      _configs.fold(0.0, (sum, c) => sum + c.estimatedCost) +
      (_configs.first.pricing?.baseFee ?? 0);

  Future<PrintOrder> _ensureOrderCreated() async {
    if (_currentOrder != null) return _currentOrder!;

    final primary = _configs.first;
    final primarySettings = PrintSettings(
      copies: primary.copies,
      colour: primary.isColor,
      sides: primary.sides,
      paperSize: primary.paperSize,
      orientation: primary.orientation,
      pageRange: primary.isCustomRange && primary.customRange.trim().isNotEmpty
          ? primary.customRange.trim()
          : primary.rangeOption,
    );

    final List<Map<String, dynamic>> itemsPayload = _configs.map((c) {
      final pr = (c.isCustomRange && c.customRange.trim().isNotEmpty)
          ? c.customRange.trim()
          : c.rangeOption;
      return {
        'document_id': c.document.id,
        'sourceCategory': c.document.sourceCategory,
        'settings': {
          'copies': c.copies,
          'colour': c.isColor,
          'sides': c.sides,
          'paper_size': c.paperSize,
          'orientation': c.orientation,
          'page_range': pr,
        },
      };
    }).toList();

    final station = _selectedDepartment?.station;
    if (station == null) {
      throw StateError('No department selected');
    }
    final order = await _api.createOrder(
      documentId: primary.document.id,
      printServerId: station.id,
      printSettings: primarySettings,
      items: itemsPayload,
    );

    _currentOrder = order;
    OrderRecoveryService().setActiveOrder(order.id, stage: 'UNPAID');
    return order;
  }

  Future<void> _proceedToPayment() async {
    if (_fileLimitError != null || !_departmentReady) return;
    final auth = CustomerAuthService();
    if (!auth.isLoggedIn) {
      final user = await AuthDialog.show(context);
      if (user == null || !mounted) return;
    }

    if (_busy) return;
    setState(() {
      _busy = true;
      _busyLabel = 'Preparing checkout';
      _message = null;
      _notice = PaymentNoticeKind.update;
    });

    var checkoutOpened = false;
    try {
      final displayedAmount = _currentOrder?.amount ?? _totalEstimatedTotal;
      final order = await _ensureOrderCreated();
      if (!mounted) return;
      if ((displayedAmount * 100).round() != (order.amount * 100).round()) {
        setState(
          () => _message =
              'The price changed. Review the new total before paying.',
        );
        return;
      }
      final payment = await _api.createPaymentOrder(order.id);
      checkoutOpened = true;

      if (!mounted) return;

      setState(() => _busyLabel = 'Complete payment in Razorpay');
      final result = await RazorpayWebService.openCheckout(
        keyId: payment.keyId,
        orderId: payment.razorpayOrderId,
        amount: payment.amount,
      );

      if (!result.success) {
        if (!mounted) return;
        _busy = false;
        await _checkPaymentStatus(checkoutMessage: result.errorMessage);
        return;
      }
      if (mounted) setState(() => _busyLabel = 'Verifying payment');
      await _api.verifyPayment(
        orderId: order.id,
        razorpayOrderId: result.razorpayOrderId,
        razorpayPaymentId: result.razorpayPaymentId,
        razorpaySignature: result.razorpaySignature,
      );

      if (!mounted) return;
      _busy = false;
      await _checkPaymentStatus(paymentId: result.razorpayPaymentId);
    } catch (e) {
      if (!mounted) return;
      if (checkoutOpened ||
          (e is ApiError &&
              const {
                'PAYMENT_ALREADY_CONFIRMED',
                'PAYMENT_PROCESSING',
                'INVALID_STATE',
              }.contains(e.code))) {
        _busy = false;
        await _checkPaymentStatus();
      } else {
        // Printer availability may have changed; refresh the department list.
        if (_currentOrder == null) _loadStations();
        setState(() {
          _notice = PaymentNoticeKind.unavailable;
          _message = userError(
            e,
            fallback: 'Checkout could not open. Try again shortly.',
          );
          if (e is ApiError && e.code == 'GATEWAY_UNAVAILABLE') {
            _allowCheckout = false;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkPaymentStatus({
    String? paymentId,
    String? checkoutMessage,
  }) async {
    if (_currentOrder == null || _busy) return;
    _busyLabel = 'Checking payment';
    setState(() {
      _busy = true;
      _message = null;
      _notice = PaymentNoticeKind.update;
    });

    try {
      final result = await _api.reconcilePayment(_currentOrder!.id);
      final order = await _api.getOrder(_currentOrder!.id);

      if (!mounted) return;

      _notice = PaymentNoticeKind.fromStatus(result['status']);
      _allowCheckout =
          canStartCheckout(result) && order.status.toUpperCase() == 'CREATED';
      final s = order.status.toUpperCase();
      if (['WAITING_FOR_OTP', 'PAID', 'JOB_QUEUED'].contains(s)) {
        OrderRecoveryService().setActiveOrder(
          order.id,
          stage: 'WAITING_FOR_OTP',
        );
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => OtpReleaseScreen(
              orderId: order.id,
              order: order,
              paymentId: paymentId,
              configs: _configs,
              documents: _configs.map((c) => c.document).toList(),
            ),
          ),
        );
      } else if (['PRINTING', 'RELEASED'].contains(s)) {
        OrderRecoveryService().updateActiveStage('PRINTING');
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => PrintProgressScreen(
              orderId: order.id,
              otp: '',
              printServerId: order.printServerId,
            ),
          ),
        );
      } else if (['COMPLETED', 'SUCCESS'].contains(s)) {
        OrderRecoveryService().markCompleted(order.id);
        if (!mounted) return;
        setState(() {
          _currentOrder = order;
          _message = 'This order has already completed printing.';
        });
      } else {
        setState(
          () => _message = order.status == 'CREATED'
              ? paymentStatusMessage(result, checkoutMessage: checkoutMessage)
              : order.statusLabel,
        );
      }
    } catch (e) {
      if (mounted) {
        _allowCheckout = false;
        _notice = PaymentNoticeKind.unknown;
        setState(
          () => _message = userError(
            e,
            fallback: 'Unable to check payment status. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleCancelOrder() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Order?'),
        content: const Text('Cancel this order?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep Order'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Cancel Order'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _busyLabel = 'Cancelling order';
    });
    try {
      if (_currentOrder != null) {
        await _api.cancelOrder(_currentOrder!.id);
      }
      OrderRecoveryService().clearActiveOrder();
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const UploadScreen()),
        (route) => false,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _notice = PaymentNoticeKind.update;
          _message = userError(
            e,
            fallback: 'Could not cancel order. Please try again.',
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final finalAmount = _currentOrder != null
        ? '₹${_currentOrder!.amount.toStringAsFixed(2)}'
        : '₹${_totalEstimatedTotal.toStringAsFixed(2)}';

    if (_currentOrder != null &&
        [
          'COMPLETED',
          'SUCCESS',
        ].contains(_currentOrder!.status.toUpperCase())) {
      return AppScaffold(
        appBar: AppBar(
          actions: const [HelpAction(), UserAction()],
          title: const Text('Order Summary'),
        ),
        body: Center(
          child: UiSuccessView(
            title: 'Order Completed',
            message: 'This order has already been completed.',
            actionLabel: 'Print Another Document',
            onAction: () {
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (_) => const UploadScreen()),
                (route) => false,
              );
            },
          ),
        ),
      );
    }

    return CheckoutOverlay(
      busy: _busy,
      label: _busyLabel,
      child: AppScaffold(
        appBar: AppBar(
          actions: const [HelpAction(), UserAction()],
          title: const Text(
            'Order Summary',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 18),
          ),
          backgroundColor: AppTheme.surfaceWhite,
          elevation: 0,
          bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(height: 1, color: AppTheme.border),
          ),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Review Your Order',
                      textAlign: TextAlign.center,
                      style: AppTheme.userHeading,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildDocumentItemsList(),
                  const SizedBox(height: 24),
                  const Text(
                    'Order Summary',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  _buildSummaryPanel(finalAmount),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool get _canEdit => !_busy && _currentOrder == null;

  Future<void> _editDocument(int index) async {
    final updated = await Navigator.push<DocumentPrintConfig>(
      context,
      MaterialPageRoute(
        builder: (_) => DocumentEditorScreen(initialConfig: _configs[index]),
      ),
    );
    if (updated != null && mounted) setState(() => _configs[index] = updated);
  }

  void _preview(DocumentPrintConfig config) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: SizedBox(
          width: 780,
          height: MediaQuery.sizeOf(context).height * 0.85,
          child: Column(
            children: [
              ListTile(
                title: Text(
                  config.document.filename,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: 'Close preview',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: RealDocumentPreview(
                    document: config.document,
                    selectedPages: config.previewPages,
                    isLandscape: config.orientation == 'landscape',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDocumentItemsList() {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            color: AppTheme.surfaceSubtle,
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Uploaded Files',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: _filesExpanded ? 'Collapse files' : 'Expand files',
                  onPressed: () =>
                      setState(() => _filesExpanded = !_filesExpanded),
                  icon: Icon(
                    _filesExpanded ? Icons.expand_less : Icons.expand_more,
                  ),
                ),
              ],
            ),
          ),
          if (_filesExpanded)
            ...List.generate(
              _configs.length,
              (index) => _buildDocumentRow(index),
            ),
        ],
      ),
    );
  }

  Widget _buildDocumentRow(int index) {
    final c = _configs[index];
    final billedItems = _currentOrder?.receiptItems;
    final lineAmount =
        billedItems != null && billedItems.length == _configs.length
        ? billedItems[index].amount
        : c.estimatedCost.toStringAsFixed(2);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 56,
                height: 76,
                child: IgnorePointer(
                  child: RealDocumentPreview(
                    document: c.document,
                    isLandscape: c.orientation == 'landscape',
                    isThumbnail: true,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.document.filename,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${c.document.pages} ${c.document.pages == 1 ? 'page' : 'pages'}',
                      style: const TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${c.copies} ${c.copies == 1 ? 'copy' : 'copies'} \u00b7 ${c.colorDescription} \u00b7 ${c.sidesDescription} \u00b7 ${c.paperSize}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    Text(
                      c.pageRangeDescription,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '₹$lineAmount',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: 'Edit file settings',
                onPressed: _canEdit ? () => _editDocument(index) : null,
                icon: const Icon(Icons.edit_outlined, size: 19),
              ),
              IconButton(
                tooltip: 'Preview file',
                onPressed: () => _preview(c),
                icon: const Icon(Icons.open_in_full, size: 19),
              ),
              IconButton(
                tooltip: 'Remove file',
                onPressed: _canEdit && _configs.length > 1
                    ? () => setState(() => _configs.removeAt(index))
                    : null,
                icon: const Icon(Icons.delete_outline, size: 19),
                color: AppTheme.danger,
                disabledColor: AppTheme.textMuted,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryPanel(String amount) {
    final baseFee =
        _currentOrder?.printSettings.baseFee ??
        _configs.first.pricing?.baseFee ??
        0;
    final printingSubtotal =
        (_currentOrder?.amount ?? _totalEstimatedTotal) - baseFee;
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
        boxShadow: AppTheme.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Order Summary',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppTheme.border),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _summaryLine('Total Files', '${_configs.length}'),
                _summaryLine('Total Pages', '$_totalCalculatedPages'),
                _summaryLine(
                  'Printing',
                  '₹${printingSubtotal.toStringAsFixed(2)}',
                ),
                _summaryLine('Service fee', '₹${baseFee.toStringAsFixed(2)}'),
                const SizedBox(height: 12),
                const Divider(height: 1, color: AppTheme.border),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Grand Total',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          amount,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                            letterSpacing: -0.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                if (_fileLimitError != null || _message != null) ...[
                  const SizedBox(height: 14),
                  PaymentNotice(
                    kind: _notice,
                    message: _fileLimitError ?? _message!,
                  ),
                ],

                const SizedBox(height: 18),

                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: AppTheme.primary,
                      backgroundColor: AppTheme.surfaceLight,
                    ),
                  ),

                if (_currentOrder != null &&
                    [
                      'COMPLETED',
                      'SUCCESS',
                    ].contains(_currentOrder!.status.toUpperCase()))
                  FilledButton(
                    onPressed: () {
                      OrderRecoveryService().printAgain();
                      if (!mounted) return;
                      Navigator.pushAndRemoveUntil(
                        context,
                        MaterialPageRoute(builder: (_) => const UploadScreen()),
                        (route) => false,
                      );
                    },
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      backgroundColor: AppTheme.success,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.refresh_rounded, size: 20),
                        SizedBox(width: 8),
                        Text(
                          'Print Again',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  )
                else ...[
                  if (_currentOrder == null || _selectedDepartment != null) ...[
                    DepartmentPicker(
                      options: _departmentOptions,
                      selectedKey: _selectedDepartment?.key,
                      loading: _loadingStations,
                      loadFailed: _stationsFailed,
                      onRetry: _loadStations,
                      onChanged: _currentOrder == null
                          ? (key) => setState(() => _departmentKey = key)
                          : null,
                    ),
                    const SizedBox(height: 16),
                  ],
                  SlideToPay(
                    enabled:
                        !_busy &&
                        _allowCheckout &&
                        _fileLimitError == null &&
                        _departmentReady,
                    onConfirm: _proceedToPayment,
                  ),

                  if (_currentOrder != null) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _busy ? null : _checkPaymentStatus,
                      child: const Text(
                        'Check payment status',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  if (_currentOrder != null)
                    TextButton.icon(
                      onPressed: _busy ? null : _handleCancelOrder,
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: AppTheme.danger,
                      ),
                      label: const Text(
                        'Cancel Order',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.danger,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
