# Nordic Tender Radar (Tendernord, 2026 experiment)

> 以前的工作，单独放在这个板块。中文说明（审查结果、哪些代码会被新平台复用）在文末。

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

## Layout in the monorepo

- `legacy/tender-radar/build.py`, `insights.py`: the ETL and static-site generator (moved from `site/`).
- `legacy/tender-radar/tests/`: unit tests for the TED shaping code (`python -m unittest discover -s legacy/tender-radar/tests`).
- `docs/` (repo root): the generated site. It stays at the root because GitHub Pages deploy-from-branch can only serve `/` or `/docs`.
- `.github/workflows/site.yaml`: the daily rebuild, now pointing at the new path.

## 中文说明：审查结果和复用

2026 年 12 月 19 日并入新平台的 monorepo 前做了一次审查（两个 agent 分头审，各配一个 agent 复核）。

**已修复（复核确认的真实问题）**

1. TED 文本自带 HTML 实体（如 `Kran &amp;amp; Entr`），网站上被二次转义，页面显示成 `&amp;amp;`。现在入库时解码一次。
2. 中标公告抓取失败时，旧代码返回空列表，每日任务会把网站上的全部中标数据清空并提交。现在抓取失败就整次停下，网站保持前一天的数据。
3. 多标段公告取了最早的截止日，即使那个标段已经截止。现在取最早的、还没过的截止日。
4. 多标段金额币种不同还在相加（只把币种清空）。现在币种不一致时金额为空，和中标公告的处理一致。
5. TED 有时把单值字段返回成标量而不是列表，数字会直接让整次构建崩溃。现在统一当列表处理。
6. 每日任务直接 `git push`，在活跃的 monorepo 里会因为别人刚推过而失败。现在推之前先 `git pull --rebase`。

**记录下来、暂不处理**

- 开放招标只取最近 30 天发布的公告，页面文案却说是「所有仍可投标的」。
- 行业按 CPV 前缀匹配，前缀有重叠（如 `90` 同时命中清洁和废物处理），一条公告会挂到好几个不相干的行业。
- 联合采购只取第一个采购方国家，会混进非北欧的公告。
- 代码里写死了个人邮箱和旧的定价（99 欧/份、49 欧/月）；新平台不沿用。

**新平台复用哪些**

新平台的 `tender_signals`（招标信号）表直接沿用这条 TED 管线：

| 旧代码 | 新表 `tender_signals` 的列 |
| --- | --- |
| `ted_search()` 的分页和重试、`fetch_notices` / `fetch_awards` 的查询 | 入库任务原样移植（第 3 步之后用 TypeScript 重写到 Supabase 定时任务） |
| `publication-number` | `notice_number`（与 `source` 一起唯一） |
| notice-type（旧代码丢掉了） | `notice_kind`：open / award / prior_information |
| `notice-title` 拆出的标题 | `title` |
| `buyer-name`、`buyer-country` | `buyer_name`、`buyer_country` |
| `winner-name`（只取中标方，不用会列出落标方的 organisation-name-tenderer） | `winner_names`，存完整列表（旧网站只显示前三个） |
| `total-value` / `estimated-value-lot` 和币种 | `amount`、`currency`（币种不一致时金额为空） |
| `classification-cpv` | `cpv_codes`，存原始代码（旧代码只存了网站行业） |
| 没有 | `nuts_codes`、`region`：需要在 TED 字段列表里加地区字段 |
| `deadline-receipt-tender-date-lot` | `deadline_at` |
| `received-submissions-type-val` | `bids_received` |
| `SECTORS` 的 CPV 前缀表 | 以后映射到平台行业（`categories`） |

udbud.dk 在旧项目里没有任何代码，是新工作。
