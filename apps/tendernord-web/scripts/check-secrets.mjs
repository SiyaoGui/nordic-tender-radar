/**
 * 打包到 Cloudflare 前后各跑一次：密钥不能进部署包。
 * OpenNext 会把目录里所有 .env* 文件的内容写进 .open-next/cloudflare/next-env.mjs，所以本地密钥只放 .dev.vars。
 */
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const risky = readdirSync('.').filter((f) => f.startsWith('.env') && f !== '.env.example');
if (risky.length) fail(`先把 ${risky.join('、')} 里的内容挪到 .dev.vars 再删掉：打包时会连同密钥一起打进部署包`);

if (process.argv.includes('--after')) {
  const bundled = await import(join(process.cwd(), '.open-next/cloudflare/next-env.mjs'));
  if (Object.values(bundled).some((vars) => Object.keys(vars).length > 0)) fail('部署包里带进了环境变量文件的内容，不能部署');
  for (const entry of readdirSync('.open-next', { recursive: true, withFileTypes: true })) {
    if (!entry.isFile() || !/\.(m?js|cjs|json)$/.test(entry.name)) continue;
    const file = join(entry.parentPath, entry.name);
    if (/sb_secret_[A-Za-z0-9_-]{10,}/.test(readFileSync(file, 'utf8'))) fail(`${file} 里有 Supabase 密钥，不能部署`);
  }
}

function fail(message) {
  console.error(message);
  process.exit(1);
}
