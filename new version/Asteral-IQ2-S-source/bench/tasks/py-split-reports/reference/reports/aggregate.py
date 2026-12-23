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
