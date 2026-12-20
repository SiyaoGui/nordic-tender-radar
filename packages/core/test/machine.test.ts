import { describe, expect, it } from 'vitest';
import {
  COMMITTED_STATUSES,
  COMPLETED_STATUSES,
  DEAL_STATUSES,
  DEAL_TYPES,
  END_REASONS,
  EXIT_STATUSES,
  INITIAL_DEAL_STATUS,
  MAIN_PATH,
  MEMBER_ROLES,
  TERMINAL_STATUSES,
  TRANSITIONS,
  actorKinds,
  availableTransitions,
  defaultEndReason,
  payeeCompanyId,
  payerCompanyId,
  reasonAllowed,
  transition,
  type Actor,
  type DealStatus,
} from '../src/index.js';
import { ALL_FACTS, NO_FACTS, POSTER, RECEIVER, deal, outsider, platform, poster, receiver, system } from './fixtures.js';

/**
 * 独立写下的期望：允许的全部状态变化。不从 TRANSITIONS 推出来，
 * 所以改了规则表而没改这里，测试会失败，逼人想清楚。
 */
const EXPECTED_ALLOWED: ReadonlyArray<readonly [DealStatus, DealStatus]> = [
  ['negotiating', 'signed'],
  ['negotiating', 'closed'],
  ['signed', 'scheduled'],
  ['signed', 'cancelled'],
  ['scheduled', 'in_progress'],
  ['scheduled', 'awaiting_completion'], // 「进行中」不强制
  ['scheduled', 'cancelled'],
  ['scheduled', 'disputed'],
  ['in_progress', 'awaiting_completion'],
  ['in_progress', 'disputed'],
  ['awaiting_completion', 'awaiting_settlement'],
  ['awaiting_completion', 'disputed'],
  ['awaiting_settlement', 'settled'],
  ['awaiting_settlement', 'disputed'],
  ['settled', 'reviewed'],
  ['disputed', 'in_progress'],
  ['disputed', 'awaiting_settlement'],
  ['disputed', 'settled'],
  ['disputed', 'cancelled'],
];
const key = (a: string, b: string) => `${a}->${b}`;
const ALLOWED = new Set(EXPECTED_ALLOWED.map(([a, b]) => key(a, b)));

/** 每条允许的变化，谁能做（以 owner 身份，事实全部成立，合作类型为转单）。 */
const WHO_CAN: Record<string, ReadonlyArray<'poster' | 'receiver' | 'outsider' | 'platform' | 'system'>> = {
  'negotiating->signed': ['poster', 'receiver'],
  'negotiating->closed': ['poster', 'receiver', 'platform', 'system'],
  'signed->scheduled': ['poster', 'receiver'],
  'signed->cancelled': ['poster', 'receiver', 'platform'],
  'scheduled->in_progress': ['receiver', 'system'],
  'scheduled->awaiting_completion': ['receiver'],
  'scheduled->cancelled': ['poster', 'receiver', 'platform'],
  'scheduled->disputed': ['poster', 'receiver'],
  'in_progress->awaiting_completion': ['receiver'],
  'in_progress->disputed': ['poster', 'receiver'],
  'awaiting_completion->awaiting_settlement': ['poster', 'system'],
  'awaiting_completion->disputed': ['poster', 'receiver'],
  // 转单：收返佣的是发单方
  'awaiting_settlement->settled': ['poster', 'platform', 'system'],
  'awaiting_settlement->disputed': ['poster', 'receiver'],
  'settled->reviewed': ['system'],
  'disputed->in_progress': ['platform'],
  'disputed->awaiting_settlement': ['platform'],
  'disputed->settled': ['platform'],
  'disputed->cancelled': ['platform'],
};

const ACTORS: Record<string, Actor> = {
  poster: poster(),
  receiver: receiver(),
  outsider: outsider(),
  platform,
  system,
};

describe('状态集合', () => {
  it('8 个主状态（不含帖子的「招募中」），3 个出口，共 11 个', () => {
    expect(MAIN_PATH).toHaveLength(8);
    expect(MAIN_PATH).not.toContain('recruiting');
    expect(EXIT_STATUSES).toEqual(['closed', 'cancelled', 'disputed']);
    expect(DEAL_STATUSES).toHaveLength(11);
    expect(new Set(DEAL_STATUSES).size).toBe(11);
  });

  it('合作从「洽谈中」开始', () => {
    expect(INITIAL_DEAL_STATUS).toBe('negotiating');
    expect(TRANSITIONS.some((r) => r.to === 'negotiating')).toBe(false);
  });

  it('已结清就算走完，评价不强制', () => {
    expect(COMPLETED_STATUSES).toEqual(['settled', 'reviewed']);
  });

  it('「已签约」以后的状态都算占用了这条帖子，关闭和取消不算', () => {
    expect([...COMMITTED_STATUSES].sort()).toEqual(
      DEAL_STATUSES.filter((s) => !['negotiating', 'closed', 'cancelled'].includes(s)).sort(),
    );
  });

  it('规则表和独立写下的期望完全一致', () => {
    const actual = new Set(TRANSITIONS.map((r) => key(r.from, r.to)));
    expect([...actual].sort()).toEqual([...ALLOWED].sort());
    expect(TRANSITIONS).toHaveLength(actual.size);
  });

  it('终点状态没有任何出路', () => {
    for (const s of TERMINAL_STATUSES) expect(TRANSITIONS.filter((r) => r.from === s)).toEqual([]);
  });

  it('从洽谈中出发，每个状态都走得到', () => {
    const seen = new Set<DealStatus>([INITIAL_DEAL_STATUS]);
    let grew = true;
    while (grew) {
      grew = false;
      for (const r of TRANSITIONS) if (seen.has(r.from) && !seen.has(r.to)) (seen.add(r.to), (grew = true));
    }
    expect([...seen].sort()).toEqual([...DEAL_STATUSES].sort());
  });

  it('每个非终点状态都能走到终点，没有死胡同', () => {
    for (const start of DEAL_STATUSES) {
      const seen = new Set<DealStatus>([start]);
      const queue = [start];
      while (queue.length) {
        const s = queue.shift()!;
        for (const r of TRANSITIONS) if (r.from === s && !seen.has(r.to)) (seen.add(r.to), queue.push(r.to));
      }
      expect(TERMINAL_STATUSES.some((t) => seen.has(t)), start).toBe(true);
    }
  });

  it('主路径一步一步都允许', () => {
    for (let i = 0; i + 1 < MAIN_PATH.length; i++) expect(ALLOWED.has(key(MAIN_PATH[i]!, MAIN_PATH[i + 1]!))).toBe(true);
  });
});

describe('11 × 11 全部状态对', () => {
  const pairs = DEAL_STATUSES.flatMap((from) => DEAL_STATUSES.map((to) => [from, to] as const));

  it.each(pairs.filter(([a, b]) => ALLOWED.has(key(a, b))))('允许 %s → %s：谁能做与期望一致', (from, to) => {
    const who = WHO_CAN[key(from, to)]!;
    for (const [name, actor] of Object.entries(ACTORS)) {
      const r = transition(deal(from), to, actor, ALL_FACTS);
      expect(r.ok, `${name} ${from}->${to}`).toBe((who as readonly string[]).includes(name));
      if (r.ok) {
        expect(r.from).toBe(from);
        expect(r.to).toBe(to);
      } else {
        expect(r.error.code).toBe('actor_not_allowed');
      }
    }
  });

  it.each(pairs.filter(([a, b]) => !ALLOWED.has(key(a, b))))('拒绝 %s → %s：任何人都不行', (from, to) => {
    for (const actor of Object.values(ACTORS)) {
      const r = transition(deal(from), to, actor, ALL_FACTS);
      expect(r.ok).toBe(false);
      if (!r.ok) {
        const expected = from === to ? 'same_status' : TERMINAL_STATUSES.includes(from) ? 'from_terminal' : 'transition_not_allowed';
        expect(r.error.code).toBe(expected);
      }
    }
  });

  it('所有合作类型对同一对状态的允许与否一致', () => {
    for (const type of DEAL_TYPES)
      for (const [from, to] of pairs) {
        const anyOk = Object.values(ACTORS).some((a) => transition(deal(from, type), to, a, ALL_FACTS).ok);
        expect(anyOk, `${type} ${from}->${to}`).toBe(ALLOWED.has(key(from, to)));
      }
  });
});

describe('输入校验', () => {
  it('未知的目标状态，包括已经移到帖子上的「招募中」', () => {
    expect(transition(deal('negotiating'), 'shipped', system, ALL_FACTS)).toEqual({
      ok: false,
      error: { code: 'unknown_status', status: 'shipped' },
    });
    const r = transition(deal('negotiating'), 'recruiting', system, ALL_FACTS);
    expect(!r.ok && r.error.code).toBe('unknown_status');
  });
  it('未知的当前状态', () => {
    const r = transition({ ...deal('negotiating'), status: 'bogus' as DealStatus }, 'signed', poster(), ALL_FACTS);
    expect(!r.ok && r.error.code).toBe('unknown_status');
  });
  it('不改输入', () => {
    const d = deal('negotiating');
    const copy = structuredClone(d);
    transition(d, 'signed', poster(), ALL_FACTS);
    expect(d).toEqual(copy);
  });
});

describe('成员角色', () => {
  const cases: Array<[DealStatus, DealStatus, 'poster' | 'receiver', readonly string[]]> = [
    ['negotiating', 'signed', 'poster', ['owner', 'admin']],
    ['negotiating', 'signed', 'receiver', ['owner', 'admin']],
    ['negotiating', 'closed', 'poster', ['owner', 'admin', 'dispatcher']],
    ['negotiating', 'closed', 'receiver', ['owner', 'admin', 'dispatcher']],
    ['signed', 'scheduled', 'receiver', ['owner', 'admin', 'dispatcher']],
    ['signed', 'cancelled', 'poster', ['owner', 'admin']],
    ['scheduled', 'in_progress', 'receiver', ['owner', 'admin', 'dispatcher', 'worker']],
    ['scheduled', 'awaiting_completion', 'receiver', ['owner', 'admin', 'dispatcher', 'worker']],
    ['in_progress', 'awaiting_completion', 'receiver', ['owner', 'admin', 'dispatcher', 'worker']],
    ['awaiting_completion', 'awaiting_settlement', 'poster', ['owner', 'admin', 'dispatcher']],
    ['awaiting_settlement', 'settled', 'poster', ['owner', 'admin']],
    ['in_progress', 'disputed', 'receiver', ['owner', 'admin', 'dispatcher']],
  ];
  it.each(cases)('%s → %s 以 %s 身份：允许的角色 %j', (from, to, side, roles) => {
    for (const role of MEMBER_ROLES) {
      const actor = side === 'poster' ? poster(role) : receiver(role);
      const r = transition(deal(from), to, actor, ALL_FACTS);
      expect(r.ok, role).toBe(roles.includes(role));
      if (!r.ok) expect(r.error.code).toBe('role_not_allowed');
    }
  });

  it('外人无论什么角色都不行', () => {
    for (const r of TRANSITIONS)
      for (const role of MEMBER_ROLES) expect(transition(deal(r.from), r.to, outsider(role), ALL_FACTS).ok).toBe(false);
  });
});

describe('前提条件', () => {
  it('签约要双方同意这一家的协议', () => {
    const r = transition(deal('negotiating'), 'signed', receiver(), { ...ALL_FACTS, termsAgreed: false });
    expect(r).toEqual({ ok: false, error: { code: 'guard_failed', guard: 'terms_agreed' } });
  });
  it('点完工要填最终金额，从已排期或进行中都一样', () => {
    for (const from of ['scheduled', 'in_progress'] as const) {
      const r = transition(deal(from), 'awaiting_completion', receiver('worker'), { ...ALL_FACTS, finalAmountSet: false });
      expect(r).toEqual({ ok: false, error: { code: 'guard_failed', guard: 'final_amount_set' } });
    }
  });
  it('发单方随时可以确认完工；系统要等满 7 天', () => {
    const facts = { ...ALL_FACTS, autoConfirmDue: false };
    expect(transition(deal('awaiting_completion'), 'awaiting_settlement', poster('dispatcher'), facts).ok).toBe(true);
    expect(transition(deal('awaiting_completion'), 'awaiting_settlement', system, facts)).toEqual({
      ok: false,
      error: { code: 'guard_failed', guard: 'auto_confirm_due' },
    });
    expect(transition(deal('awaiting_completion'), 'awaiting_settlement', system, ALL_FACTS).ok).toBe(true);
  });
  it('收款方、平台随时可以确认收款；系统要等付款方点「已付」满 7 天', () => {
    const facts = { ...ALL_FACTS, autoSettleDue: false };
    expect(transition(deal('awaiting_settlement'), 'settled', poster(), facts).ok).toBe(true);
    expect(transition(deal('awaiting_settlement'), 'settled', platform, facts).ok).toBe(true);
    expect(transition(deal('awaiting_settlement'), 'settled', system, facts)).toEqual({
      ok: false,
      error: { code: 'guard_failed', guard: 'auto_settle_due' },
    });
  });
  it('其他变化不看这些事实', () => {
    expect(transition(deal('negotiating'), 'closed', receiver('dispatcher'), NO_FACTS).ok).toBe(true);
    expect(transition(deal('signed'), 'scheduled', poster(), NO_FACTS).ok).toBe(true);
  });
  it('先查身份，再查角色，最后查条件', () => {
    const r1 = transition(deal('negotiating'), 'signed', outsider('worker'), NO_FACTS);
    expect(!r1.ok && r1.error.code).toBe('actor_not_allowed');
    const r2 = transition(deal('negotiating'), 'signed', poster('worker'), NO_FACTS);
    expect(!r2.ok && r2.error.code).toBe('role_not_allowed');
  });
});

describe('结束原因', () => {
  it('「已选定其他公司」只能由系统写', () => {
    expect(transition(deal('negotiating'), 'closed', system, ALL_FACTS, 'other_company_selected').ok).toBe(true);
    const r = transition(deal('negotiating'), 'closed', poster(), ALL_FACTS, 'other_company_selected');
    expect(r).toEqual({ ok: false, error: { code: 'invalid_reason', reason: 'other_company_selected' } });
  });
  it('接单方撤回、发单方谢绝', () => {
    expect(transition(deal('negotiating'), 'closed', receiver('dispatcher'), ALL_FACTS, 'withdrawn_by_receiver').ok).toBe(true);
    expect(transition(deal('negotiating'), 'closed', poster('dispatcher'), ALL_FACTS, 'declined_by_poster').ok).toBe(true);
  });
  it('客户不接受换公司：签约后可以无责取消', () => {
    expect(transition(deal('signed'), 'cancelled', receiver(), ALL_FACTS, 'customer_declined_switch').ok).toBe(true);
    expect(transition(deal('scheduled'), 'cancelled', poster(), ALL_FACTS, 'customer_declined_switch').ok).toBe(true);
  });
  it('原因必须属于目标状态', () => {
    const r = transition(deal('signed'), 'cancelled', receiver(), ALL_FACTS, 'withdrawn_by_receiver');
    expect(!r.ok && r.error.code).toBe('invalid_reason');
    expect(reasonAllowed('settled', 'other', 'system')).toBe(false);
    const r2 = transition(deal('scheduled'), 'in_progress', receiver(), ALL_FACTS, 'other');
    expect(!r2.ok && r2.error.code).toBe('invalid_reason');
  });
  it('原因必须和操作的人对得上', () => {
    const r1 = transition(deal('negotiating'), 'closed', poster(), ALL_FACTS, 'withdrawn_by_receiver');
    expect(!r1.ok && r1.error.code).toBe('invalid_reason');
    const r2 = transition(deal('negotiating'), 'closed', receiver(), ALL_FACTS, 'declined_by_poster');
    expect(!r2.ok && r2.error.code).toBe('invalid_reason');
    const r3 = transition(deal('signed'), 'cancelled', receiver(), ALL_FACTS, 'platform_resolution');
    expect(!r3.ok && r3.error.code).toBe('invalid_reason');
    expect(transition(deal('signed'), 'cancelled', platform, ALL_FACTS, 'platform_resolution').ok).toBe(true);
  });
  it('默认原因', () => {
    expect(defaultEndReason('closed', 'receiver')).toBe('withdrawn_by_receiver');
    expect(defaultEndReason('closed', 'poster')).toBe('declined_by_poster');
    expect(defaultEndReason('closed', 'platform')).toBe('platform_removed');
    expect(defaultEndReason('closed', 'system')).toBe('expired');
    expect(defaultEndReason('cancelled', 'platform')).toBe('platform_resolution');
    expect(defaultEndReason('cancelled', 'poster')).toBe('other');
    for (const to of ['closed', 'cancelled'] as const)
      for (const by of ['poster', 'receiver', 'platform', 'system'] as const) {
        const reason = defaultEndReason(to, by);
        if (!(to === 'cancelled' && by === 'system')) expect(reasonAllowed(to, reason, by), `${to} ${by}`).toBe(true);
      }
  });
  it('每个原因都属于「已关闭」或「已取消」', () => {
    for (const r of END_REASONS) expect(['closed', 'cancelled']).toContain(r.status);
  });
});

describe('谁付钱，谁收钱', () => {
  it('转单：接单方付返佣，发单方收', () => {
    const d = deal('awaiting_settlement', 'referral');
    expect(payerCompanyId(d)).toBe(RECEIVER);
    expect(payeeCompanyId(d)).toBe(POSTER);
    expect(actorKinds(d, poster())).toEqual(['poster', 'payee']);
    expect(actorKinds(d, receiver())).toEqual(['receiver', 'payer']);
  });
  it.each(DEAL_TYPES.filter((t) => t !== 'referral'))('%s：发单方付款，接单方收', (type) => {
    const d = deal('awaiting_settlement', type);
    expect(payerCompanyId(d)).toBe(POSTER);
    expect(payeeCompanyId(d)).toBe(RECEIVER);
    expect(transition(d, 'settled', receiver(), ALL_FACTS).ok).toBe(true);
    const r = transition(d, 'settled', poster(), ALL_FACTS);
    expect(!r.ok && r.error.code).toBe('actor_not_allowed');
  });
  it('转单：付钱的接单方不能自己点「已收到」', () => {
    const r = transition(deal('awaiting_settlement', 'referral'), 'settled', receiver(), ALL_FACTS);
    expect(!r.ok && r.error.code).toBe('actor_not_allowed');
  });
  it('外人、平台、系统的身份', () => {
    const d = deal('negotiating');
    expect(actorKinds(d, outsider())).toEqual([]);
    expect(actorKinds(d, platform)).toEqual(['platform']);
    expect(actorKinds(d, system)).toEqual(['system']);
  });
});

describe('完整走一遍', () => {
  it.each(['referral', 'subcontract'] as const)('%s 从洽谈到结清，跳过「进行中」', (type) => {
    const steps: Array<[DealStatus, Actor]> = [
      ['signed', receiver('admin')],
      ['scheduled', poster('dispatcher')],
      ['awaiting_completion', receiver('worker')],
      ['awaiting_settlement', poster('dispatcher')],
      ['settled', type === 'referral' ? poster('owner') : receiver('owner')],
    ];
    let current = deal('negotiating', type);
    for (const [to, actor] of steps) {
      const r = transition(current, to, actor, ALL_FACTS);
      expect(r.ok, `${current.status}->${to}`).toBe(true);
      current = { ...current, status: to };
    }
    expect(COMPLETED_STATUSES).toContain(current.status);
  });

  it('没人点确认：系统 7 天后自动确认完工、自动结清', () => {
    expect(transition(deal('awaiting_completion'), 'awaiting_settlement', system, ALL_FACTS).ok).toBe(true);
    expect(transition(deal('awaiting_settlement'), 'settled', system, ALL_FACTS).ok).toBe(true);
  });

  it('平台裁定到结算或结清前，必须已有最终金额', () => {
    const facts = { ...ALL_FACTS, finalAmountSet: false };
    for (const to of ['awaiting_settlement', 'settled'] as const) {
      expect(transition(deal('disputed'), to, platform, facts)).toEqual({ ok: false, error: { code: 'guard_failed', guard: 'final_amount_set' } });
    }
    expect(transition(deal('disputed'), 'cancelled', platform, facts).ok).toBe(true);
  });

  it('纠纷由平台裁定后继续结算', () => {
    let d = deal('awaiting_completion');
    const open = transition(d, 'disputed', poster('dispatcher'), ALL_FACTS);
    expect(open.ok && open.action).toBe('open_dispute');
    d = { ...d, status: 'disputed' };
    expect(transition(d, 'awaiting_settlement', poster(), ALL_FACTS).ok).toBe(false);
    const resolved = transition(d, 'awaiting_settlement', platform, ALL_FACTS);
    expect(resolved.ok && resolved.actingAs).toBe('platform');
  });
});

describe('可用的按钮', () => {
  it('洽谈中：发单方可以签约或谢绝', () => {
    expect(availableTransitions(deal('negotiating'), poster(), ALL_FACTS).sort()).toEqual(['closed', 'signed']);
  });
  it('洽谈中、协议没谈好：只能关掉', () => {
    expect(availableTransitions(deal('negotiating'), poster(), NO_FACTS)).toEqual(['closed']);
    expect(availableTransitions(deal('negotiating'), receiver(), NO_FACTS)).toEqual(['closed']);
  });
  it('已排期：接单方的工人可以开工，也可以直接点完工', () => {
    expect(availableTransitions(deal('scheduled'), receiver('worker'), ALL_FACTS).sort()).toEqual(['awaiting_completion', 'in_progress']);
  });
  it('终点状态没有按钮', () => {
    for (const s of TERMINAL_STATUSES)
      for (const a of [poster(), receiver(), platform, system]) expect(availableTransitions(deal(s), a, ALL_FACTS)).toEqual([]);
  });
});

describe('和数据库测试对账', () => {
  it('转单里，5 种操作人（发单方老板、接单方老板、外人、平台、系统）一共 36 种组合能成功', () => {
    let ok = 0;
    for (const from of DEAL_STATUSES)
      for (const to of DEAL_STATUSES)
        for (const a of Object.values(ACTORS)) if (transition(deal(from), to, a, ALL_FACTS).ok) ok++;
    expect(ok).toBe(36); // supabase/tests/database/02_state_machine.test.sql 里同样是 36
  });
});
