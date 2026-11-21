from app.core.financial import FinancialCalculator


def test_tax_exclusive_calculation():
    # 100.00 at 18.00% GST (1800 basis points) -> Base 100.00 (10000 cents), Tax 18.00 (1800 cents), Total 118.00 (11800 cents)
    calc = FinancialCalculator.calculate_item_tax(
        unit_price_cents=10000,
        tax_rate_basis_points=1800,
        tax_inclusive=False,
    )
    assert calc.base_price_cents == 10000
    assert calc.tax_cents == 1800
    assert calc.total_cents == 11800


def test_tax_inclusive_calculation():
    # 118.00 at 18.00% GST -> Base 100.00, Tax 18.00, Total 118.00
    calc = FinancialCalculator.calculate_item_tax(
        unit_price_cents=11800,
        tax_rate_basis_points=1800,
        tax_inclusive=True,
    )
    assert calc.base_price_cents == 10000
    assert calc.tax_cents == 1800
    assert calc.total_cents == 11800


def test_zero_tax_rate():
    calc = FinancialCalculator.calculate_item_tax(
        unit_price_cents=5000,
        tax_rate_basis_points=0,
        tax_inclusive=True,
    )
    assert calc.base_price_cents == 5000
    assert calc.tax_cents == 0
    assert calc.total_cents == 5000


def test_invoice_totals_with_discounts():
    items = [
        {
            "quantity": 2,
            "unit_price_cents": 10000,  # 100.00 each
            "tax_rate_basis_points": 1800,
            "tax_inclusive": False,
            "discount_cents": 1000,  # 10.00 off
        },
        {
            "quantity": 1,
            "unit_price_cents": 5900,  # 59.00 tax inclusive at 18% -> 50.00 base, 9.00 tax
            "tax_rate_basis_points": 1800,
            "tax_inclusive": True,
            "discount_cents": 0,
        },
    ]

    totals = FinancialCalculator.recalculate_invoice_totals(
        items=items,
        cash_discount_cents=500,  # Additional 5.00 bill-level discount
    )

    # Item 1: base 20000, tax 3600
    # Item 2: base 5000, tax 900
    # Subtotal base = 25000 cents (₹250.00)
    # Total tax = 4500 cents (₹45.00)
    # Total discount = 1000 (item) + 500 (cash) = 1500 cents (₹15.00)
    # Grand total = 25000 + 4500 - 500 (cash discount) = 29000 cents (₹290.00)
    assert totals["subtotal_cents"] == 25000
    assert totals["tax_cents"] == 4500
    assert totals["discount_cents"] == 1500
    assert totals["total_cents"] == 29000
