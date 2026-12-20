/**
 * 返佣计算。返佣一律按订单不含增值税（moms）的金额算。
 * 金额全部换成øre（整数）计算，避免浮点误差；四舍五入到 1 øre，与数据库 round(numeric, 2) 一致。
 * 返佣本身怎么交 moms，等会计确认后再做进发票模板，这里不算。
 */

/**
 * 返佣条件只管「怎么算」，付款期限放在协议上（agreements.payment_due_days），只有一个来源。
 * 只允许这几个键，多一个都不行。
 */
export type CommissionTerms =
  | { readonly kind: 'percent'; readonly value: number; readonly base?: 'job_amount_ex_moms' }
  | { readonly kind: 'fixed'; readonly value: number; readonly currency?: 'DKK' };

/** 返佣唯一允许的计算基数：订单不含 moms 的金额。 */
export const COMMISSION_BASE = 'job_amount_ex_moms';
/** 固定返佣的上限（DKK）。防止填一个天文数字把结算单算爆。 */
export const MAX_FIXED_COMMISSION = 1_000_000;
/** 协议没写付款期限时的默认值（天）。 */
export const DEFAULT_PAYMENT_DUE_DAYS = 14;

const twoDecimals = (v: number) => Math.round(v * 100) / 100 === v;

export function validCommissionTerms(t: unknown): t is CommissionTerms {
  if (typeof t !== 'object' || t === null) return false;
  if (Array.isArray(t)) return false;
  const terms = t as Record<string, unknown>;
  if (terms.kind !== 'percent' && terms.kind !== 'fixed') return false;
  if (typeof terms.value !== 'number' || !(terms.value > 0) || !twoDecimals(terms.value)) return false;
  const allowed = terms.kind === 'percent' ? ['kind', 'value', 'base'] : ['kind', 'value', 'currency'];
  if (Object.keys(terms).some((k) => !allowed.includes(k))) return false;
  if (terms.kind === 'percent') {
    if (terms.value > 100) return false;
    if (terms.base !== undefined && terms.base !== COMMISSION_BASE) return false;
  } else {
    if (terms.value > MAX_FIXED_COMMISSION) return false;
    if (terms.currency !== undefined && terms.currency !== 'DKK') return false;
  }
  return true;
}

/**
 * 应付返佣（不含 moms），单位 DKK，两位小数。
 * @param jobAmountExMoms 订单不含 moms 的最终金额（deals.amount）
 */
export function computeCommission(terms: CommissionTerms, jobAmountExMoms: number): number {
  if (!validCommissionTerms(terms)) throw new Error('invalid_commission_terms');
  if (!(jobAmountExMoms >= 0)) throw new Error('invalid_amount');
  if (terms.kind === 'fixed') return terms.value;
  const amountOre = Math.round(jobAmountExMoms * 100);
  const basisPoints = Math.round(terms.value * 100); // 10% = 1000
  const commissionOre = Math.round((amountOre * basisPoints) / 10000);
  return commissionOre / 100;
}
