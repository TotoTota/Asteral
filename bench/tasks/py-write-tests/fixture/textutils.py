"""Small text helpers used across the app."""
import re
import unicodedata

_UNITS = {"d": 86400, "h": 3600, "m": 60, "s": 1}
_PART = re.compile(r"(\d+)([dhms])")


def slugify(text, max_length=None, separator="-"):
    """URL-safe slug: 'Crème Brûlée & Co!' -> 'creme-brulee-co'.

    Accents are folded to ASCII, everything else that isn't a letter or digit separates words, and words are
    joined with `separator`. With `max_length`, the slug is cut to at most that many characters and never ends
    with a separator.
    """
    folded = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode("ascii")
    slug = separator.join(re.findall(r"[a-z0-9]+", folded.lower()))
    if max_length is not None and len(slug) > max_length:
        slug = slug[:max_length].rstrip(separator)
    return slug


def parse_duration(text):
    """Seconds in a duration like '1h30m' (5400), '90s' (90) or '2d 4h' (187200).

    Units are d, h, m and s, each used at most once and from largest to smallest; spaces are ignored and case
    doesn't matter. Anything else, including an empty string, raises ValueError.
    """
    compact = text.replace(" ", "").lower()
    if not compact:
        raise ValueError("empty duration")
    parts = _PART.findall(compact)
    if "".join(n + u for n, u in parts) != compact:
        raise ValueError(f"invalid duration: {text!r}")
    units = [u for _, u in parts]
    if len(set(units)) != len(units) or units != sorted(units, key="dhms".index):
        raise ValueError(f"invalid duration: {text!r}")
    return sum(int(n) * _UNITS[u] for n, u in parts)
