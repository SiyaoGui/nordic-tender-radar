import 'server-only';

function required(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`缺少环境变量 ${name}，见 apps/tendernord-web/.env.example`);
  return v;
}

/** 每次用到时才读：Cloudflare 上环境变量在请求开始后才有。 */
export const env = {
  siteUrl: () => required('SITE_URL').replace(/\/$/, ''),
  supabaseUrl: () => required('SUPABASE_URL'),
  publishableKey: () => required('SUPABASE_PUBLISHABLE_KEY'),
  secretKey: () => required('SUPABASE_SECRET_KEY'),
  cvrUserAgent: () => required('CVR_USER_AGENT'),
  cvrToken: () => process.env.CVRAPI_TOKEN || undefined,
  /** 全站每天最多请求外部 CVR 接口几次。免费额度是 50，留一点余量；买了额度再调大 */
  cvrDailyLimit: () => Number(process.env.CVR_DAILY_LIMIT || 45),
  contactEmail: () => process.env.CONTACT_EMAIL || undefined,
  indexable: () => process.env.SITE_INDEXABLE === '1',
};
