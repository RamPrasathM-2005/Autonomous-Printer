# Checkout motion

The Flutter implementation in `frontend/lib/widgets/checkout_motion.dart` adapts the interaction geometry of Bencho Slide to confirm (https://bencho.dev/blocks/slide-confirm), reviewed from the local MIT source snapshot. See BENCHO_LICENSE.txt. The website itself was unavailable through the web reader during this change.

Achuppori uses a pale blue track and deep blue capsule. Pointer movement directly controls travel and its continuous fill. A release below 92% returns home over 320ms. Completing the gesture settles at the end over 240ms, then expands the same handle left over 380ms with a shared offset/width calculation. Checkout begins after this transition; it does not indicate a successful payment. Reduced motion skips the transition. Keyboard and assistive activation invoke the same guarded action.

The existing server checkout, verification, ownership and printer checks remain authoritative. Preparing, provider checkout, verification, reconciliation and cancellation labels correspond to their operations. No payment calls originate from rendering, and overlapping gestures are ignored until the callback resolves.

Local widget tests cover partial/complete/cancelled gestures, duplicate submission, keyboard, disabled state, fixed-edge expansion, blocking overlay, narrow/wide layouts, and existing receipt/OTP gating. Provider checkout on real mobile browsers and live transactions still need device testing; local tests do not certify those boundaries.
