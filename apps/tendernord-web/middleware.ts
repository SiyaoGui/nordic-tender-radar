import { createServerClient, type CookieOptions } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';
import { isTransient } from './lib/auth-error';
import { visitorIpHeader } from './lib/visitor-ip';

/** 给登录会话续期：页面渲染时写不了 cookie，只能在这里写。没登录的访客直接放行，不请求 Supabase。 */
export async function middleware(request: NextRequest) {
  if (!request.cookies.getAll().some((c) => c.name.startsWith('sb-') && !c.name.endsWith('-code-verifier'))) return NextResponse.next();

  let changed: Array<{ name: string; value: string; options: CookieOptions }> = [];
  let noCache: Record<string, string> = {};
  const { auth } = createServerClient(process.env.SUPABASE_URL!, process.env.SUPABASE_SECRET_KEY!, {
    global: { headers: visitorIpHeader(request.headers) },
    cookieOptions: { httpOnly: true, secure: request.nextUrl.protocol === 'https:', sameSite: 'lax', path: '/' },
    cookies: {
      getAll: () => request.cookies.getAll(),
      setAll: (all, headers) => {
        changed = all;
        noCache = headers;
      },
    },
  });
  const { error } = await auth.getUser();
  // 续期时碰上限流或断网，@supabase/ssr 会要求删掉会话 cookie。不照做：会话还有效，下次再续
  if (error && isTransient(error)) return NextResponse.next();

  for (const { name, value } of changed) request.cookies.set(name, value);
  const response = NextResponse.next({ request });
  for (const { name, value, options } of changed) response.cookies.set(name, value, options);
  for (const [k, v] of Object.entries(noCache)) response.headers.set(k, v);
  return response;
}

export const config = { matcher: ['/((?!_next/static|_next/image|auth/callback|robots\\.txt|.*\\.(?:svg|png|ico|woff2)$).*)'] };
