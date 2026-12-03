/// One customer order notice shown in the nav-bar bell.
class OrderNotice {
  final String id;
  final String orderId;
  // PAYMENT_CONFIRMED, PRINT_COMPLETE, ORDER_CANCELLED or PRINT_FAILED.
  final String kind;
  final String title;
  final String? document;
  final String? code;
  // Refund state for cancelled or failed orders.
  final String? note;
  final DateTime at;

  const OrderNotice({
    required this.id,
    required this.orderId,
    required this.kind,
    required this.title,
    required this.at,
    this.document,
    this.code,
    this.note,
  });

  bool get isPayment => kind == 'PAYMENT_CONFIRMED';
  bool get isProblem => kind == 'ORDER_CANCELLED' || kind == 'PRINT_FAILED';

  /// Compact second line: the code or refund state first, then the file name.
  String get detail => [
    if (code != null) 'Code $code',
    if (note != null && note!.isNotEmpty) note!,
    if (document != null && document!.isNotEmpty) document!,
  ].join(' · ');

  factory OrderNotice.fromJson(Map<String, dynamic> json) => OrderNotice(
    id: json['id'] as String,
    orderId: json['orderId'] as String,
    kind: json['kind'] as String,
    title: json['title'] as String,
    document: json['document'] as String?,
    code: json['code'] as String?,
    note: json['note'] as String?,
    at: DateTime.parse(json['at'] as String).toUtc(),
  );
}
