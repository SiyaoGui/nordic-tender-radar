/**
 * 合作状态（deal status）。所有合作类型共用这一条状态线。
 * 值与数据库枚举 public.deal_status 一一对应。
 *
 * 「招募中」只属于帖子（post_status = open），不属于合作：
 * 每家点感兴趣的公司各开一笔合作，从「洽谈中」开始。
 */

/** 正常走完的主状态，按顺序排列。「进行中」和「已评价」可以跳过。 */
export const MAIN_PATH = [
  'negotiating', // 洽谈中
  'signed', // 已签约
  'scheduled', // 已排期
  'in_progress', // 进行中（可跳过：接单方可以从已排期直接点完工）
  'awaiting_completion', // 待确认完工
  'awaiting_settlement', // 待结返佣（非转单：待付款）
  'settled', // 已结清：合作算走完
  'reviewed', // 已评价（可选：双方都评了才进入）
] as const;

/** 提前结束和出问题时的 3 个出口。 */
export const EXIT_STATUSES = [
  'closed', // 已关闭：没签约就结束（对方撤回、发单方谢绝、选了别家、帖子关闭）
  'cancelled', // 已取消：签约后、开工前取消
  'disputed', // 纠纷中：平台人工处理
] as const;

export const DEAL_STATUSES = [...MAIN_PATH, ...EXIT_STATUSES] as const;
export type DealStatus = (typeof DEAL_STATUSES)[number];

/** 新合作的起点：公司点感兴趣时创建。 */
export const INITIAL_DEAL_STATUS: DealStatus = 'negotiating';

/** 走到这里就不会再变。纠纷中不是终点，由平台裁定后离开。 */
export const TERMINAL_STATUSES: readonly DealStatus[] = ['reviewed', 'closed', 'cancelled'];

/** 合作算走完：评价不强制，已结清就算完成。 */
export const COMPLETED_STATUSES: readonly DealStatus[] = ['settled', 'reviewed'];

/**
 * 签约以后的状态。一条帖子同一时间最多一笔合作处在这些状态里，
 * 终端客户信息只对这一笔的接单方解锁。
 */
export const COMMITTED_STATUSES: readonly DealStatus[] = [
  'signed',
  'scheduled',
  'in_progress',
  'awaiting_completion',
  'awaiting_settlement',
  'settled',
  'reviewed',
  'disputed',
];

export function isDealStatus(value: unknown): value is DealStatus {
  return typeof value === 'string' && (DEAL_STATUSES as readonly string[]).includes(value);
}

export function isTerminal(status: DealStatus): boolean {
  return TERMINAL_STATUSES.includes(status);
}

/** 帖子状态，值与数据库枚举 public.post_status 一一对应。open 就是「招募中」。 */
export const POST_STATUSES = ['draft', 'open', 'closed'] as const;
export type PostStatus = (typeof POST_STATUSES)[number];

/** 合作类型，值与数据库枚举 public.post_type 一一对应。 */
export const DEAL_TYPES = [
  'referral', // 转单（返佣）
  'subcontract', // 找分包
  'long_term', // 长期合作
  'request', // 发需求
  'joint_bid', // 组队投标
  'group_purchase', // 联合采购
  'training', // 培训
] as const;
export type DealType = (typeof DEAL_TYPES)[number];

/** 公司成员角色，值与数据库枚举 public.member_role 一一对应。 */
export const MEMBER_ROLES = ['owner', 'admin', 'dispatcher', 'worker'] as const;
export type MemberRole = (typeof MEMBER_ROLES)[number];

/**
 * 合作结束的原因，记在 deals.end_reason。by 是能写这个原因的身份（poster、receiver、platform、system），
 * 比如发单方不能以「接单方撤回」关掉一笔，客户端也不能写「已选定其他公司」。
 */
export const END_REASONS = [
  { status: 'closed', reason: 'withdrawn_by_receiver', by: ['receiver'] }, // 接单方撤回
  { status: 'closed', reason: 'declined_by_poster', by: ['poster'] }, // 发单方谢绝这一家
  { status: 'closed', reason: 'other_company_selected', by: ['system'] }, // 发单方和别家签了
  { status: 'closed', reason: 'post_closed', by: ['system'] }, // 帖子关闭
  { status: 'closed', reason: 'expired', by: ['system'] }, // 过期
  { status: 'closed', reason: 'platform_removed', by: ['platform'] }, // 平台下架
  { status: 'cancelled', reason: 'customer_declined_switch', by: ['poster', 'receiver'] }, // 客户不接受换公司：无责取消
  { status: 'cancelled', reason: 'mutual_agreement', by: ['poster', 'receiver'] }, // 双方协商取消
  { status: 'cancelled', reason: 'platform_resolution', by: ['platform'] }, // 平台裁定取消
  { status: 'cancelled', reason: 'other', by: ['poster', 'receiver', 'platform'] },
] as const satisfies ReadonlyArray<{ status: DealStatus; reason: string; by: ReadonlyArray<'poster' | 'receiver' | 'platform' | 'system'> }>;

/** 不给原因时，按目标状态和操作身份取的默认原因。 */
export function defaultEndReason(to: 'closed' | 'cancelled', actingAs: string): EndReason {
  if (to === 'closed') {
    if (actingAs === 'receiver') return 'withdrawn_by_receiver';
    if (actingAs === 'poster') return 'declined_by_poster';
    if (actingAs === 'platform') return 'platform_removed';
    return 'expired';
  }
  return actingAs === 'platform' ? 'platform_resolution' : 'other';
}
export type EndReason = (typeof END_REASONS)[number]['reason'];

/** 同一家公司对同一条帖子最多开几笔合作（撤回后再点感兴趣也算一笔），防止反复刷。 */
export const MAX_DEALS_PER_COMPANY_PER_POST = 3;

/** 自动推进的期限（天）。数据库里的 private.deal_timers 由这里生成。 */
export const DEAL_TIMERS = {
  /** 接单方点完工后，发单方这么多天既不确认也不提异议，自动算完工。 */
  auto_confirm_completion: 7,
  /** 付款方点「已付」后，收款方这么多天既不确认也不提异议，自动结清。 */
  auto_settle: 7,
} as const;
