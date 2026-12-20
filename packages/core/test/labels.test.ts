import { describe, expect, it } from 'vitest';
import { DEAL_STATUSES, DEAL_TYPES, postStatusLabel, statusLabel, statusName, type DealStatus } from '../src/index.js';

/** 架构文档「合作状态机」一节的表格，逐字照抄。「招募中」那一行现在属于帖子。 */
const DOC_TABLE: Array<[string, DealStatus, string, string]> = [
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

describe('帖子：招募中', () => {
  it('发单方看到「等人感兴趣」，其他公司看到「可以点感兴趣」', () => {
    expect(postStatusLabel('open', 'poster')).toBe('等人感兴趣');
    expect(postStatusLabel('open', 'viewer')).toBe('可以点感兴趣');
  });
});

describe('合作状态标签（转单）', () => {
  it('覆盖全部 11 个状态', () => {
    expect(DOC_TABLE.map((r) => r[1]).sort()).toEqual([...DEAL_STATUSES].sort());
  });
  it.each(DOC_TABLE)('%s', (name, status, posterLabel, receiverLabel) => {
    expect(statusName(status, 'referral')).toBe(name);
    expect(statusLabel(status, 'referral', 'poster')).toBe(posterLabel);
    expect(statusLabel(status, 'referral', 'receiver')).toBe(receiverLabel);
  });
  it('选了别家：没选中的接单方看到「已选定其他公司」', () => {
    expect(statusLabel('closed', 'referral', 'receiver', { endReason: 'other_company_selected' })).toBe('已选定其他公司');
    expect(statusLabel('closed', 'referral', 'poster', { endReason: 'other_company_selected' })).toBe('已关闭');
    expect(statusLabel('closed', 'referral', 'receiver', { endReason: 'withdrawn_by_receiver' })).toBe('已关闭');
  });
  it('接单方点了「已付」以后', () => {
    expect(statusLabel('awaiting_settlement', 'referral', 'receiver', { paymentMarked: true })).toBe('已付返佣，等对方确认');
    expect(statusLabel('awaiting_settlement', 'referral', 'poster', { paymentMarked: true })).toBe('对方已付返佣，待确认收到');
  });
});

describe('不是转单的合作', () => {
  it.each(DEAL_TYPES.filter((t) => t !== 'referral'))('%s：「待结返佣」换成「待付款」，其余不变', (type) => {
    expect(statusName('awaiting_settlement', type)).toBe('待付款');
    expect(statusLabel('awaiting_settlement', type, 'poster')).toBe('待付款');
    expect(statusLabel('awaiting_settlement', type, 'receiver')).toBe('待收款');
    expect(statusLabel('awaiting_settlement', type, 'poster', { paymentMarked: true })).toBe('已付款，等对方确认');
    expect(statusLabel('awaiting_settlement', type, 'receiver', { paymentMarked: true })).toBe('对方已付款，待确认收到');
    for (const s of DEAL_STATUSES.filter((x) => x !== 'awaiting_settlement')) {
      expect(statusName(s, type)).toBe(statusName(s, 'referral'));
      expect(statusLabel(s, type, 'poster')).toBe(statusLabel(s, 'referral', 'poster'));
      expect(statusLabel(s, type, 'receiver')).toBe(statusLabel(s, 'referral', 'receiver'));
    }
  });
});
