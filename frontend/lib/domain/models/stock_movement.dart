class StockMovement {
  final String id;
  final String productId;
  final String movementType;
  final int quantityChange;
  final int quantityAfter;
  final String referenceId;
  final String notes;
  final DateTime createdAt;

  StockMovement({
    required this.id,
    required this.productId,
    required this.movementType,
    required this.quantityChange,
    required this.quantityAfter,
    this.referenceId = '',
    this.notes = '',
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'product_id': productId,
      'movement_type': movementType,
      'quantity_change': quantityChange,
      'quantity_after': quantityAfter,
      'reference_id': referenceId,
      'notes': notes,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory StockMovement.fromMap(Map<String, dynamic> map) {
    return StockMovement(
      id: map['id'] as String,
      productId: map['product_id'] as String,
      movementType: map['movement_type'] as String,
      quantityChange: (map['quantity_change'] as num?)?.toInt() ?? 0,
      quantityAfter: (map['quantity_after'] as num?)?.toInt() ?? 0,
      referenceId: map['reference_id'] as String? ?? '',
      notes: map['notes'] as String? ?? '',
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ?? DateTime.now(),
    );
  }
}
