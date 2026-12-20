import { describe, expect, it } from 'vitest';
import { computeCommission, validCommissionTerms } from '../src/index.js';

/** 这几组数字在 supabase/tests/database/02_state_machine.test.sql 里用数据库函数再算一遍，结果必须一样。 */
export const SHARED_CASES: Array<[string, Parameters<typeof computeCommission>[0], number, number]> = [
  ['10% × 12 000', { kind: 'percent', value: 10 }, 12000, 1200],
  ['7.5% × 12 345.67', { kind: 'percent', value: 7.5 }, 12345.67, 925.93],
  ['5% × 10.10（正好半 øre，向上舍入）', { kind: 'percent', value: 5 }, 10.1, 0.51],
  ['12.25% × 999 999.99', { kind: 'percent', value: 12.25 }, 999999.99, 122500],
  ['固定 1 500', { kind: 'fixed', value: 1500 }, 80000, 1500],
  ['10% × 0', { kind: 'percent', value: 10 }, 0, 0],
];

describe('返佣按订单不含 moms 的金额算', () => {
  it.each(SHARED_CASES)('%s', (_name, terms, amount, expected) => {
    expect(computeCommission(terms, amount)).toBe(expected);
  });

  it('只接受「不含 moms 的订单金额」这一个基数', () => {
    expect(validCommissionTerms({ kind: 'percent', value: 10, base: 'job_amount_ex_moms' })).toBe(true);
    expect(validCommissionTerms({ kind: 'percent', value: 10, base: 'job_amount_incl_moms' })).toBe(false);
    expect(() => computeCommission({ kind: 'percent', value: 10, base: 'job_amount_incl_moms' as 'job_amount_ex_moms' }, 100)).toThrow(
      'invalid_commission_terms',
    );
  });

  it('不合法的条件', () => {
    expect(validCommissionTerms({})).toBe(false);
    expect(validCommissionTerms({ kind: 'percent' })).toBe(false);
    expect(validCommissionTerms([])).toBe(false);
    expect(validCommissionTerms({ kind: 'fixed', value: 1.005 })).toBe(false); // 固定额也最多两位小数
    expect(validCommissionTerms({ kind: 'fixed', value: 1e11 })).toBe(false); // 上限 1 000 000
    expect(validCommissionTerms({ kind: 'fixed', value: 1500, currency: 'EUR' })).toBe(false);
    expect(validCommissionTerms({ kind: 'percent', value: 10, due_days: 14 })).toBe(false); // 付款期限放在协议上
    expect(validCommissionTerms({ kind: 'percent', value: 10, currency: 'DKK' })).toBe(false);
    expect(validCommissionTerms({ kind: 'percent', value: 0 })).toBe(false);
    expect(validCommissionTerms({ kind: 'percent', value: 101 })).toBe(false);
    expect(validCommissionTerms({ kind: 'percent', value: 10.125 })).toBe(false); // 比例最多两位小数
    expect(validCommissionTerms({ kind: 'fixed', value: -5 })).toBe(false);
    expect(validCommissionTerms({ kind: 'bonus', value: 10 })).toBe(false);
    expect(validCommissionTerms(null)).toBe(false);
  });

  it('金额不能是负数', () => {
    expect(() => computeCommission({ kind: 'percent', value: 10 }, -1)).toThrow('invalid_amount');
  });
});
