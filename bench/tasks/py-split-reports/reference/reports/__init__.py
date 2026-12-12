"""Sales reports from CSV exports: parse, summarize and render as text, Markdown or HTML."""
from .aggregate import summarize
from .parsing import COLUMNS, parse_csv
from .render import RENDERERS, render_html, render_markdown, render_text

__all__ = ["COLUMNS", "RENDERERS", "build_report", "parse_csv", "render_html", "render_markdown", "render_text", "summarize"]


def build_report(csv_text, by="region", fmt="text", title=None):
    if fmt not in RENDERERS:
        raise ValueError(f"unknown format {fmt!r}")
    summary = summarize(parse_csv(csv_text), by=by)
    return RENDERERS[fmt](summary, title=title or f"Sales by {by}")
