/**
 * 按 CVR 取公司登记资料。只在服务端用。
 * 现在用第三方的 cvrapi.dk（按出口 IP 每天 50 次免费，超过要找他们要 token）；
 * 拿到丹麦企业登记（Virk）的官方接口后，另写一个同样返回 CvrCompany 的函数换上。
 */
export interface CvrCompany {
  readonly cvr: string;
  readonly name: string;
  readonly address: string | null;
  readonly postcode: string | null;
  readonly city: string | null;
  readonly industryCode: string | null;
  readonly industryText: string | null;
  readonly companyForm: string | null;
  /** YYYY-MM-DD */
  readonly foundedOn: string | null;
  /** 注销日期；还在经营就是空 */
  readonly endedOn: string | null;
}

export type CvrErrorCode = 'not_found' | 'busy' | 'unavailable';

export class CvrError extends Error {
  constructor(readonly code: CvrErrorCode, detail = '') {
    super(detail ? `${code}: ${detail}` : code);
    this.name = 'CvrError';
  }
}

const text = (v: unknown): string | null => {
  const s = typeof v === 'number' ? String(v) : typeof v === 'string' ? v.trim() : '';
  return s === '' ? null : s;
};

/** cvrapi.dk 的日期写法是 "01/04 - 1964"。 */
export function parseCvrDate(v: unknown): string | null {
  const m = /^(\d{2})\/(\d{2}) - (\d{4})$/.exec(text(v) ?? '');
  return m ? `${m[3]}-${m[2]}-${m[1]}` : null;
}

export function parseCvrApi(cvr: string, body: unknown): CvrCompany {
  if (typeof body !== 'object' || body === null) throw new CvrError('unavailable', 'not json');
  const b = body as Record<string, unknown>;
  if (b.error !== undefined) {
    if (b.error === 'NOT_FOUND' || b.error === 'INVALID_VAT') throw new CvrError('not_found');
    if (b.error === 'QUOTA_EXCEEDED' || b.error === 'BANNED') throw new CvrError('busy', String(b.error));
    throw new CvrError('unavailable', String(b.error));
  }
  const name = text(b.name);
  // 搜索接口可能返回别的公司，号码必须对得上
  if (text(b.vat) !== cvr || name === null) throw new CvrError('not_found');
  const postcode = text(b.zipcode);
  const ended = text(b.enddate);
  return {
    cvr,
    name: name.slice(0, 200),
    address: text(b.address),
    postcode: postcode !== null && /^\d{4}$/.test(postcode) ? postcode : null,
    city: text(b.city),
    industryCode: text(b.industrycode),
    industryText: text(b.industrydesc),
    companyForm: text(b.companydesc),
    foundedOn: parseCvrDate(b.startdate),
    // 有注销日期但格式不认识时，也当成已注销，不能放过
    endedOn: ended === null ? null : (parseCvrDate(ended) ?? '1900-01-01'),
  };
}

export interface CvrApiOptions {
  /** cvrapi.dk 要求写明公司名和项目名，不能用默认的 User-Agent */
  readonly userAgent: string;
  readonly token?: string | undefined;
  readonly fetch?: typeof fetch;
}

export async function fetchCvrCompany(cvr: string, options: CvrApiOptions): Promise<CvrCompany> {
  const url = new URL('https://cvrapi.dk/api');
  url.search = new URLSearchParams({ vat: cvr, country: 'dk', format: 'json', ...(options.token ? { token: options.token } : {}) }).toString();
  let body: unknown;
  try {
    const res = await (options.fetch ?? fetch)(url, {
      headers: { 'User-Agent': options.userAgent, Accept: 'application/json' },
      signal: AbortSignal.timeout(8000),
    });
    body = await res.json(); // 出错时也是 JSON，错误码在 body 里
  } catch (e) {
    throw new CvrError('unavailable', e instanceof Error ? e.name : '');
  }
  return parseCvrApi(cvr, body);
}
