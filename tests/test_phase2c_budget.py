import sys
import unittest
from pathlib import Path
from decimal import Decimal
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src/agent"))
from travel_tools import calculate_budget

class BudgetTests(unittest.TestCase):
    def test_nightly(self):
        r = calculate_budget(1500, 550, 170, hotel_nights=3)
        self.assertEqual(Decimal(r['remaining_usd']), 440)
        self.assertEqual(Decimal(r['hotel_total_usd']), 510)
        self.assertEqual(Decimal(r['total_expenses_usd']), 1060)
    def test_total(self):
        self.assertEqual(Decimal(calculate_budget(1000,350,250)['remaining_usd']),400)
    def test_negative_balance(self):
        self.assertEqual(Decimal(calculate_budget(100,200,0)['remaining_usd']),-100)
    def test_decimal(self):
        self.assertEqual(Decimal(calculate_budget(1,0.1,0.2,hotel_nights=3)['remaining_usd']),Decimal('0.3'))
    def test_invalid_nights(self):
        for n in (0,-1,1.5,True,366):
            with self.assertRaises(ValueError): calculate_budget(100,0,10,hotel_nights=n)
    def test_invalid_amount(self):
        for n in (-1,float('nan'),float('inf'),1000001):
            with self.assertRaises(ValueError): calculate_budget(100,0,n)


    def test_optional_flights_and_nightly_rate(self):
        r1 = calculate_budget(budget=1200, hotel_nightly_rate=100, hotel_nights=3)
        self.assertEqual(r1["hotel_total_usd"], "300")
        self.assertEqual(r1["total_expenses_usd"], "300")
        self.assertEqual(r1["remaining_usd"], "900")
        r2 = calculate_budget(budget=1200, flights=350, hotel_nightly_rate=180, hotel_nights=3)
        self.assertEqual(r2["hotel_total_usd"], "540")
        self.assertEqual(r2["total_expenses_usd"], "890")
        self.assertEqual(r2["remaining_usd"], "310")
