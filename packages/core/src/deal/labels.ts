import type { DealStatus, DealType } from './statuses.js';

/**
 * 状态名称和消息列表上的状态标签（中文）。丹麦语、英语在第 6 步放进 packages/i18n。
 * 同一个状态，发单方和接单方看到的字不一样，和闲鱼「待付款」「待发货」一个思路。
 */
export type Side = 'poster' | 'receiver';

const STATUS_NAMES: Record<DealStatus, string> = {
  recruiting: '招募中',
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
  recruiting: { poster: '等人感兴趣', receiver: '可以点感兴趣' },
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

/** 不是转单的合作：发单方付款给接单方，「待结返佣」换成「待付款」。 */
const NON_REFERRAL_SETTLEMENT: { name: string; side: Record<Side, string> } = {
  name: '待付款',
  side: { poster: '待付款', receiver: '待收款' },
};

export function statusName(status: DealStatus, type: DealType): string {
  if (status === 'awaiting_settlement' && type !== 'referral') return NON_REFERRAL_SETTLEMENT.name;
  return STATUS_NAMES[status];
}

export function statusLabel(status: DealStatus, type: DealType, side: Side): string {
  if (status === 'awaiting_settlement' && type !== 'referral') return NON_REFERRAL_SETTLEMENT.side[side];
  return SIDE_LABELS[status][side];
}
