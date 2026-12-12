import csv
import io

COLUMNS = ("region", "product", "units", "revenue")


def parse_csv(text):
    reader = csv.DictReader(io.StringIO(text.strip()))
    missing = [c for c in COLUMNS if c not in (reader.fieldnames or [])]
    if missing:
        raise ValueError(f"missing columns: {', '.join(missing)}")
    rows = []
    for number, raw in enumerate(reader, start=2):
        try:
            units = int(raw["units"])
            revenue = float(raw["revenue"])
        except ValueError:
            raise ValueError(f"line {number}: units must be an integer and revenue a number") from None
        rows.append({"region": raw["region"].strip(), "product": raw["product"].strip(), "units": units, "revenue": revenue})
    return rows
