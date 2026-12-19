/**
 * 合作状态（deal status）。所有合作类型共用这一条状态线。
 * 值与数据库枚举 public.deal_status 一一对应。
 */

/** 正常走完的 9 个主状态，按顺序排列。 */
export const MAIN_PATH = [
  'recruiting', // 招募中
  'negotiating', // 洽谈中
  'signed', // 已签约
  'scheduled', // 已排期
  'in_progress', // 进行中
  'awaiting_completion', // 待确认完工
  'awaiting_settlement', // 待结返佣（非转单：待付款）
  'settled', // 已结清
  'reviewed', // 已评价
] as const;

/** 提前结束和出问题时的 3 个出口。 */
export const EXIT_STATUSES = [
  'closed', // 已关闭：没成交就结束（无人感兴趣、发单方收回、过期）
  'cancelled', // 已取消：签约后取消
  'disputed', // 纠纷中：平台人工处理
] as const;

export const DEAL_STATUSES = [...MAIN_PATH, ...EXIT_STATUSES] as const;

export type DealStatus = (typeof DEAL_STATUSES)[number];

/** 走到这里就不会再变。纠纷中不是终点，由平台裁定后离开。 */
export const TERMINAL_STATUSES: readonly DealStatus[] = ['reviewed', 'closed', 'cancelled'];

export function isDealStatus(value: unknown): value is DealStatus {
  return typeof value === 'string' && (DEAL_STATUSES as readonly string[]).includes(value);
}

export function isTerminal(status: DealStatus): boolean {
  return TERMINAL_STATUSES.includes(status);
}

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
