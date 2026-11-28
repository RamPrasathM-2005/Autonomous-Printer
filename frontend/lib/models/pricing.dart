class PrintPricing {
  final double monochromeRate;
  final double colorRate;
  final double baseFee;
  const PrintPricing({
    required this.monochromeRate,
    required this.colorRate,
    required this.baseFee,
  });
  factory PrintPricing.fromJson(Map<String, dynamic> json) => PrintPricing(
    monochromeRate: (json['per_page_rate'] as num).toDouble(),
    colorRate: (json['color_rate'] as num).toDouble(),
    baseFee: (json['base_fee'] as num).toDouble(),
  );
  double rate(bool color) => color ? colorRate : monochromeRate;
}
