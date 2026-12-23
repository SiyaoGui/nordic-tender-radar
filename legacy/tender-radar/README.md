# Tender radar: ETL and site generator

What the site does is described in the [root README](../../README.md). This folder holds the code that builds it.

- `build.py`, `insights.py`: fetch open tenders and award notices from TED and write the static site.
- `tests/`: unit tests for the TED shaping code.

```bash
python -m unittest discover -s legacy/tender-radar/tests
```

```bash
python legacy/tender-radar/build.py --out docs
```

The generated site goes to `docs/` at the repository root, because GitHub Pages can only serve `/` or `/docs` from a branch. `.github/workflows/site.yaml` runs both commands every morning and commits the result.

If TED cannot be reached, the build stops and the site keeps the previous day's data.

## Known limits

- Open tenders cover notices published on TED in the last 30 days that still accept bids. The country pages say so; the home page and the tender list do not mention the 30 days.
- Sectors are matched on CPV prefixes. Some prefixes overlap (`90` matches both cleaning and waste), so one notice can appear under several sectors.
- For joint procurement only the first buyer country is used, so a few notices from outside the Nordic countries slip in.
