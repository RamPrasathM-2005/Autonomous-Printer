import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/admin_auth_service.dart';

/// Covers all protected admin routes, even when a dialog is on top.
class AdminSessionGuard extends StatefulWidget {
  const AdminSessionGuard({super.key, required this.child});
  final Widget child;

  @override
  State<AdminSessionGuard> createState() => _AdminSessionGuardState();
}

class _AdminSessionGuardState extends State<AdminSessionGuard>
    with WidgetsBindingObserver {
  Timer? _deadline;
  Timer? _identityCheck;
  static bool _redirectPending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AdminAuthService.sessionEnded.addListener(_signIn);
    _schedule();
    // A server-side revocation may precede the absolute session deadline.
    _identityCheck = Timer.periodic(const Duration(minutes: 2), (_) {
      if (ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(AdminAuthService.currentAdmin());
      }
    });
  }

  void _schedule() {
    _deadline?.cancel();
    if (AdminAuthService.expired) {
      AdminAuthService.expire();
      _signIn();
      return;
    }
    final end = AdminAuthService.sessionDeadline;
    if (end != null) {
      _deadline = Timer(end.difference(DateTime.now()), () {
        if (AdminAuthService.sessionDeadline == end) {
          AdminAuthService.expire();
        } else {
          _schedule();
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Background tabs may suspend timers. Check the clock before any new work.
    _schedule();
    if (!AdminAuthService.expired &&
        ModalRoute.of(context)?.isCurrent == true) {
      unawaited(AdminAuthService.currentAdmin());
    }
  }

  void _signIn() {
    // Two routes can briefly coexist during navigation. Redirect only once.
    if (_redirectPending) return;
    _redirectPending = true;
    scheduleMicrotask(() {
      _redirectPending = false;
      if (!mounted || !AdminAuthService.expired) return;
      Navigator.of(context)
          .pushNamedAndRemoveUntil('/admin/login', (_) => false);
    });
  }

  @override
  void dispose() {
    _deadline?.cancel();
    _identityCheck?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    AdminAuthService.sessionEnded.removeListener(_signIn);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
