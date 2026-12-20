import type { Actor, DealFacts, DealSnapshot, DealStatus, DealType, MemberRole } from '../src/index.js';

export const POSTER = 'company-poster';
export const RECEIVER = 'company-receiver';
export const OUTSIDER = 'company-outsider';

export function deal(status: DealStatus, type: DealType = 'referral'): DealSnapshot {
  return { type, status, posterCompanyId: POSTER, receiverCompanyId: RECEIVER };
}

export const ALL_FACTS: DealFacts = { termsAgreed: true, finalAmountSet: true, autoConfirmDue: true, autoSettleDue: true };
export const NO_FACTS: DealFacts = { termsAgreed: false, finalAmountSet: false, autoConfirmDue: false, autoSettleDue: false };

export const poster = (memberRole: MemberRole = 'owner'): Actor => ({ kind: 'company', companyId: POSTER, memberRole });
export const receiver = (memberRole: MemberRole = 'owner'): Actor => ({ kind: 'company', companyId: RECEIVER, memberRole });
export const outsider = (memberRole: MemberRole = 'owner'): Actor => ({ kind: 'company', companyId: OUTSIDER, memberRole });
export const platform: Actor = { kind: 'platform' };
export const system: Actor = { kind: 'system' };
