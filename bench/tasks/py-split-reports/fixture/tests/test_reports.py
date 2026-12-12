import pathlib
import unittest

from reports import build_report, parse_csv, summarize

SAMPLE = (pathlib.Path(__file__).parent.parent / "samples" / "q1.csv").read_text()


class ReportsTest(unittest.TestCase):
    def test_summary_order(self):
        self.assertEqual([k for k, _, _ in summarize(parse_csv(SAMPLE))], ["North", "South", "East"])

    def test_markdown_total(self):
        self.assertIn("| **Total** | **208** | **26,750.50** |", build_report(SAMPLE, fmt="markdown"))

    def test_bad_units(self):
        with self.assertRaisesRegex(ValueError, "line 3"):
            parse_csv("region,product,units,revenue\nA,B,1,2\nA,B,x,2")


if __name__ == "__main__":
    unittest.main()
