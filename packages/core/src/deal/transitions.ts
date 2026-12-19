import type { DealStatus, MemberRole } from './statuses.js';

/**
 * 谁在操作。poster/receiver 是固定的发单方、接单方；
 * payer/payee 按合作类型推出来：转单是接单方付返佣给发单方，其他类型是发单方付款给接单方。
 * platform 是平台运营人员，system 是服务端自动任务（定时任务、Stripe 回调等）。
 */
export const ACTOR_KINDS = ['poster', 'receiver', 'payer', 'payee', 'platform', 'system'] as const;
export type ActorKind = (typeof ACTOR_KINDS)[number];

/** 状态变化前必须成立的条件。事实由调用方（服务端函数）查好传进来，状态机本身不查库。 */
export const GUARDS = [
  'receiver_chosen', // 已选定接单方
  'terms_agreed', // 转单：双方同意了返佣协议；其他类型：有一份被接受的报价或双方同意的协议
  'final_amount_set', // 完工时填了最终金额
] as const;
export type GuardName = (typeof GUARDS)[number];

export interface TransitionRule {
  readonly from: DealStatus;
  readonly to: DealStatus;
  /** 写进合作日志的动作名。 */
  readonly action: string;
  readonly actors: readonly ActorKind[];
  /** 以公司身份操作时，操作人在本公司的角色必须在这里面。platform 和 system 不受限。 */
  readonly memberRoles: readonly MemberRole[];
  readonly guards: readonly GuardName[];
}

/** 涉及钱和合同：老板、管理员。 */
const MANAGERS: readonly MemberRole[] = ['owner', 'admin'];
/** 日常调度：再加上调度。 */
const OPERATORS: readonly MemberRole[] = ['owner', 'admin', 'dispatcher'];
/** 现场操作：所有人，包括工人。 */
const EVERYONE: readonly MemberRole[] = ['owner', 'admin', 'dispatcher', 'worker'];

function rule(
  from: DealStatus,
  to: DealStatus,
  action: string,
  actors: readonly ActorKind[],
  memberRoles: readonly MemberRole[],
  guards: readonly GuardName[] = [],
): TransitionRule {
  return { from, to, action, actors, memberRoles, guards };
}

/**
 * 全部允许的状态变化。不在这张表里的变化一律拒绝。
 * 这张表同时生成数据库里的 public.deal_transitions（见 sql.ts），两边不会各算各的。
 */
export const TRANSITIONS: readonly TransitionRule[] = [
  // 招募
  rule('recruiting', 'negotiating', 'first_interest', ['system'], EVERYONE),
  rule('negotiating', 'recruiting', 'all_interest_withdrawn', ['system'], EVERYONE),
  rule('recruiting', 'closed', 'close', ['poster', 'platform', 'system'], OPERATORS),
  rule('negotiating', 'closed', 'close', ['poster', 'platform', 'system'], OPERATORS),

  // 签约：双方同意返佣协议（或接受报价）后，由最后同意的一方触发
  rule('negotiating', 'signed', 'sign', ['poster', 'receiver'], MANAGERS, ['receiver_chosen', 'terms_agreed']),

  // 排期、上门、完工
  rule('signed', 'scheduled', 'confirm_schedule', ['poster', 'receiver'], OPERATORS),
  rule('scheduled', 'in_progress', 'start_work', ['receiver', 'system'], EVERYONE),
  rule('in_progress', 'awaiting_completion', 'submit_completion', ['receiver'], EVERYONE, ['final_amount_set']),
  rule('awaiting_completion', 'awaiting_settlement', 'confirm_completion', ['poster', 'system'], OPERATORS),

  // 结算和评价：收钱的一方确认到账，或平台、Stripe 回调确认
  rule('awaiting_settlement', 'settled', 'mark_settled', ['payee', 'platform', 'system'], MANAGERS),
  rule('settled', 'reviewed', 'close_reviews', ['system'], EVERYONE),

  // 取消：签约后、开工前
  rule('signed', 'cancelled', 'cancel', ['poster', 'receiver', 'platform'], MANAGERS),
  rule('scheduled', 'cancelled', 'cancel', ['poster', 'receiver', 'platform'], MANAGERS),

  // 纠纷：上门之后任一方都可以提出
  rule('scheduled', 'disputed', 'open_dispute', ['poster', 'receiver'], OPERATORS),
  rule('in_progress', 'disputed', 'open_dispute', ['poster', 'receiver'], OPERATORS),
  rule('awaiting_completion', 'disputed', 'open_dispute', ['poster', 'receiver'], OPERATORS),
  rule('awaiting_settlement', 'disputed', 'open_dispute', ['poster', 'receiver'], OPERATORS),

  // 纠纷只能由平台裁定
  rule('disputed', 'in_progress', 'resolve_dispute', ['platform'], EVERYONE),
  rule('disputed', 'awaiting_settlement', 'resolve_dispute', ['platform'], EVERYONE),
  rule('disputed', 'settled', 'resolve_dispute', ['platform'], EVERYONE),
  rule('disputed', 'cancelled', 'resolve_dispute', ['platform'], EVERYONE),
];

export function findRule(from: DealStatus, to: DealStatus): TransitionRule | undefined {
  return TRANSITIONS.find((r) => r.from === from && r.to === to);
}
