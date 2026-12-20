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
  'terms_agreed', // 双方老板或管理员同意了这一家的协议（转单：返佣协议；分包：分包协议）
  'final_amount_set', // 完工时填了最终金额（不含 moms）
  'auto_confirm_due', // 点完工已满 7 天，发单方没确认也没提异议
  'auto_settle_due', // 付款方点「已付」已满 7 天，收款方没确认也没提异议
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
  /** 对所有操作人都要成立的条件。 */
  readonly guards: readonly GuardName[];
  /** 只在系统自动推进时才要成立的条件（比如满 7 天）。 */
  readonly systemGuards: readonly GuardName[];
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
  systemGuards: readonly GuardName[] = [],
): TransitionRule {
  return { from, to, action, actors, memberRoles, guards, systemGuards };
}

/**
 * 全部允许的状态变化。不在这张表里的变化一律拒绝。
 * 这张表同时生成数据库里的 public.deal_transitions（见 sql.ts），两边不会各算各的。
 *
 * 创建合作不是状态变化：公司点感兴趣时，服务端函数 express_interest 直接建一笔「洽谈中」的合作。
 */
export const TRANSITIONS: readonly TransitionRule[] = [
  // 洽谈：签下协议的那一刻，服务端在同一个事务里关掉同帖其他几笔（原因 other_company_selected）
  rule('negotiating', 'signed', 'sign', ['poster', 'receiver'], MANAGERS, ['terms_agreed']),
  rule('negotiating', 'closed', 'close', ['poster', 'receiver', 'platform', 'system'], OPERATORS),

  // 排期、上门、完工。「进行中」不强制，可以从已排期直接点完工
  rule('signed', 'scheduled', 'confirm_schedule', ['poster', 'receiver'], OPERATORS),
  rule('scheduled', 'in_progress', 'start_work', ['receiver', 'system'], EVERYONE),
  rule('scheduled', 'awaiting_completion', 'submit_completion', ['receiver'], EVERYONE, ['final_amount_set']),
  rule('in_progress', 'awaiting_completion', 'submit_completion', ['receiver'], EVERYONE, ['final_amount_set']),
  // 发单方确认完工；7 天没确认也没提异议，系统自动确认
  rule('awaiting_completion', 'awaiting_settlement', 'confirm_completion', ['poster', 'system'], OPERATORS, [], ['auto_confirm_due']),

  // 结算两步：付款方点「已付」（填流水号或发票号，不改状态，只记字段），收款方点「已收到」；
  // 7 天没确认也没提异议，系统自动结清
  rule('awaiting_settlement', 'settled', 'confirm_payment', ['payee', 'platform', 'system'], MANAGERS, [], ['auto_settle_due']),
  // 评价不强制：双方都评了才进入已评价
  rule('settled', 'reviewed', 'close_reviews', ['system'], EVERYONE),

  // 取消：签约后、开工前。客户不接受换公司时用原因 customer_declined_switch，无责
  rule('signed', 'cancelled', 'cancel', ['poster', 'receiver', 'platform'], MANAGERS),
  rule('scheduled', 'cancelled', 'cancel', ['poster', 'receiver', 'platform'], MANAGERS),

  // 纠纷：排期以后任一方都可以提出
  rule('scheduled', 'disputed', 'open_dispute', ['poster', 'receiver'], OPERATORS),
  rule('in_progress', 'disputed', 'open_dispute', ['poster', 'receiver'], OPERATORS),
  rule('awaiting_completion', 'disputed', 'open_dispute', ['poster', 'receiver'], OPERATORS),
  rule('awaiting_settlement', 'disputed', 'open_dispute', ['poster', 'receiver'], OPERATORS),

  // 纠纷只能由平台裁定
  rule('disputed', 'in_progress', 'resolve_dispute', ['platform'], EVERYONE),
  // 裁定到结算或结清，必须已经有最终金额（不然返佣会按 0 算）
  rule('disputed', 'awaiting_settlement', 'resolve_dispute', ['platform'], EVERYONE, ['final_amount_set']),
  rule('disputed', 'settled', 'resolve_dispute', ['platform'], EVERYONE, ['final_amount_set']),
  rule('disputed', 'cancelled', 'resolve_dispute', ['platform'], EVERYONE),
];

export function findRule(from: DealStatus, to: DealStatus): TransitionRule | undefined {
  return TRANSITIONS.find((r) => r.from === from && r.to === to);
}
