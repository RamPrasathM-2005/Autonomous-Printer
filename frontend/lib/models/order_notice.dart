/// One customer order notice, mirroring the two order emails.
class OrderNotice {
  final String id;
  final String orderId;
  final String kind; // PAYMENT_CONFIRMED or PRINT_COMPLETE
  final String title;
  final String? document;
  final String? code;
  final DateTime at;

  const OrderNotice({
    required this.id,
    required this.orderId,
    required this.kind,
    required this.title,
    required this.at,
    this.document,
    this.code,
  });

  bool get isPayment => kind == 'PAYMENT_CONFIRMED';

  /// Compact second line: the code first when there is one, then the file name.
  String get detail => [
    if (code != null) 'Code $code',
    if (document != null && document!.isNotEmpty) document!,
  ].join(' · ');

  factory OrderNotice.fromJson(Map<String, dynamic> json) => OrderNotice(
    id: json['id'] as String,
    orderId: json['orderId'] as String,
    kind: json['kind'] as String,
    title: json['title'] as String,
    document: json['document'] as String?,
    code: json['code'] as String?,
    at: DateTime.parse(json['at'] as String).toUtc(),
  );
}
