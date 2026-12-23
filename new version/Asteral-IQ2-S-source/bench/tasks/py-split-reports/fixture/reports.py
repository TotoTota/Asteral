"""Sales reports from CSV exports: parse, summarize and render as text, Markdown or HTML."""
import csv
import io
from html import escape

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


def summarize(rows, by="region"):
    if by not in ("region", "product"):
        raise ValueError(f"can't group by {by!r}")
    totals = {}
    for row in rows:
        key = row[by]
        units, revenue = totals.get(key, (0, 0.0))
        totals[key] = (units + row["units"], revenue + row["revenue"])
    summary = [(key, units, revenue) for key, (units, revenue) in totals.items()]
    summary.sort(key=lambda item: (-item[2], item[0]))
    return summary


def render_text(summary, title="Sales"):
    headers = ("Name", "Units", "Revenue")
    cells = []
    for name, units, revenue in summary:
        cells.append((name, f"{units:,}", f"{revenue:,.2f}"))
    total_units = sum(units for _, units, _ in summary)
    total_revenue = sum(revenue for _, _, revenue in summary)
    cells.append(("Total", f"{total_units:,}", f"{total_revenue:,.2f}"))
    widths = [len(h) for h in headers]
    for row in cells:
        for i, value in enumerate(row):
            widths[i] = max(widths[i], len(value))
    lines = [title, "=" * len(title)]
    lines.append("  ".join(h.ljust(widths[0]) if i == 0 else h.rjust(widths[i]) for i, h in enumerate(headers)))
    lines.append("  ".join("-" * w for w in widths))
    for row in cells:
        lines.append("  ".join(v.ljust(widths[0]) if i == 0 else v.rjust(widths[i]) for i, v in enumerate(row)))
    return "\n".join(lines)


def render_markdown(summary, title="Sales"):
    headers = ("Name", "Units", "Revenue")
    cells = []
    for name, units, revenue in summary:
        cells.append((name, f"{units:,}", f"{revenue:,.2f}"))
    total_units = sum(units for _, units, _ in summary)
    total_revenue = sum(revenue for _, _, revenue in summary)
    cells.append(("**Total**", f"**{total_units:,}**", f"**{total_revenue:,.2f}**"))
    lines = [f"## {title}", "", "| " + " | ".join(headers) + " |", "| --- | ---: | ---: |"]
    for row in cells:
        lines.append("| " + " | ".join(row) + " |")
    return "\n".join(lines)


def render_html(summary, title="Sales"):
    headers = ("Name", "Units", "Revenue")
    cells = []
    for name, units, revenue in summary:
        cells.append((escape(name), f"{units:,}", f"{revenue:,.2f}"))
    total_units = sum(units for _, units, _ in summary)
    total_revenue = sum(revenue for _, _, revenue in summary)
    cells.append(("Total", f"{total_units:,}", f"{total_revenue:,.2f}"))
    out = [f"<h2>{escape(title)}</h2>", "<table>", "  <tr>" + "".join(f"<th>{h}</th>" for h in headers) + "</tr>"]
    for i, row in enumerate(cells):
        tag = "th" if i == len(cells) - 1 else "td"
        out.append("  <tr>" + "".join(f"<{tag}>{v}</{tag}>" for v in row) + "</tr>")
    out.append("</table>")
    return "\n".join(out)


RENDERERS = {"text": render_text, "markdown": render_markdown, "html": render_html}


def build_report(csv_text, by="region", fmt="text", title=None):
    if fmt not in RENDERERS:
        raise ValueError(f"unknown format {fmt!r}")
    summary = summarize(parse_csv(csv_text), by=by)
    return RENDERERS[fmt](summary, title=title or f"Sales by {by}")
