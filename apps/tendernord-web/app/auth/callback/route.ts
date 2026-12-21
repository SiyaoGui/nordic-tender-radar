import { NextResponse, type NextRequest } from 'next/server';
import { env } from '@/lib/env';
import { auth } from '@/lib/supabase';

/** 登录邮件里的链接跳回这里。跳转目标写死，不接受参数。 */
export async function GET(request: NextRequest) {
  const code = request.nextUrl.searchParams.get('code');
  if (code) {
    const { error } = await (await auth()).exchangeCodeForSession(code);
    if (!error) return NextResponse.redirect(`${env.siteUrl()}/overview`);
  }
  return NextResponse.redirect(`${env.siteUrl()}/login?error=link_failed`);
}
