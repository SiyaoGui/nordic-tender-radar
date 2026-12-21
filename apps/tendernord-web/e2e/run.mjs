/**
 * 端到端测试：在真实的 Supabase 项目上走一遍 登录 → 查 CVR → 注册公司 → 待审核 → 审核通过 → 退出。
 *
 * 用法（先 pnpm build）：pnpm --filter @tendernord/web e2e
 * 需要能访问 Supabase 管理接口：Claude Code 云端会话由网络代理带上令牌；自己电脑上设 SUPABASE_ACCESS_TOKEN。
 * 只建一个随机邮箱的测试用户和一家虚构公司，跑完（包括失败时）都删掉。不发邮件，不请求 cvrapi.dk。
 * E2E_URL：不启动本地服务器，直接测一个已经在跑的网址（比如 wrangler 预览）。
 */
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { chromium } = createRequire(import.meta.url)('playwright');
const REF = readFileSync(new URL('../../../supabase/project-ref', import.meta.url), 'utf8').trim();
const PORT = 3110;
const URL_ = process.env.E2E_URL ?? `http://localhost:${PORT}`;
const SHOTS = process.env.E2E_SHOTS;
const headers = { 'Content-Type': 'application/json', ...(process.env.SUPABASE_ACCESS_TOKEN ? { Authorization: `Bearer ${process.env.SUPABASE_ACCESS_TOKEN}` } : {}) };

async function management(path, body) {
  const res = await fetch(`https://api.supabase.com/v1/projects/${REF}/${path}`, { headers, ...(body ? { method: 'POST', body: JSON.stringify(body) } : {}) });
  const json = await res.json();
  if (!res.ok) throw new Error(`${path}: ${res.status} ${json.message}`);
  return json;
}
const sql = (query) => management('database/query', { query });

const email = `e2e-${randomBytes(6).toString('hex')}@example.com`;
const CVR = '99999993'; // 虚构：校验位对，但没有这家公司
const COMPANY = { cvr: CVR, name: 'E2E Testfirma ApS', address: 'Testvej 1', postcode: '2200', city: 'København N', industryCode: '812100', industryText: 'Almindelig rengøring i bygninger', companyForm: 'Anpartsselskab', foundedOn: '2020-03-01', endedOn: null };

const keys = await management('api-keys?reveal=true');
const key = (type) => keys.find((k) => k.type === type).api_key;
export const serverEnv = {
  SITE_URL: URL_, SUPABASE_URL: `https://${REF}.supabase.co`,
  SUPABASE_PUBLISHABLE_KEY: key('publishable'), SUPABASE_SECRET_KEY: key('secret'), CVR_USER_AGENT: 'CVR API - test',
};

async function admin(path, body) {
  const res = await fetch(`${serverEnv.SUPABASE_URL}/auth/v1/admin/${path}`, { method: 'POST', headers: { apikey: serverEnv.SUPABASE_SECRET_KEY, 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  const json = await res.json();
  if (!res.ok) throw new Error(`auth admin ${path}: ${res.status} ${JSON.stringify(json)}`);
  return json;
}

let server;
let browser;
const step = (s) => console.log('✓ ' + s);
try {
  assert.equal((await sql(`select count(*)::int as n from public.companies where cvr = '${CVR}'`))[0].n, 0, '测试用的 CVR 已被占用');
  if (!process.env.E2E_URL) {
    server = spawn('node_modules/.bin/next', ['start', '-p', String(PORT)], { env: { ...process.env, ...serverEnv }, stdio: ['ignore', 'ignore', 'inherit'] });
  }
  for (let i = 0; i < 60; i++) {
    if (await fetch(`${URL_}/robots.txt`).then((r) => r.ok, () => false)) break;
    await new Promise((r) => setTimeout(r, 500));
  }

  browser = await chromium.launch();
  const context = await browser.newContext({ viewport: { width: 390, height: 844 }, locale: 'da-DK' });
  const page = await context.newPage();
  const problems = [];
  page.on('pageerror', (e) => problems.push(String(e)));
  page.on('console', (m) => m.type() === 'error' && problems.push(m.text()));
  const shot = async (name) => SHOTS && page.screenshot({ path: `${SHOTS}/e2e-${name}.png`, fullPage: true });
  const at = (path) => page.waitForURL(`${URL_}${path}`);

  // 没登录
  await page.goto(`${URL_}/overview`);
  await at('/login');
  await page.goto(`${URL_}/register`);
  await at('/login');
  await page.goto(`${URL_}/auth/callback?code=fake&next=https://evil.example`);
  await at('/login?error=link_failed');
  await page.getByText('Linket er udløbet').waitFor();
  step('没登录进不了公司页面；失效的登录链接有提示，不会跳去别的网站');

  await page.getByLabel('E-mail').fill('ikke en mail');
  await page.getByRole('button', { name: 'Send mig en mail' }).click();
  await page.getByText('Skriv en gyldig e-mail').waitFor();
  step('邮箱写错有提示');

  // 登录：验证码由管理接口生成，不真的发邮件
  const link = await admin('generate_link', { type: 'magiclink', email });
  await context.addCookies([{ name: 'login_email', value: encodeURIComponent(email), url: `${URL_}/login`, httpOnly: true }]);
  await page.goto(`${URL_}/login/check`);
  await page.getByText(email).waitFor();
  await page.getByLabel('Kode fra mailen').fill('00000000');
  await page.getByRole('button', { name: 'Log ind' }).click();
  await page.getByText('Koden er forkert').waitFor();
  await shot('code');
  await page.getByLabel('Kode fra mailen').fill(link.email_otp);
  await page.getByRole('button', { name: 'Log ind' }).click();
  await at('/register');
  const session = (await context.cookies()).filter((c) => c.name.startsWith('sb-'));
  assert.ok(session.length > 0 && session.every((c) => c.httpOnly), '会话 cookie 必须是 httpOnly');
  step('错的验证码被拒绝，对的能登录；会话 cookie 前端脚本读不到');

  // 查 CVR（资料预先放进缓存，不占外部接口的次数）
  await sql(`select public.cvr_lookup_store('${CVR}', '${JSON.stringify(COMPANY)}')`);
  await page.getByLabel('CVR-nummer').fill('12345678');
  await page.getByRole('button', { name: 'Hent oplysninger' }).click();
  await page.getByText('CVR-nummeret er ikke gyldigt').waitFor();
  await page.getByLabel('CVR-nummer').fill('CVR-nr. 99 99 99 93');
  await page.getByRole('button', { name: 'Hent oplysninger' }).click();
  await page.getByText(COMPANY.name).waitFor();
  await page.waitForTimeout(700);
  await shot('found');
  step('CVR 写错有提示；写对了带出公司资料');

  await page.getByRole('button', { name: 'Opret firmaet' }).click();
  await page.getByText('Skriv dit navn.').waitFor();
  await page.getByLabel('Dit navn').fill('Test Testesen');
  await page.getByRole('button', { name: 'Opret firmaet' }).click();
  await page.getByText('Vælg, om firmaet er momsregistreret.').waitFor();
  assert.equal(await page.getByLabel('Dit navn').inputValue(), 'Test Testesen', '报错后填过的内容要留着');
  await page.getByLabel('Ja', { exact: true }).check();
  await page.getByRole('button', { name: 'Opret firmaet' }).click();
  await at('/overview');
  await page.getByText('Afventer kontrol').waitFor();
  await shot('overview');
  step('注册公司，看到「等待审核」');

  const rows = await sql(`select c.name, c.address, c.postcode, c.moms_registered, c.verification_status, m.role, u.display_name
    from public.companies c join public.memberships m on m.company_id = c.id join public.users u on u.id = m.user_id where c.cvr = '${CVR}'`);
  assert.deepEqual(rows, [{ name: COMPANY.name, address: COMPANY.address, postcode: '2200', moms_registered: true, verification_status: 'pending', role: 'owner', display_name: 'Test Testesen' }]);
  step('数据库里的公司资料来自 CVR，注册人是老板');

  await page.getByRole('button', { name: '中文' }).click();
  await page.getByText('等待审核').waitFor();
  assert.equal((await sql(`select locale from public.users u join auth.users a on a.id = u.id where a.email = '${email}'`))[0].locale, 'zh');
  await sql(`update public.companies set verification_status = 'verified', verified_at = now() where cvr = '${CVR}'`);
  await page.reload();
  await page.getByText('已认证').waitFor();
  step('切换语言会记住；在数据库里审核通过后，页面显示「已认证」');

  await page.getByRole('button', { name: '退出' }).click();
  await at('/');
  await page.goto(`${URL_}/overview`);
  await at('/login');
  step('退出后进不去了');
  assert.deepEqual(problems, [], '浏览器控制台有错误');

  // 密钥没有混进发给浏览器的文件
  const html = await (await fetch(`${URL_}/login`)).text();
  const scripts = [...html.matchAll(/src="(\/_next\/[^"]+\.js)"/g)].map((m) => m[1]);
  const all = html + (await Promise.all(scripts.map(async (s) => (await fetch(URL_ + s)).text()))).join('');
  for (const k of [serverEnv.SUPABASE_SECRET_KEY, 'register_company', 'cvrapi']) assert.ok(!all.includes(k), '服务端的东西出现在浏览器文件里');
  step('服务端密钥和代码没有发到浏览器');
} finally {
  await browser?.close();
  server?.kill();
  await sql(`delete from public.companies where cvr = '${CVR}' and name = '${COMPANY.name}';
    delete from private.cvr_cache where cvr = '${CVR}'; delete from auth.users where email = '${email}'; select 1`);
  const left = await sql(`select (select count(*) from auth.users where email = '${email}')::int + (select count(*) from public.companies where cvr = '${CVR}')::int as n`);
  console.log(left[0].n === 0 ? '测试数据已清干净' : '注意：测试数据没清干净');
}
