/**
 * 两套协议模板：转单和分包。
 * - 转单：接单方对终端客户负责，接单方按订单不含 moms 的金额付返佣给发单方。
 * - 分包：发单方对终端客户负责，发单方按接受的报价付款给接单方。
 * - 两套都有一条：客户不接受换公司时，可以无责取消。
 *
 * 签协议时，平台把当时显示的条款原文（clauses）连同同意时间一起存进 agreements 表，
 * 以后模板改了，已签的协议不受影响。
 *
 * 草稿：条款文字上线前要请律师或 IVSR 过一遍（见架构文档「合规与信任」），这不是法律意见。
 */
import { computeCommission, DEFAULT_PAYMENT_DUE_DAYS, type CommissionTerms } from '../deal/commission.js';
import type { DealType } from '../deal/statuses.js';

export type AgreementLocale = 'da' | 'en' | 'zh';
export type AgreementTemplateId = 'referral_v1' | 'subcontract_v1';
export type ClauseKey =
  | 'scope'
  | 'customer_responsibility'
  | 'payment'
  | 'free_cancel_if_customer_declines'
  | 'customer_data'
  | 'disputes';

/** 每套模板都必须有的条款。数据库也检查签下的协议里有这几条。 */
export const REQUIRED_CLAUSES: readonly ClauseKey[] = [
  'scope',
  'customer_responsibility',
  'payment',
  'free_cancel_if_customer_declines',
  'customer_data',
  'disputes',
];

export interface AgreementTemplate {
  readonly id: AgreementTemplateId;
  /** 用在哪种合作上。 */
  readonly dealType: DealType;
  /** 谁对终端客户负责。 */
  readonly customerResponsible: 'poster' | 'receiver';
  /** 是否必须带返佣条件。 */
  readonly requiresCommission: boolean;
  readonly clauses: Readonly<Record<ClauseKey, Readonly<Record<AgreementLocale, string>>>>;
}

const FREE_CANCEL = {
  zh: '如果终端客户不接受换一家公司来做，任何一方都可以无责取消本次合作：不付返佣或款项，不扣信用分。',
  da: 'Hvis slutkunden ikke accepterer, at et andet firma udfører opgaven, kan begge parter annullere samarbejdet uden ansvar: der betales ingen provision eller betaling, og ingen af parterne mister point i deres troværdighedsscore.',
  en: 'If the end customer does not accept another company doing the job, either party may cancel this deal without liability: no commission or payment is due and neither trust score is affected.',
} as const;

const CUSTOMER_DATA = {
  zh: '终端客户的姓名、电话和地址只用于完成本单，不得转给第三方，也不得用于营销。合作结束后按平台的期限删除。',
  da: 'Slutkundens navn, telefonnummer og adresse må kun bruges til at udføre denne opgave. Oplysningerne må ikke videregives eller bruges til markedsføring og slettes efter platformens frister, når samarbejdet er afsluttet.',
  en: "The end customer's name, phone number and address may only be used to carry out this job. They may not be passed on or used for marketing, and are deleted on the platform's schedule once the deal ends.",
} as const;

const DISPUTES = {
  zh: '有争议时，先由平台根据本协议、完工照片和合作日志调解。',
  da: 'Ved uenighed mægler platformen først på grundlag af denne aftale, billeder af det udførte arbejde og samarbejdsloggen.',
  en: 'In a disagreement, the platform first mediates on the basis of this agreement, the completion photos and the deal log.',
} as const;

export const AGREEMENT_TEMPLATES: Readonly<Record<AgreementTemplateId, AgreementTemplate>> = {
  referral_v1: {
    id: 'referral_v1',
    dealType: 'referral',
    customerResponsible: 'receiver',
    requiresCommission: true,
    clauses: {
      scope: {
        zh: '发单方把这单活转给接单方。接单方以自己的名义和终端客户签约、施工、收款。',
        da: 'Afsender overdrager denne opgave til modtager. Modtager indgår aftale med slutkunden, udfører arbejdet og fakturerer kunden i eget navn.',
        en: 'The poster hands this job over to the receiver. The receiver contracts with the end customer, does the work and invoices the customer in its own name.',
      },
      customer_responsibility: {
        zh: '接单方对终端客户负全部责任：报价、施工质量、保修、保险和售后。发单方不对施工承担责任。',
        da: 'Modtager har det fulde ansvar over for slutkunden: tilbud, kvalitet, garanti, forsikring og efterservice. Afsender hæfter ikke for arbejdet.',
        en: 'The receiver is fully responsible to the end customer: quote, quality, warranty, insurance and after-sales. The poster is not liable for the work.',
      },
      payment: {
        zh: '接单方按订单不含增值税（moms）的金额，向发单方支付返佣 {commission}，在完工确认后 {due_days} 天内付清。发单方向接单方开发票。',
        da: 'Modtager betaler afsender en provision på {commission} af ordrens beløb ekskl. moms senest {due_days} dage efter, at arbejdet er godkendt. Afsender fakturerer modtager.',
        en: "The receiver pays the poster a commission of {commission} of the job amount excluding VAT (moms), within {due_days} days after completion is confirmed. The poster invoices the receiver.",
      },
      free_cancel_if_customer_declines: FREE_CANCEL,
      customer_data: CUSTOMER_DATA,
      disputes: DISPUTES,
    },
  },
  subcontract_v1: {
    id: 'subcontract_v1',
    dealType: 'subcontract',
    customerResponsible: 'poster',
    requiresCommission: false,
    clauses: {
      scope: {
        zh: '发单方把自己承接的部分工作分包给接单方。发单方仍是终端客户的合同方。',
        da: 'Afsender giver en del af sit eget arbejde i underentreprise til modtager. Afsender er fortsat slutkundens aftalepart.',
        en: "The poster subcontracts part of its own work to the receiver. The poster remains the end customer's contracting party.",
      },
      customer_responsibility: {
        zh: '发单方对终端客户负责：施工质量、保修和售后。接单方按约定的质量向发单方交付，对发单方负责。',
        da: 'Afsender er ansvarlig over for slutkunden for kvalitet, garanti og efterservice. Modtager leverer den aftalte kvalitet og er ansvarlig over for afsender.',
        en: 'The poster is responsible to the end customer for quality, warranty and after-sales. The receiver delivers the agreed quality and is responsible to the poster.',
      },
      payment: {
        zh: '发单方按接受的报价向接单方付款（不含 moms 的金额，加上依法应付的 moms），在完工确认后 {due_days} 天内付清。接单方向发单方开发票。',
        da: 'Afsender betaler modtager efter det accepterede tilbud (beløb ekskl. moms plus moms efter loven) senest {due_days} dage efter, at arbejdet er godkendt. Modtager fakturerer afsender.',
        en: 'The poster pays the receiver according to the accepted quote (amount excluding VAT plus any VAT due) within {due_days} days after completion is confirmed. The receiver invoices the poster.',
      },
      free_cancel_if_customer_declines: FREE_CANCEL,
      customer_data: CUSTOMER_DATA,
      disputes: DISPUTES,
    },
  },
};

/** 每种合作类型用哪套模板。v1 只开转单和分包；其他类型以后再加自己的模板。 */
export function templateForDealType(type: DealType): AgreementTemplateId | null {
  return Object.values(AGREEMENT_TEMPLATES).find((t) => t.dealType === type)?.id ?? null;
}

export interface RenderedClause {
  readonly key: ClauseKey;
  readonly text: string;
}

function describeCommission(terms: CommissionTerms, locale: AgreementLocale): string {
  if (terms.kind === 'percent') return `${terms.value}%`;
  const amount = computeCommission(terms, 0).toFixed(2);
  return locale === 'zh' ? `${amount} 丹麦克朗` : `${amount} DKK`;
}

/**
 * 按模板和条件生成条款原文，签协议时原样存进 agreements.clauses。
 * paymentDueDays 要和存进 agreements.payment_due_days 的是同一个数：结算单的截止日按它算。
 */
export function renderAgreement(
  id: AgreementTemplateId,
  locale: AgreementLocale,
  terms: { commission?: CommissionTerms; paymentDueDays?: number } = {},
): RenderedClause[] {
  const template = AGREEMENT_TEMPLATES[id];
  if (template.requiresCommission && terms.commission === undefined) throw new Error('commission_required');
  const dueDays = terms.paymentDueDays ?? DEFAULT_PAYMENT_DUE_DAYS;
  const commission = terms.commission ? describeCommission(terms.commission, locale) : '';
  return REQUIRED_CLAUSES.map((key) => ({
    key,
    text: template.clauses[key][locale].replace('{commission}', commission).replace('{due_days}', String(dueDays)),
  }));
}
