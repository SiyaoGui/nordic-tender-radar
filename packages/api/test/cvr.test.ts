import { describe, expect, it } from 'vitest';
import { CvrError, fetchCvrCompany, parseCvrApi, parseCvrDate, toRegisterError } from '../src/index';

/** 2026-12-21 从 cvrapi.dk 实际取回的回答（只留用到的字段）。 */
const REAL = {
  vat: 10150817, name: 'Erhvervsstyrelsen', address: 'Langelinie Allé 17', zipcode: '2100', city: 'København Ø',
  startdate: '01/04 - 1964', enddate: null, industrycode: 841300,
  industrydesc: 'Administration af og bidrag til erhvervsfremme', companydesc: 'Statslig administrativ enhed',
};
const code = (f: () => unknown) => {
  try { f(); } catch (e) { return e instanceof CvrError ? e.code : e; }
  return 'no error';
};

describe('cvrapi.dk 的回答', () => {
  it('转成平台用的格式', () => {
    expect(parseCvrApi('10150817', REAL)).toEqual({
      cvr: '10150817', name: 'Erhvervsstyrelsen', address: 'Langelinie Allé 17', postcode: '2100', city: 'København Ø',
      industryCode: '841300', industryText: 'Administration af og bidrag til erhvervsfremme',
      companyForm: 'Statslig administrativ enhed', foundedOn: '1964-04-01', endedOn: null,
    });
  });
  it('日期', () => {
    expect(parseCvrDate('07/12 - 2006')).toBe('2006-12-07');
    expect(parseCvrDate('2006-12-07')).toBeNull();
    expect(parseCvrDate(null)).toBeNull();
  });
  it('注销的公司；注销日期格式不认识也算注销', () => {
    expect(parseCvrApi('10150817', { ...REAL, enddate: '31/01 - 2024' }).endedOn).toBe('2024-01-31');
    expect(parseCvrApi('10150817', { ...REAL, enddate: 'i går' }).endedOn).not.toBeNull();
  });
  it('号码对不上就当没找到', () => {
    expect(code(() => parseCvrApi('25313763', REAL))).toBe('not_found');
  });
  it('外国邮编不存', () => {
    expect(parseCvrApi('10150817', { ...REAL, zipcode: 'SE-211 20' }).postcode).toBeNull();
  });
  it('错误码', () => {
    expect(code(() => parseCvrApi('10150817', { error: 'NOT_FOUND' }))).toBe('not_found');
    expect(code(() => parseCvrApi('10150817', { error: 'QUOTA_EXCEEDED' }))).toBe('busy');
    expect(code(() => parseCvrApi('10150817', { error: 'INTERNAL_ERROR' }))).toBe('unavailable');
    expect(code(() => parseCvrApi('10150817', null))).toBe('unavailable');
  });
});

describe('请求', () => {
  it('带上 User-Agent 和 CVR', async () => {
    let seen: { url: string; ua: string | null } | undefined;
    const fake = (async (url: URL, init: RequestInit) => {
      seen = { url: String(url), ua: new Headers(init.headers).get('user-agent') };
      return new Response(JSON.stringify(REAL));
    }) as unknown as typeof fetch;
    await fetchCvrCompany('10150817', { userAgent: 'Firma - Projekt', fetch: fake });
    expect(seen).toEqual({ url: 'https://cvrapi.dk/api?vat=10150817&country=dk&format=json', ua: 'Firma - Projekt' });
  });
  it('断网或返回的不是 JSON', async () => {
    const down = (async () => { throw new TypeError('fetch failed'); }) as unknown as typeof fetch;
    const html = (async () => new Response('<html>')) as unknown as typeof fetch;
    for (const f of [down, html]) await expect(fetchCvrCompany('10150817', { userAgent: 'x', fetch: f })).rejects.toMatchObject({ code: 'unavailable' });
  });
});

it('数据库错误码', () => {
  expect(toRegisterError('cvr_taken')).toBe('cvr_taken');
  expect(toRegisterError('duplicate key value')).toBeNull();
  expect(toRegisterError(undefined)).toBeNull();
});
