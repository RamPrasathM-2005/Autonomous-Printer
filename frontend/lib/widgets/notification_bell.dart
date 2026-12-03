import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/theme.dart';
import '../models/order_notice.dart';
import '../models/user_profile.dart';
import '../screens/otp_release_screen.dart';
import '../services/customer_auth_service.dart';
import '../services/session_store.dart';

/// Nav-bar bell listing the customer's order notices: payment confirmed with
/// the release code, print complete, and cancelled or failed orders with the
/// refund state.
class NotificationBell extends StatefulWidget {
  final UserProfile user;

  /// Injected in tests; defaults to the signed-in customer's notices.
  final Future<List<OrderNotice>> Function()? loadNotices;

  const NotificationBell({super.key, required this.user, this.loadNotices});

  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell> {
  // Polling is light: one small request per minute while a screen shows the bell.
  static const _pollInterval = Duration(minutes: 1);

  List<OrderNotice> _notices = const [];
  Timer? _timer;
  bool _loading = false;

  // Only the last-seen time is stored on the device, never codes.
  String get _seenKey => 'order-notices-seen:${widget.user.id}';

  DateTime? get _seenAt {
    final value = SessionStore.read(_seenKey);
    return value == null ? null : DateTime.tryParse(value)?.toUtc();
  }

  int get _unread {
    final seen = _seenAt;
    if (seen == null) return _notices.length;
    return _notices.where((notice) => notice.at.isAfter(seen)).length;
  }

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(_pollInterval, (_) => _load());
  }

  @override
  void didUpdateWidget(NotificationBell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user.id != widget.user.id) {
      _notices = const [];
      _load();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    // Skip overlapping polls when a request is slow.
    if (_loading) return;
    _loading = true;
    try {
      final loader =
          widget.loadNotices ?? CustomerAuthService().fetchOrderNotices;
      final notices = await loader();
      if (mounted) setState(() => _notices = notices);
    } catch (_) {
      // Keep the last list; the bell is not worth an error banner.
    } finally {
      _loading = false;
    }
  }

  Future<void> _markSeen() async {
    if (_notices.isEmpty) return;
    final latest = _notices
        .map((notice) => notice.at)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    await SessionStore.write(_seenKey, latest.toIso8601String());
    if (mounted) setState(() {});
  }

  void _open(OrderNotice notice) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OtpReleaseScreen(orderId: notice.orderId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unread = _unread;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: MenuAnchor(
        alignmentOffset: const Offset(-240, 6),
        style: MenuStyle(
          backgroundColor: const WidgetStatePropertyAll(AppTheme.surfaceWhite),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: 6),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: AppTheme.border),
            ),
          ),
        ),
        onOpen: _markSeen,
        menuChildren: _notices.isEmpty
            ? const [
                SizedBox(
                  width: 280,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Text(
                      'No notifications',
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                    ),
                  ),
                ),
              ]
            : [for (final notice in _notices) _NoticeTile(notice, _open)],
        builder: (context, controller, _) => IconButton(
          tooltip: 'Notifications',
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          style: IconButton.styleFrom(
            backgroundColor: const Color(0xFFF3F4F6),
            minimumSize: const Size(36, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: Badge(
            isLabelVisible: unread > 0,
            label: Text(unread > 9 ? '9+' : '$unread'),
            backgroundColor: AppTheme.danger,
            child: const Icon(
              Icons.notifications_none_rounded,
              size: 20,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _NoticeTile extends StatelessWidget {
  final OrderNotice notice;
  final void Function(OrderNotice) onOpen;

  const _NoticeTile(this.notice, this.onOpen);

  @override
  Widget build(BuildContext context) {
    final detail = notice.detail;
    return MenuItemButton(
      onPressed: () => onOpen(notice),
      leadingIcon: Icon(
        notice.isProblem
            ? Icons.cancel_outlined
            : notice.isPayment
            ? Icons.check_circle_outline_rounded
            : Icons.print_outlined,
        size: 18,
        color: notice.isProblem
            ? AppTheme.danger
            : notice.isPayment
            ? AppTheme.primary
            : AppTheme.success,
      ),
      child: SizedBox(
        width: 230,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      notice.title,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    DateFormat('d MMM, h:mm a').format(notice.at.toLocal()),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
              if (detail.isNotEmpty)
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
