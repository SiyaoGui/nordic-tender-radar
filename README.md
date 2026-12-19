# Tendernord

只给企业用的合作平台：小型服务公司在上面转单拿返佣、找分包和长期合作伙伴、组队投标。
架构见 [`architecture/tendernord-v0.1.md`](architecture/tendernord-v0.1.md)。

这个仓库分两个板块：

| 板块 | 目录 | 状态 |
| --- | --- | --- |
| **合作平台 v0.1**（新） | `apps/` `packages/` `supabase/` | 第 1 步完成：目录、数据库迁移、行级安全、状态机 |
| **以前的工作：北欧招标雷达** | [`legacy/tender-radar/`](legacy/tender-radar/README.md)，生成的网站在 `docs/` | 仍在运行，每天从 TED 更新；数据管线会被平台的「招标信号」沿用 |

## 合作平台

```text
apps/
  tendernord-web/   Next.js：公开页、企业工作台、运营后台（第 2 步起）
  tendernord-app/   Expo App（第一个关口之后）
  dkservice-web/    以后的 DK Service 平台（如果决定共用底座）
packages/
  core/             类型、状态机、状态标签（之后加表单校验、返佣计算、信用规则）
  chat/             消息列表和会话的逻辑（第 5 步）
  api/              网站和 App 共用的数据接口（第 2 步起）
  i18n/             丹麦语、英语、中文（第 6 步）
supabase/
  migrations/       数据表、行级安全、服务端状态函数
  tests/            pgTAP 数据库测试
  scripts/          本地测试脚本
architecture/       架构文档
legacy/             以前的工作
```

### 本地运行

需要 Node 22、pnpm 10；数据库测试还要 Postgres 16 + PostGIS + pgTAP（或 Supabase CLI）。

```bash
pnpm install
```

```bash
pnpm test
```

```bash
pnpm db:test
```

`pnpm db:test` 会起一个临时 Postgres，跑全部迁移和数据库测试，结束后删掉。用 Supabase CLI 的话：`supabase start` 之后 `supabase test db`。

### 状态机只有一份

合作状态的规则写在 `packages/core/src/deal/transitions.ts`。数据库里的规则表 `deal_transitions` 由它生成：

```bash
pnpm gen:sql
```

把输出替换进迁移文件里 `BEGIN GENERATED` 到 `END GENERATED` 之间。单元测试会检查两边一字不差，数据库测试会检查服务端函数的每一种结果都和规则表一致。

### Supabase 项目

云端项目放欧盟区（法兰克福 `eu-central-1` 或斯德哥尔摩 `eu-north-1`）。建好后：

```bash
supabase link --project-ref <项目 ref>
```

```bash
supabase db push
```

注意：Supabase 默认给 `anon`、`authenticated` 开放 public 里所有新表的全部权限。迁移 6 先全部收回、再按列授予；以后每加一张表，都要在迁移里显式开 RLS 和授权。
