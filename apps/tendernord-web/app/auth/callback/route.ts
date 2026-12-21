import { cookies } from 'next/headers';
import { NextResponse, type NextRequest } from 'next/server';
import { env } from '@/lib/env';
import { auth } from '@/lib/supabase';

/** 登录邮件里的链接跳回这里。跳转目标写死，不接受参数。 */
export async function GET(request: NextRequest) {
  const code = request.nextUrl.searchParams.get('code');
  return NextResponse.redirect(`${env.siteUrl()}${code && (await exchange(code)) ? '/overview' : '/login?error=link_failed'}`);
}

/**
 * 用这个浏览器里存的凭据（PKCE verifier）换登录会话。
 * 默认用最近一次的。但重发被拒绝（60 秒内点了两次）也会换掉最近那份，第一次登录的用户手里那封邮件认的却是更早的；
 * 对不上时 Supabase 不会作废这个 code，所以再按编号试这个浏览器存过的其他几份。
 */
async function exchange(code: string): Promise<boolean> {
  const flowIds = (await cookies()).getAll()
    .map((c) => /^sb-.+-flow-([0-9a-f]{32})-code-verifier$/.exec(c.name)?.[1])
    .filter((id) => id !== undefined)
    .slice(0, 5);
  const latest = await (await auth()).exchangeCodeForSession(code);
  if (!latest.error) return true;
  if (latest.error.code !== 'bad_code_verifier') return false;
  for (const flowId of flowIds) {
    const { error } = await (await auth()).exchangeCodeForSession(code, { flowId });
    if (!error) return true;
  }
  return false;
}
