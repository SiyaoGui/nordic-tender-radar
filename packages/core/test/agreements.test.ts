import { describe, expect, it } from 'vitest';
import {
  AGREEMENT_TEMPLATES,
  REQUIRED_CLAUSES,
  renderAgreement,
  templateForDealType,
  type AgreementLocale,
} from '../src/index.js';

const LOCALES: AgreementLocale[] = ['zh', 'da', 'en'];

describe('两套协议模板', () => {
  it('转单由接单方对终端客户负责，分包由发单方负责', () => {
    expect(AGREEMENT_TEMPLATES.referral_v1.customerResponsible).toBe('receiver');
    expect(AGREEMENT_TEMPLATES.subcontract_v1.customerResponsible).toBe('poster');
    expect(AGREEMENT_TEMPLATES.referral_v1.clauses.customer_responsibility.zh).toContain('接单方对终端客户负全部责任');
    expect(AGREEMENT_TEMPLATES.subcontract_v1.clauses.customer_responsibility.zh).toContain('发单方对终端客户负责');
  });

  it('合作类型对应模板', () => {
    expect(templateForDealType('referral')).toBe('referral_v1');
    expect(templateForDealType('subcontract')).toBe('subcontract_v1');
    expect(templateForDealType('training')).toBeNull();
  });

  it.each(['referral_v1', 'subcontract_v1'] as const)('%s：三种语言都有「客户不接受换公司时可无责取消」', (id) => {
    for (const locale of LOCALES) {
      const clauses = renderAgreement(id, locale, { commission: { kind: 'percent', value: 10 } });
      expect(clauses.map((c) => c.key)).toEqual(REQUIRED_CLAUSES);
      const cancel = clauses.find((c) => c.key === 'free_cancel_if_customer_declines')!.text;
      expect(cancel.length).toBeGreaterThan(20);
      for (const c of clauses) expect(c.text).not.toMatch(/[{}]/); // 占位符都替换掉了
    }
  });

  it('转单的付款条款写明按不含 moms 的金额算', () => {
    const text = (locale: AgreementLocale) =>
      renderAgreement('referral_v1', locale, { commission: { kind: 'percent', value: 10 }, paymentDueDays: 14 }).find((c) => c.key === 'payment')!.text;
    expect(text('zh')).toContain('不含增值税');
    expect(text('zh')).toContain('10%');
    expect(text('zh')).toContain('14 天');
    expect(text('da')).toContain('ekskl. moms');
    expect(text('en')).toContain('excluding VAT');
  });

  it('转单必须带返佣条件', () => {
    expect(() => renderAgreement('referral_v1', 'zh')).toThrow('commission_required');
    expect(() => renderAgreement('subcontract_v1', 'zh')).not.toThrow();
  });
});
