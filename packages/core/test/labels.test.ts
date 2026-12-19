import { describe, expect, it } from 'vitest';
import { DEAL_STATUSES, DEAL_TYPES, statusLabel, statusName, type DealStatus } from '../src/index.js';

/** 架构文档「合作状态机」一节的表格，逐字照抄。 */
const DOC_TABLE: Array<[string, DealStatus, string, string]> = [
  ['招募中', 'recruiting', '等人感兴趣', '可以点感兴趣'],
  ['洽谈中', 'negotiating', '待选定', '等对方选定'],
  ['已签约', 'signed', '等对方约时间', '待约上门时间'],
  ['已排期', 'scheduled', '待上门', '待上门'],
  ['进行中', 'in_progress', '进行中', '进行中'],
  ['待确认完工', 'awaiting_completion', '待你确认完工', '等对方确认'],
  ['待结返佣', 'awaiting_settlement', '待收返佣', '待付返佣'],
  ['已结清', 'settled', '待评价', '待评价'],
  ['已评价', 'reviewed', '已完成', '已完成'],
  ['已关闭', 'closed', '已关闭', '已关闭'],
  ['已取消', 'cancelled', '已取消', '已取消'],
  ['纠纷中', 'disputed', '平台处理中', '平台处理中'],
];

describe('状态标签（转单）', () => {
  it('覆盖全部 12 个状态', () => {
    expect(DOC_TABLE.map((r) => r[1]).sort()).toEqual([...DEAL_STATUSES].sort());
  });
  it.each(DOC_TABLE)('%s', (name, status, posterLabel, receiverLabel) => {
    expect(statusName(status, 'referral')).toBe(name);
    expect(statusLabel(status, 'referral', 'poster')).toBe(posterLabel);
    expect(statusLabel(status, 'referral', 'receiver')).toBe(receiverLabel);
  });
});

describe('不是转单的合作', () => {
  it.each(DEAL_TYPES.filter((t) => t !== 'referral'))('%s：「待结返佣」换成「待付款」，其余不变', (type) => {
    expect(statusName('awaiting_settlement', type)).toBe('待付款');
    expect(statusLabel('awaiting_settlement', type, 'poster')).toBe('待付款');
    expect(statusLabel('awaiting_settlement', type, 'receiver')).toBe('待收款');
    for (const s of DEAL_STATUSES.filter((x) => x !== 'awaiting_settlement')) {
      expect(statusName(s, type)).toBe(statusName(s, 'referral'));
      expect(statusLabel(s, type, 'poster')).toBe(statusLabel(s, 'referral', 'poster'));
      expect(statusLabel(s, type, 'receiver')).toBe(statusLabel(s, 'referral', 'receiver'));
    }
  });
});
