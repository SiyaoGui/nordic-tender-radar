/** 打包到 Cloudflare 前后各跑一次：密钥不能被打进部署包。OpenNext 会把 .env.local、.env.production 一起打进去。 */
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const risky = ['.env', '.env.local', '.env.production', '.env.production.local'].filter((f) => existsSync(f));
if (risky.length) fail(`先把 ${risky.join('、')} 改名成 .env.development.local：它们会连同密钥一起打进部署包`);

if (existsSync('.open-next')) {
  for (const entry of readdirSync('.open-next', { recursive: true, withFileTypes: true })) {
    if (!entry.isFile() || !/\.(m?js|cjs|json|env.*)$/.test(entry.name)) continue;
    const file = join(entry.parentPath, entry.name);
    if (/sb_secret_[A-Za-z0-9_-]{10,}/.test(readFileSync(file, 'utf8'))) fail(`${file} 里有 Supabase 密钥，不能部署`);
  }
}

function fail(message) {
  console.error(message);
  process.exit(1);
}
