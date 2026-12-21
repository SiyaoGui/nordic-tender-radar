# tendernord-web

Next.js 网站。第 2 步做到这里：老板用邮箱登录，填 CVR 带出公司资料，注册公司，等审核。

## 本地运行

复制 `.env.example` 成 `.env.development.local` 并填好（不要用 `.env.local`，打包时会把密钥带进去），再运行：

```bash
pnpm --filter @tendernord/web dev
```

## 怎么工作

- **登录**：只用邮件，没有密码。Supabase 默认的邮件里是一个链接；接上自己的发信服务（SMTP）后，运行 `python3 supabase/scripts/cloud.py auth`，邮件会换成 `supabase/templates/login_code.html` 里的验证码，页面两种都支持。
- **CVR**：服务端查 cvrapi.dk，结果在数据库里缓存 24 小时；一个用户一天最多查 10 次。注册时公司资料从这份缓存取，浏览器传不进假资料。
- **审核**：新公司一律待审核，其他公司看不到。早期直接在 Supabase 后台的 SQL Editor 里审核：

```sql
update public.companies set verification_status = 'verified', verified_at = now() where cvr = '填 CVR';
```

冒名注册的，标成拒绝；真正的老板来注册时，那条会自动作废：

```sql
update public.companies set verification_status = 'rejected' where cvr = '填 CVR' and verification_status = 'pending';
```

- **密钥**：所有数据库请求都从服务端发，浏览器里没有任何密钥，会话 cookie 是 httpOnly。
- **收录**：`SITE_INDEXABLE` 不设成 1，就不让搜索引擎收录。测试地址保持不设。

## 测试

先构建，再跑端到端测试（需要机器上装有 Playwright 和 Chromium）。它在真实的 Supabase 项目上走一遍登录到注册，跑完删掉自己建的测试数据：

```bash
pnpm --filter @tendernord/web build
```

```bash
pnpm --filter @tendernord/web e2e
```

## 部署

用 OpenNext 打包到 Cloudflare Workers（`pnpm --filter @tendernord/web build:worker`）。第一次部署后：

1. 把测试地址的 `/auth/callback` 加进 `supabase/scripts/cloud.py` 的 `REDIRECT_URLS`，再运行 `cloud.py auth`，否则登录链接跳不回来。
2. `.env.example` 里的几项在 Worker 上设好，`SUPABASE_SECRET_KEY` 要设成 secret。
