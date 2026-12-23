from html import escape

HEADERS = ("Name", "Units", "Revenue")


def _cells(summary, name=lambda n: n):
    """Formatted rows plus the totals row (name, units, revenue as strings)."""
    rows = [(name(n), f"{u:,}", _money(r)) for n, u, r in summary]
    total = (sum(u for _, u, _ in summary), sum(r for _, _, r in summary))
    return rows, (f"{total[0]:,}", _money(total[1]))


def _money(value):
    return f"{value:,.2f}"


def render_text(summary, title="Sales"):
    rows, (units, revenue) = _cells(summary)
    cells = rows + [("Total", units, revenue)]
    widths = [max(len(h), *(len(r[i]) for r in cells)) for i, h in enumerate(HEADERS)]
    line = lambda row: "  ".join(v.ljust(widths[0]) if i == 0 else v.rjust(widths[i]) for i, v in enumerate(row))
    return "\n".join([title, "=" * len(title), line(HEADERS), "  ".join("-" * w for w in widths)] + [line(r) for r in cells])


def render_markdown(summary, title="Sales"):
    rows, (units, revenue) = _cells(summary)
    cells = rows + [("**Total**", f"**{units}**", f"**{revenue}**")]
    lines = [f"## {title}", "", "| " + " | ".join(HEADERS) + " |", "| --- | ---: | ---: |"]
    return "\n".join(lines + ["| " + " | ".join(r) + " |" for r in cells])


def render_html(summary, title="Sales"):
    rows, (units, revenue) = _cells(summary, name=escape)
    out = [f"<h2>{escape(title)}</h2>", "<table>", "  <tr>" + "".join(f"<th>{h}</th>" for h in HEADERS) + "</tr>"]
    out += ["  <tr>" + "".join(f"<td>{v}</td>" for v in r) + "</tr>" for r in rows]
    out += ["  <tr>" + "".join(f"<th>{v}</th>" for v in ("Total", units, revenue)) + "</tr>", "</table>"]
    return "\n".join(out)


RENDERERS = {"text": render_text, "markdown": render_markdown, "html": render_html}
