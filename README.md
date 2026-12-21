# Tendernord

只给企业用的合作平台：小型服务公司在上面转单拿返佣、找分包和长期合作伙伴、组队投标。
架构以 Claude Docs 里的「Tendernord 合作平台架构 v0.1」为准（仓库里的 [`architecture/tendernord-v0.1.md`](architecture/tendernord-v0.1.md) 是最早导出的版本）；第 1 步的取舍和待定事项见 [`architecture/step1-notes.md`](architecture/step1-notes.md)。

这个仓库分两个板块：

| 板块 | 目录 | 状态 |
| --- | --- | --- |
| **合作平台 v0.1**（新） | `apps/` `packages/` `supabase/` | 第 1 步完成：数据库、行级安全、状态机、协议模板、返佣计算。第 2 步完成：老板用邮箱登录，按 CVR 注册公司（[说明](architecture/step2-notes.md)），还没部署到测试地址 |
| **以前的工作：北欧招标雷达** | [`legacy/tender-radar/`](legacy/tender-radar/README.md)，生成的网站在 `docs/` | 仍在运行，每天从 TED 更新；数据管线会被平台的「招标信号」沿用 |

## 合作平台

```text
apps/
  tendernord-web/   Next.js：公开页、企业工作台、运营后台（已有：登录、注册公司）
  tendernord-app/   Expo App（第一个关口之后）
  dkservice-web/    以后的 DK Service 平台（如果决定共用底座）
packages/
  core/             类型、状态机、状态标签、返佣计算、协议模板（之后加表单校验、信用规则）
  chat/             消息列表和会话的逻辑（第 5 步）
  api/              网站和 App 共用的数据接口（已有：CVR 查询）
  i18n/             界面文字：丹麦语、英语、中文
supabase/
  migrations/       数据表、行级安全、服务端状态函数
  tests/            pgTAP 数据库测试
  scripts/          本地测试脚本
architecture/       架构文档
legacy/             以前的工作
```

### 本地运行

需要 Node 22、pnpm 10；数据库测试还要 Postgres 16 或 17 + PostGIS + pgTAP（或 Supabase CLI）。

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

### 规则只有一份

合作状态的规则、结束原因、7 天自动推进的期限、协议模板都写在 `packages/core`。数据库里对应的规则表由它生成：

```bash
pnpm gen:sql
```

把输出替换进迁移文件里 `BEGIN GENERATED` 到 `END GENERATED` 之间。单元测试会检查两边一字不差，数据库测试会检查服务端函数的每一种结果都和规则表一致。

### Supabase 项目

云端项目 `tendernord` 在欧盟区斯德哥尔摩（`eu-north-1`），ref 是 `ktuyhfrmxlrqhlsziwxz`，记在 `supabase/project-ref`。它在一个只放 Tendernord 的 Supabase 组织里，和 DK Service 分开。

迁移和云端测试都走 Supabase 的管理接口，不需要数据库密码。在自己电脑上运行时，先把访问令牌放进环境变量 `SUPABASE_ACCESS_TOKEN`。

```bash
python3 supabase/scripts/cloud.py push --dry-run
```

```bash
python3 supabase/scripts/cloud.py push
```

```bash
python3 supabase/scripts/cloud.py test
```

`push --dry-run` 试跑后回滚；`test` 在云端跑全部数据库测试，每个文件一个事务，跑完作废，不留数据。迁移历史和 Supabase CLI 用同一张表，也可以改用 `supabase db push`。

**已经推到云端的迁移不能再改**，要改就新加一个迁移文件。

注意：Supabase 默认给 `anon`、`authenticated` 开放 public 里所有新表的全部权限。迁移 6 先全部收回、再按列授予，并改了默认权限；以后每加一张表，都要在迁移里显式开 RLS 和授权。

客户端能调用的服务端函数只有七个：`express_interest`（点感兴趣）、`transition_deal`（改合作状态）、`submit_completion`（点完工并填金额）、`mark_payment_sent`（点「已付」）、`post_distance_km`（约 N 公里）、`my_profile`、`set_marketing_consent`。数据库测试会检查这份名单。
