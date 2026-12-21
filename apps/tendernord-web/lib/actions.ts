'use server';

import { CvrError, fetchCvrCompany, toRegisterError, type CvrCompany } from '@tendernord/api';
import { isValidCvr, normalizeCvr } from '@tendernord/core';
import { isLocale, type Messages } from '@tendernord/i18n';
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { env } from './env';
import { currentLocale, LOCALE_COOKIE } from './locale';
import { isTransient } from './auth-error';
import { auth, currentUser, serviceClient, userClient } from './supabase';

export type ErrorCode = keyof Messages['errors'];
export type FormState = { readonly error?: ErrorCode };
export type EmailState = FormState & { readonly email?: string };
export type LookupState = FormState & { readonly company?: CvrCompany; readonly cvr?: string };

const LOGIN_EMAIL_COOKIE = 'login_email';
const field = (form: FormData, name: string) => String(form.get(name) ?? '').trim();

export async function setLocale(form: FormData): Promise<void> {
  const locale = field(form, 'locale');
  if (!isLocale(locale)) return;
  (await cookies()).set(LOCALE_COOKIE, locale, { maxAge: 31536000, sameSite: 'lax', path: '/' });
  const user = await currentUser();
  if (!user) return;
  // 资料里的语言给网站用，登录账号里的给邮件模板用
  await Promise.all([
    (await userClient()).from('users').update({ locale }).eq('id', user.id),
    (await auth()).updateUser({ data: { locale } }),
  ]);
}

// ---------------------------------------------------------------- 登录
export async function sendLoginEmail(_: EmailState, form: FormData): Promise<EmailState> {
  const email = field(form, 'email').toLowerCase();
  if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email)) return { error: 'invalid_email', email };
  const store = await cookies();
  // 每次请求都会换掉这个 cookie，连没发出去的也换；发信失败时要放回去，不然上一封邮件里的链接就打不开了
  const verifiers = store.getAll().filter((c) => c.name.startsWith('sb-') && c.name.endsWith('-code-verifier'));
  const { error } = await (await auth()).signInWithOtp({
    email,
    options: { shouldCreateUser: true, data: { locale: await currentLocale() }, emailRedirectTo: `${env.siteUrl()}/auth/callback` },
  });
  if (error) {
    for (const { name, value } of verifiers) {
      store.set(name, value, { httpOnly: true, secure: env.siteUrl().startsWith('https:'), sameSite: 'lax', path: '/', maxAge: 34560000 });
    }
    return { error: sendError(error), email };
  }
  store.set(LOGIN_EMAIL_COOKIE, email, {
    httpOnly: true, secure: env.siteUrl().startsWith('https:'), sameSite: 'lax', path: '/login', maxAge: 900,
  });
  redirect('/login/check');
}

function sendError(error: { code?: string | undefined; status?: number | undefined; message: string }): ErrorCode {
  switch (error.code) {
    case 'over_email_send_rate_limit':
      // 同一个错误码：同一邮箱 60 秒内重发，或者全站这一小时的邮件发完了
      return /after \d+ seconds/.test(error.message) ? 'email_wait' : 'email_limit';
    case 'over_request_rate_limit':
      return 'email_limit';
    case 'email_address_not_authorized':
      return 'email_not_allowed';
    case 'email_address_invalid':
    case 'validation_failed':
      return 'invalid_email';
    default:
      console.error('signInWithOtp', error.code, error.status);
      return 'unknown';
  }
}

export async function verifyLoginCode(_: FormState, form: FormData): Promise<FormState> {
  const store = await cookies();
  const email = store.get(LOGIN_EMAIL_COOKIE)?.value;
  const token = field(form, 'code').replace(/\s/g, '');
  if (!email) redirect('/login');
  if (!/^\d{6,10}$/.test(token)) return { error: 'invalid_code' };
  const { error } = await (await auth()).verifyOtp({ email, token, type: 'email' });
  if (error) {
    if (error.code === 'over_request_rate_limit') return { error: 'code_limit' };
    if (!isTransient(error)) return { error: 'invalid_code' };
    console.error('verifyOtp', error.code, error.status);
    return { error: 'unknown' };
  }
  store.delete({ name: LOGIN_EMAIL_COOKIE, path: '/login' });
  redirect('/overview');
}

export async function logout(): Promise<void> {
  await (await auth()).signOut({ scope: 'local' });
  redirect('/');
}

// ---------------------------------------------------------------- 注册公司
export async function lookupCompany(_: LookupState, form: FormData): Promise<LookupState> {
  const user = await currentUser();
  if (!user) redirect('/login');
  const typed = field(form, 'cvr');
  const cvr = normalizeCvr(typed);
  if (!isValidCvr(cvr)) return { error: 'invalid_cvr', cvr: typed };

  const db = serviceClient();
  const started = await db.rpc('cvr_lookup_start', { p_user_id: user.id, p_cvr: cvr, p_daily_limit: env.cvrDailyLimit() });
  if (started.error) return { error: toRegisterError(started.error.message) ?? unexpected('cvr_lookup_start', started.error), cvr: typed };

  const cached = started.data as CvrCompany | { notFound: true } | null;
  if (cached && 'notFound' in cached) return { error: 'cvr_not_found', cvr: typed };
  let company = cached;
  if (!company) {
    try {
      company = await fetchCvrCompany(cvr, { userAgent: env.cvrUserAgent(), token: env.cvrToken() });
    } catch (e) {
      if (!(e instanceof CvrError)) throw e;
      if (e.code === 'not_found') {
        await db.rpc('cvr_lookup_store', { p_cvr: cvr, p_data: { notFound: true } });
      } else {
        console.error('cvr lookup', e.message);
        await db.rpc('cvr_lookup_failed', { p_user_id: user.id, p_cvr: cvr });
      }
      return { error: `cvr_${e.code}`, cvr: typed };
    }
    const stored = await db.rpc('cvr_lookup_store', { p_cvr: cvr, p_data: company });
    if (stored.error) return { error: unexpected('cvr_lookup_store', stored.error), cvr: typed };
  }
  if (company.endedOn) return { error: 'company_ended', cvr: typed };
  return { company, cvr };
}

export async function registerCompany(_: FormState, form: FormData): Promise<FormState> {
  const user = await currentUser();
  if (!user) redirect('/login');
  const name = field(form, 'name').slice(0, 120);
  const moms = field(form, 'moms');
  if (!name) return { error: 'name_required' };
  if (moms !== 'yes' && moms !== 'no') return { error: 'moms_answer_required' };

  const saved = await (await userClient()).from('users').update({ display_name: name }).eq('id', user.id);
  if (saved.error) return { error: unexpected('users.update', saved.error) };
  // 只传 CVR 号和两个回答；公司资料由数据库从刚才的查询结果里取，客户端改不了
  const { error } = await serviceClient().rpc('register_company', {
    p_user_id: user.id, p_cvr: normalizeCvr(field(form, 'cvr')), p_moms_registered: moms === 'yes',
  });
  if (error) return { error: toRegisterError(error.message) ?? unexpected('register_company', error) };
  redirect('/overview');
}

function unexpected(where: string, error: { code?: string; message: string }): 'unknown' {
  console.error(where, error.code, error.message);
  return 'unknown';
}
