import 'server-only';
import { createServerClient } from '@supabase/ssr';
import { createClient } from '@supabase/supabase-js';
import { cookies, headers } from 'next/headers';
import { cache } from 'react';
import { isTransient } from './auth-error';
import { env } from './env';
import { visitorIpHeader } from './visitor-ip';

/** 以当前登录用户的身份访问数据库，受行级安全约束。 */
export async function userClient() {
  return sessionClient(env.publishableKey(), {});
}

/**
 * 登录、验证、退出。带上访客的 IP，让 Supabase 按访客而不是按我们的服务器限次数；
 * 它只认用 secret key 发来的 IP。这把钥匙在没登录时会绕过行级安全，所以只交出 auth，不交出整个客户端。
 */
export async function auth() {
  return (await sessionClient(env.secretKey(), visitorIpHeader(await headers()))).auth;
}

async function sessionClient(key: string, extraHeaders: Record<string, string>) {
  const store = await cookies();
  return createServerClient(env.supabaseUrl(), key, {
    global: { headers: extraHeaders },
    cookieOptions: { httpOnly: true, secure: env.siteUrl().startsWith('https:'), sameSite: 'lax', path: '/' },
    cookies: {
      getAll: () => store.getAll(),
      setAll: (all) => {
        try {
          for (const { name, value, options } of all) store.set(name, value, options);
        } catch {
          // 渲染页面时不能写 cookie；会话由 middleware.ts 续期
        }
      },
    },
  });
}

/** 服务端权限，绕过行级安全。只用来调 cvr_lookup_* 和 register_company，用户 id 一律取自 currentUser()。 */
export function serviceClient() {
  return createClient(env.supabaseUrl(), env.secretKey(), { auth: { persistSession: false, autoRefreshToken: false } });
}

/** 向 Supabase 核对过的登录用户，不只看 cookie。 */
export const currentUser = cache(async () => {
  const { data, error } = await (await auth()).getUser();
  // Supabase 暂时不通时报错，不要当成没登录把人踢到登录页
  if (error && isTransient(error)) throw error;
  return data.user;
});
