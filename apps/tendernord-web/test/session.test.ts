import { describe, expect, it } from 'vitest';
import { isTransient } from '../lib/auth-error';
import { visitorIpHeader } from '../lib/visitor-ip';

const ip = (h: Record<string, string>) => visitorIpHeader(new Headers(h))['Sb-Forwarded-For'];

describe('转给 Supabase 的访客 IP', () => {
  it('IPv4 原样，IPv6 只留前 64 位', () => {
    expect(ip({ 'cf-connecting-ip': '80.62.116.1' })).toBe('80.62.116.1');
    expect(ip({ 'cf-connecting-ip': '2a02:aa7:4600:1::25' })).toBe('2a02:aa7:4600:1::');
    expect(ip({ 'cf-connecting-ip': '2a02:aa7:4600:1:9c1:2:3:4' })).toBe('2a02:aa7:4600:1::');
    expect(ip({ 'cf-connecting-ip': '2a02::1' })).toBe('2a02:0:0:0::');
  });
  it('只信 Cloudflare 写的，不信访客能伪造的', () => {
    expect(visitorIpHeader(new Headers({ 'x-forwarded-for': '1.2.3.4' }))).toEqual({});
  });
});

it('限流、断网、对方出错不算没登录', () => {
  expect(isTransient({ status: 429 })).toBe(true);
  expect(isTransient({ status: 503 })).toBe(true);
  expect(isTransient({ name: 'AuthRetryableFetchError', status: 0 })).toBe(true);
  expect(isTransient({ name: 'AuthSessionMissingError', status: 400 })).toBe(false);
  expect(isTransient({ status: 403 })).toBe(false);
});
