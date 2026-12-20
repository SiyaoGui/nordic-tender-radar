import type { DealStatus, DealType, EndReason, PostStatus } from './statuses.js';

/**
 * 状态名称和消息列表上的状态标签（中文）。丹麦语、英语在第 6 步放进 packages/i18n。
 * 同一个状态，发单方和接单方看到的字不一样，和闲鱼「待付款」「待发货」一个思路。
 */
export type Side = 'poster' | 'receiver';

/** 帖子在招募时（post_status = open）的「招募中」。发单方看自己的帖子，其他公司看别人的帖子。 */
export function postStatusName(status: PostStatus): string {
  return { draft: '草稿', open: '招募中', closed: '已关闭' }[status];
}

export function postStatusLabel(status: PostStatus, side: 'poster' | 'viewer'): string {
  if (status === 'open') return side === 'poster' ? '等人感兴趣' : '可以点感兴趣';
  return postStatusName(status);
}

const STATUS_NAMES: Record<DealStatus, string> = {
  negotiating: '洽谈中',
  signed: '已签约',
  scheduled: '已排期',
  in_progress: '进行中',
  awaiting_completion: '待确认完工',
  awaiting_settlement: '待结返佣',
  settled: '已结清',
  reviewed: '已评价',
  closed: '已关闭',
  cancelled: '已取消',
  disputed: '纠纷中',
};

const SIDE_LABELS: Record<DealStatus, Record<Side, string>> = {
  negotiating: { poster: '待选定', receiver: '等对方选定' },
  signed: { poster: '等对方约时间', receiver: '待约上门时间' },
  scheduled: { poster: '待上门', receiver: '待上门' },
  in_progress: { poster: '进行中', receiver: '进行中' },
  awaiting_completion: { poster: '待你确认完工', receiver: '等对方确认' },
  awaiting_settlement: { poster: '待收返佣', receiver: '待付返佣' },
  settled: { poster: '待评价', receiver: '待评价' },
  reviewed: { poster: '已完成', receiver: '已完成' },
  closed: { poster: '已关闭', receiver: '已关闭' },
  cancelled: { poster: '已取消', receiver: '已取消' },
  disputed: { poster: '平台处理中', receiver: '平台处理中' },
};

/** 标签需要的额外事实：结束原因、付款方是否已点「已付」。 */
export interface LabelContext {
  readonly endReason?: EndReason | null;
  readonly paymentMarked?: boolean;
}

export function statusName(status: DealStatus, type: DealType): string {
  if (status === 'awaiting_settlement' && type !== 'referral') return '待付款';
  return STATUS_NAMES[status];
}

function settlementLabel(type: DealType, side: Side, paymentMarked: boolean): string {
  const referral = type === 'referral';
  // 转单：接单方付返佣；其他类型：发单方付款
  const payer = (referral && side === 'receiver') || (!referral && side === 'poster');
  const what = referral ? '返佣' : '款';
  if (!paymentMarked) {
    if (referral) return payer ? '待付返佣' : '待收返佣';
    return payer ? '待付款' : '待收款';
  }
  return payer ? `已付${what}，等对方确认` : `对方已付${what}，待确认收到`;
}

export function statusLabel(status: DealStatus, type: DealType, side: Side, context: LabelContext = {}): string {
  if (status === 'awaiting_settlement') return settlementLabel(type, side, context.paymentMarked ?? false);
  if (status === 'closed' && context.endReason === 'other_company_selected' && side === 'receiver') {
    return '已选定其他公司';
  }
  return SIDE_LABELS[status][side];
}
