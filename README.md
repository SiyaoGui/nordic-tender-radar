# Nordic Tender Radar (Tendernord)

Live site: https://siyaogui.github.io/nordic-tender-radar/

A public-procurement intelligence service for the Nordic countries.

## What it does

Every morning the site rebuilds itself from TED, the EU's official journal for public procurement. It pulls the open calls for tender and the contract award notices from Denmark, Sweden, Norway, Finland and Iceland, structures the messy multilingual data (winning supplier, award value, number of bids, contract term, CPV sector) and publishes a fast, searchable static site.

The flagship product is the competitor file: for a given open tender, a one-page view of who won the comparable contract last time, at what price and against how many bids. Every line is traceable to its TED notice number.

## Features

- Daily automated ETL from the TED v3 search API to structured JSON to static HTML, run by GitHub Actions at zero running cost.
- Around 2,000 open tenders and 1,800 recent award notices, searchable by country, sector, deadline and keyword.
- A competitor-file product with a worked sample: public cleaning contracts in Greater Copenhagen, fourteen real award notices.
- Country pages, sector pages, an Insights section, and an Apify data tool for programmatic access.

## Tech

Python standard library for the ETL and the static-site generator, a vanilla HTML, CSS and JavaScript front end, GitHub Actions for the daily rebuild, GitHub Pages for hosting, and the TED v3 search API as the single data source. No framework, no database, no server to run.

## Repository layout

- `legacy/tender-radar/`: the ETL and the site generator, with their tests. Run `python legacy/tender-radar/build.py --out docs` to rebuild the site and `python -m unittest discover -s legacy/tender-radar/tests` to test it.
- `docs/`: the generated site, served by GitHub Pages.
- `.github/workflows/site.yaml`: the daily rebuild.

## Status

Kept as a portfolio piece and an internal tool. The daily rebuild keeps running for free on GitHub Actions. Data belongs to the EU (TED, reused under the Commission's open data policy); read the official notice before acting on anything shown here.
