import { Check, X, Plus, Trash2, ShieldAlert } from 'lucide-react';
import type { Player } from '@/lib/types';
import { PlayerName } from '@/components/PlayerName';

export type PkKickDraft = {
  kick_order: number;
  our_player_id: string | null;
  our_scored: boolean | null;
  opp_scored: boolean | null;
};

export function PkKicksEditor({
  kicks,
  goalkeeperPlayerId,
  eligiblePlayers,
  onKicksChange,
  onGoalkeeperChange,
}: {
  kicks: PkKickDraft[];
  goalkeeperPlayerId: string | null;
  eligiblePlayers: Player[];
  onKicksChange: (kicks: PkKickDraft[]) => void;
  onGoalkeeperChange: (id: string | null) => void;
}) {
  function addRound() {
    const next = kicks.length + 1;
    onKicksChange([
      ...kicks,
      { kick_order: next, our_player_id: null, our_scored: null, opp_scored: null },
    ]);
  }

  function removeRound(idx: number) {
    const updated = kicks
      .filter((_, i) => i !== idx)
      .map((k, i) => ({ ...k, kick_order: i + 1 }));
    onKicksChange(updated);
  }

  function update(idx: number, patch: Partial<PkKickDraft>) {
    onKicksChange(kicks.map((k, i) => (i === idx ? { ...k, ...patch } : k)));
  }

  const selectCls =
    'flex-1 min-w-0 bg-slate-800 border border-slate-600 rounded-lg px-2 py-1.5 text-white text-xs focus:outline-none focus:border-emerald-500';

  return (
    <div className="space-y-3">
      {/* Goalkeeper selector */}
      <div>
        <div className="flex items-center gap-1.5 text-slate-400 text-xs mb-1.5 font-medium">
          <ShieldAlert size={13} className="text-amber-400" /> 我方守門員（可選）
        </div>
        <select
          value={goalkeeperPlayerId ?? ''}
          onChange={(e) => onGoalkeeperChange(e.target.value || null)}
          className="w-full bg-slate-900 border border-slate-700 rounded-xl px-3 py-2.5 text-white text-sm focus:outline-none focus:border-emerald-500 focus:ring-2 focus:ring-emerald-500/30"
        >
          <option value="">— 未指定 —</option>
          {eligiblePlayers.map((p) => (
            <option key={p.id} value={p.id}>
              {p.jersey_number != null ? `#${p.jersey_number} ` : ''}
              {p.jersey_name?.trim() || p.name}
            </option>
          ))}
        </select>
      </div>

      {/* Round-by-round kicks */}
      <div>
        <div className="text-slate-400 text-xs font-medium mb-2">逐輪記錄</div>

        {kicks.length === 0 && (
          <p className="text-slate-500 text-xs py-2 text-center">按「新增一輪」開始記錄踢球順序</p>
        )}

        <div className="space-y-2">
          {kicks.map((kick, idx) => (
            <div key={idx} className="rounded-xl bg-slate-900/60 border border-slate-700/60 p-2.5">
              {/* Round header */}
              <div className="flex items-center justify-between mb-2">
                <span className="text-slate-400 text-[11px] font-semibold">第 {kick.kick_order} 輪</span>
                <button
                  onClick={() => removeRound(idx)}
                  className="text-slate-500 hover:text-rose-400 transition-colors"
                  aria-label="移除此輪"
                >
                  <Trash2 size={13} />
                </button>
              </div>

              <div className="grid grid-cols-2 gap-2">
                {/* Our kick */}
                <div className="space-y-1.5">
                  <div className="text-emerald-400 text-[10px] font-medium">我方</div>
                  <select
                    value={kick.our_player_id ?? ''}
                    onChange={(e) => update(idx, { our_player_id: e.target.value || null })}
                    className={selectCls}
                  >
                    <option value="">— 球員 —</option>
                    {eligiblePlayers.map((p) => (
                      <option key={p.id} value={p.id}>
                        {p.jersey_number != null ? `#${p.jersey_number} ` : ''}
                        {p.jersey_name?.trim() || p.name}
                      </option>
                    ))}
                  </select>
                  <ScoredToggle
                    value={kick.our_scored}
                    onChange={(v) => update(idx, { our_scored: v })}
                    accent="emerald"
                  />
                </div>

                {/* Opponent kick */}
                <div className="space-y-1.5">
                  <div className="text-slate-400 text-[10px] font-medium">對手</div>
                  <div className="text-slate-600 text-[10px] italic py-1.5 pl-1">（對手球員）</div>
                  <ScoredToggle
                    value={kick.opp_scored}
                    onChange={(v) => update(idx, { opp_scored: v })}
                    accent="slate"
                  />
                </div>
              </div>
            </div>
          ))}
        </div>

        <button
          onClick={addRound}
          className="mt-2 w-full flex items-center justify-center gap-1.5 py-2 rounded-xl border border-dashed border-slate-600 text-slate-400 text-xs font-medium hover:border-emerald-500/50 hover:text-emerald-400 transition-colors active:scale-98"
        >
          <Plus size={13} /> 新增一輪
        </button>
      </div>
    </div>
  );
}

function ScoredToggle({
  value,
  onChange,
  accent,
}: {
  value: boolean | null;
  onChange: (v: boolean | null) => void;
  accent: 'emerald' | 'slate';
}) {
  const scored = value === true;
  const missed = value === false;
  const pending = value === null;

  const baseBtn = 'flex-1 flex items-center justify-center gap-1 py-1.5 rounded-lg border text-[10px] font-semibold transition-colors';

  return (
    <div className="flex gap-1">
      <button
        onClick={() => onChange(scored ? null : true)}
        className={`${baseBtn} ${
          scored
            ? accent === 'emerald'
              ? 'bg-emerald-500/20 border-emerald-500/50 text-emerald-400'
              : 'bg-emerald-500/15 border-emerald-500/40 text-emerald-400'
            : 'bg-slate-800 border-slate-600 text-slate-500'
        }`}
      >
        <Check size={11} /> 進
      </button>
      <button
        onClick={() => onChange(missed ? null : false)}
        className={`${baseBtn} ${
          missed
            ? 'bg-rose-500/20 border-rose-500/50 text-rose-400'
            : 'bg-slate-800 border-slate-600 text-slate-500'
        }`}
      >
        <X size={11} /> 未進
      </button>
    </div>
  );
}

export function pkKickDraftsToRows(
  matchId: string,
  kicks: PkKickDraft[]
): { match_id: string; kick_order: number; side: string; player_id: string | null; scored: boolean }[] {
  const rows: { match_id: string; kick_order: number; side: string; player_id: string | null; scored: boolean }[] = [];
  for (const k of kicks) {
    if (k.our_scored !== null || k.our_player_id !== null) {
      rows.push({
        match_id: matchId,
        kick_order: k.kick_order,
        side: 'our',
        player_id: k.our_player_id,
        scored: k.our_scored ?? false,
      });
    }
    if (k.opp_scored !== null) {
      rows.push({
        match_id: matchId,
        kick_order: k.kick_order,
        side: 'opp',
        player_id: null,
        scored: k.opp_scored,
      });
    }
  }
  return rows;
}

export function computePkScoreFromDrafts(kicks: PkKickDraft[]): { our: number; opp: number } | null {
  if (kicks.length === 0) return null;
  const hasAnyData = kicks.some(
    (k) => k.our_scored !== null || k.our_player_id !== null || k.opp_scored !== null
  );
  if (!hasAnyData) return null;
  const our = kicks.filter((k) => k.our_scored === true).length;
  const opp = kicks.filter((k) => k.opp_scored === true).length;
  return { our, opp };
}
