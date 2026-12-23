import unittest

from textutils import parse_duration, slugify


class SlugifyTest(unittest.TestCase):
    def test_accents_and_punctuation(self):
        self.assertEqual(slugify("Crème Brûlée & Co!"), "creme-brulee-co")

    def test_separator(self):
        self.assertEqual(slugify("Hello World", separator="_"), "hello_world")

    def test_max_length_has_no_trailing_separator(self):
        self.assertEqual(slugify("hello world again", max_length=6), "hello")


class ParseDurationTest(unittest.TestCase):
    def test_values(self):
        self.assertEqual(parse_duration("1h30m"), 5400)
        self.assertEqual(parse_duration("2d 4h"), 187200)
        self.assertEqual(parse_duration("90S"), 90)

    def test_invalid(self):
        for bad in ["", "   ", "30m1h", "1h1h", "5x", "h"]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                parse_duration(bad)


if __name__ == "__main__":
    unittest.main()
