"""Unit tests for the TED shaping functions (python -m unittest discover legacy/tender-radar/tests)."""
import datetime as dt
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build  # noqa: E402

TODAY = dt.date(2026, 12, 19)


class ShapeTests(unittest.TestCase):
    def test_html_entities_are_unescaped_once(self):
        a = build.shape_award({"publication-number": "1-2026", "winner-name": {"swe": ["Skånes Kran &amp; Entr AB"]},
                               "notice-title": {"eng": "Sweden – Cranes – Lift &amp; hoist"}})
        self.assertEqual(a["w"], "Skånes Kran & Entr AB")
        self.assertEqual(a["t"], "Lift & hoist")

    def test_closed_lot_deadline_is_skipped(self):
        t = build.shape({"publication-number": "2-2026",
                         "deadline-receipt-tender-date-lot": ["2026-12-18+01:00", "2027-01-15+01:00"]}, TODAY)
        self.assertEqual(t["d"], "2027-01-15")

    def test_mixed_currency_lots_are_not_summed(self):
        t = build.shape({"publication-number": "3-2026", "estimated-value-lot": [100, 200],
                         "estimated-value-cur-lot": ["EUR", "SEK"]}, TODAY)
        self.assertIsNone(t["v"])
        self.assertEqual(t["u"], "")

    def test_single_currency_lots_are_summed(self):
        t = build.shape({"publication-number": "4-2026", "estimated-value-lot": [100, 200],
                         "estimated-value-cur-lot": ["DKK", "DKK"]}, TODAY)
        self.assertEqual((t["v"], t["u"]), (300, "DKK"))

    def test_scalar_numeric_fields(self):
        t = build.shape({"publication-number": "5-2026", "estimated-value-lot": 12345.0,
                         "estimated-value-cur-lot": "DKK"}, TODAY)
        self.assertEqual(t["v"], 12345)
        a = build.shape_award({"publication-number": "6-2026", "winner-name": "X A/S",
                               "received-submissions-type-val": "4", "total-value": 10, "total-value-cur": "DKK"})
        self.assertEqual(a["k"], 4)

    def test_build_writes_site_from_fixture(self):
        notices = [{"publication-number": "7-2026", "notice-title": {"eng": "Denmark – Cleaning – Office cleaning"},
                    "buyer-name": {"dan": ["Kommune"]}, "buyer-country": ["DNK"], "publication-date": "2026-12-18+01:00",
                    "deadline-receipt-tender-date-lot": ["2027-01-15+01:00"], "classification-cpv": ["90910000"]}]
        with tempfile.TemporaryDirectory() as d:
            stats = build.build(notices, Path(d), TODAY, [])
            self.assertTrue((Path(d) / "index.html").exists())
            self.assertIn("Office cleaning", (Path(d) / "tenders.json").read_text())
            self.assertIsInstance(stats, dict)


if __name__ == "__main__":
    unittest.main()
