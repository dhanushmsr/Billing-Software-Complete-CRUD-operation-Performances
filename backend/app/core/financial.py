"""
Backend Precision Financial Calculator.
Enforces integer-only arithmetic (minor units/cents) and basis points for tax rates.
Zero floating-point numbers are used in financial calculations to eliminate rounding drift.
"""
from typing import List, Dict, Any
from dataclasses import dataclass


@dataclass(frozen=True)
class ItemTaxCalculation:
    base_price_cents: int
    tax_cents: int
    total_cents: int


class FinancialCalculator:
    @staticmethod
    def calculate_item_tax(
        unit_price_cents: int,
        tax_rate_basis_points: int,
        tax_inclusive: bool = True,
    ) -> ItemTaxCalculation:
        """
        Calculates unit base price, tax in cents, and total in cents.
        tax_rate_basis_points: 1800 represents 18.00%
        """
        if tax_rate_basis_points <= 0 or unit_price_cents <= 0:
            return ItemTaxCalculation(
                base_price_cents=unit_price_cents,
                tax_cents=0,
                total_cents=unit_price_cents,
            )

        if tax_inclusive:
            # base = (unit_price * 10000) / (10000 + tax_rate_bp)
            # Round half up: add (denominator // 2) before integer division
            denominator = 10000 + tax_rate_basis_points
            numerator = unit_price_cents * 10000
            base_price = (numerator + (denominator // 2)) // denominator
            tax = unit_price_cents - base_price
            return ItemTaxCalculation(
                base_price_cents=base_price,
                tax_cents=tax,
                total_cents=unit_price_cents,
            )
        else:
            # tax_exclusive: tax = (unit_price * tax_rate_bp) / 10000
            tax = (unit_price_cents * tax_rate_basis_points + 5000) // 10000
            return ItemTaxCalculation(
                base_price_cents=unit_price_cents,
                tax_cents=tax,
                total_cents=unit_price_cents + tax,
            )

    @staticmethod
    def recalculate_invoice_totals(
        items: List[Dict[str, Any]],
        cash_discount_cents: int = 0,
    ) -> Dict[str, int]:
        """
        Strict server-side recalculation of invoice totals.
        Never trusts client totals.
        """
        subtotal_cents = 0
        total_tax_cents = 0
        total_item_discount_cents = 0

        verified_items = []
        for item in items:
            qty = max(1, int(item.get("quantity", 1)))
            unit_price_cents = max(0, int(item.get("unit_price_cents", 0)))
            tax_rate_bp = max(0, int(item.get("tax_rate_basis_points", 0)))
            tax_inclusive = bool(item.get("tax_inclusive", True))
            item_discount_cents = max(0, int(item.get("discount_cents", 0)))

            tax_calc = FinancialCalculator.calculate_item_tax(
                unit_price_cents=unit_price_cents,
                tax_rate_basis_points=tax_rate_bp,
                tax_inclusive=tax_inclusive,
            )

            line_base_cents = tax_calc.base_price_cents * qty
            line_tax_cents = tax_calc.tax_cents * qty
            line_gross_cents = tax_calc.total_cents * qty
            line_total_cents = max(0, line_gross_cents - item_discount_cents)

            subtotal_cents += line_base_cents
            total_tax_cents += line_tax_cents
            total_item_discount_cents += item_discount_cents

        total_discount_cents = total_item_discount_cents + max(0, cash_discount_cents)
        grand_total_cents = max(0, subtotal_cents + total_tax_cents - max(0, cash_discount_cents))

        return {
            "subtotal_cents": subtotal_cents,
            "tax_cents": total_tax_cents,
            "discount_cents": total_discount_cents,
            "total_cents": grand_total_cents,
        }
