import {
  END_REASONS,
  isDealStatus,
  isTerminal,
  type DealStatus,
  type DealType,
  type EndReason,
  type MemberRole,
} from './statuses.js';
import { findRule, TRANSITIONS, type ActorKind, type GuardName, type TransitionRule } from './transitions.js';

/** 一笔合作就是一对公司：发单方和点了感兴趣的接单方。 */
export interface DealSnapshot {
  readonly type: DealType;
  readonly status: DealStatus;
  readonly posterCompanyId: string;
  readonly receiverCompanyId: string;
}

/** 操作人：某家公司的某个成员，或平台运营，或服务端自动任务。 */
export type Actor =
  | { readonly kind: 'company'; readonly companyId: string; readonly memberRole: MemberRole }
  | { readonly kind: 'platform' }
  | { readonly kind: 'system' };

/** 状态机需要的事实，由服务端查好传入。 */
export interface DealFacts {
  readonly termsAgreed: boolean;
  readonly finalAmountSet: boolean;
  readonly autoConfirmDue: boolean;
  readonly autoSettleDue: boolean;
}

export type TransitionError =
  | { readonly code: 'unknown_status'; readonly status: unknown }
  | { readonly code: 'same_status' }
  | { readonly code: 'from_terminal' }
  | { readonly code: 'transition_not_allowed' }
  | { readonly code: 'actor_not_allowed'; readonly allowed: readonly ActorKind[] }
  | { readonly code: 'role_not_allowed'; readonly allowed: readonly MemberRole[] }
  | { readonly code: 'guard_failed'; readonly guard: GuardName }
  | { readonly code: 'invalid_reason'; readonly reason: string };

export type TransitionResult =
  | {
      readonly ok: true;
      readonly from: DealStatus;
      readonly to: DealStatus;
      readonly action: string;
      /** 操作人以哪种身份通过了检查，写进合作日志。 */
      readonly actingAs: ActorKind;
    }
  | { readonly ok: false; readonly error: TransitionError };

/** 付钱的一方：转单是接单方付返佣，其他类型是发单方付款。 */
export function payerCompanyId(deal: DealSnapshot): string {
  return deal.type === 'referral' ? deal.receiverCompanyId : deal.posterCompanyId;
}

/** 收钱的一方。 */
export function payeeCompanyId(deal: DealSnapshot): string {
  return deal.type === 'referral' ? deal.posterCompanyId : deal.receiverCompanyId;
}

/** 这个操作人在这笔合作里可以算作哪些身份。 */
export function actorKinds(deal: DealSnapshot, actor: Actor): ActorKind[] {
  if (actor.kind === 'platform') return ['platform'];
  if (actor.kind === 'system') return ['system'];
  const id = actor.companyId;
  const kinds: ActorKind[] = [];
  if (id === deal.posterCompanyId) kinds.push('poster');
  if (id === deal.receiverCompanyId) kinds.push('receiver');
  if (id === payerCompanyId(deal)) kinds.push('payer');
  if (id === payeeCompanyId(deal)) kinds.push('payee');
  return kinds;
}

function guardHolds(guard: GuardName, facts: DealFacts): boolean {
  switch (guard) {
    case 'terms_agreed':
      return facts.termsAgreed;
    case 'final_amount_set':
      return facts.finalAmountSet;
    case 'auto_confirm_due':
      return facts.autoConfirmDue;
    case 'auto_settle_due':
      return facts.autoSettleDue;
  }
}

/** 结束原因是否可以用在这个目标状态上、由以这个身份操作的人填写。 */
export function reasonAllowed(to: DealStatus, reason: string, actingAs: ActorKind): boolean {
  const entry = END_REASONS.find((r) => r.status === to && r.reason === reason);
  return entry !== undefined && (entry.by as readonly string[]).includes(actingAs);
}

function check(rule: TransitionRule, deal: DealSnapshot, actor: Actor, facts: DealFacts): TransitionResult {
  const kinds = actorKinds(deal, actor);
  const actingAs = rule.actors.find((a) => kinds.includes(a));
  if (actingAs === undefined) {
    return { ok: false, error: { code: 'actor_not_allowed', allowed: rule.actors } };
  }
  if (actor.kind === 'company' && !rule.memberRoles.includes(actor.memberRole)) {
    return { ok: false, error: { code: 'role_not_allowed', allowed: rule.memberRoles } };
  }
  const guards = actingAs === 'system' ? [...rule.guards, ...rule.systemGuards] : rule.guards;
  for (const guard of guards) {
    if (!guardHolds(guard, facts)) return { ok: false, error: { code: 'guard_failed', guard } };
  }
  return { ok: true, from: rule.from, to: rule.to, action: rule.action, actingAs };
}

/**
 * 纯函数：判断这次状态变化能不能做。不改任何东西，不查库。
 * 服务端函数 private.apply_transition 做同样的检查，规则表由 TRANSITIONS 生成。
 */
export function transition(
  deal: DealSnapshot,
  to: unknown,
  actor: Actor,
  facts: DealFacts,
  reason?: EndReason | string,
): TransitionResult {
  if (!isDealStatus(deal.status)) return { ok: false, error: { code: 'unknown_status', status: deal.status } };
  if (!isDealStatus(to)) return { ok: false, error: { code: 'unknown_status', status: to } };
  if (deal.status === to) return { ok: false, error: { code: 'same_status' } };
  if (isTerminal(deal.status)) return { ok: false, error: { code: 'from_terminal' } };
  const rule = findRule(deal.status, to);
  if (rule === undefined) return { ok: false, error: { code: 'transition_not_allowed' } };
  const result = check(rule, deal, actor, facts);
  if (!result.ok) return result;
  const isEnd = to === 'closed' || to === 'cancelled';
  if (reason !== undefined && (!isEnd || !reasonAllowed(to, reason, result.actingAs))) {
    return { ok: false, error: { code: 'invalid_reason', reason } };
  }
  return result;
}

/** 这个操作人现在能把这笔合作推到哪些状态，用来决定显示哪些按钮。 */
export function availableTransitions(deal: DealSnapshot, actor: Actor, facts: DealFacts): DealStatus[] {
  return TRANSITIONS.filter((r) => r.from === deal.status)
    .filter((r) => check(r, deal, actor, facts).ok)
    .map((r) => r.to);
}
