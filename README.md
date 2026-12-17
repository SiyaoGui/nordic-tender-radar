# Nordic Tender Radar (Tendernord)

Live site: https://siyaogui.github.io/nordic-tender-radar/

A public-procurement intelligence service for the Nordic countries, built and run end to end as an experiment in operating a company with autonomous AI employees.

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

## How it was operated

The company was run by scheduled AI agents rather than by hand. A sales agent found prospects and sent outreach every weekday. A CEO agent reviewed the funnel every week and rewrote the operating instructions. A Notion operations hub held the shared source of truth. The agents verified their own data fields, caught and corrected mistakes (for example telling the winning bidder apart from the losing bidders in the TED data), dropped segments that were not converting, and reported to a human owner.

## Outcome and what it taught

Over about a month the outreach sent roughly fifty cold emails and booked zero interested replies. The post-mortem is the point of the project. The free tender listings were not valuable enough for anyone to pay for, the outreach reached firms that already ran paid alerting tools, and cold business email from a personal address did not carry the credibility to convert. The owner wound the venture down as a revenue business on the evidence. The data pipeline and the live site remain as a working data-engineering artifact and an internal tool.

## Status

Kept as a portfolio piece and an internal tool. The daily rebuild keeps running for free on GitHub Actions. Data belongs to the EU (TED, reused under the Commission's open data policy); read the official notice before acting on anything shown here.
