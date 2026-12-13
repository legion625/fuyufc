import { useEffect, useState } from 'react';
import { GitMerge, Loader2 } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { mergePlayers, verifyAdminPassword } from '@/lib/teamAuth';
import type { Player, Team } from '@/lib/types';

type Usage = {
  matchIds: string[];
  tournamentIds: string[];
  pkKicks: number;
  pkGoalkeeper: number;
};

async function loadUsage(playerId: string): Promise<Usage> {
  const [perf, att, kicks, gk] = await Promise.all([
    supabase.from('match_performances').select('match_id').eq('player_id', playerId),
    supabase.from('tournament_attendances').select('tournament_id').eq('player_id', playerId),
    supabase.from('pk_kicks').select('id', { count: 'exact', head: true }).eq('player_id', playerId),
    supabase
      .from('matches')
      .select('id', { count: 'exact', head: true })
      .eq('pk_goalkeeper_id', playerId),
  ]);
  const err = perf.error ?? att.error ?? kicks.error ?? gk.error;
  if (err) throw new Error(err.message);
  return {
    matchIds: (perf.data ?? []).map((r) => r.match_id as string),
    tournamentIds: (att.data ?? []).map((r) => r.tournament_id as string),
    pkKicks: kicks.count ?? 0,
    pkGoalkeeper: gk.count ?? 0,
  };
}

function playerLabel(p: Player, teams: Team[]) {
  const num = p.jersey_number != null ? `#${p.jersey_number} ` : '';
  const teamNames = (p.memberships ?? [])
    .map((m) => teams.find((t) => t.id === m.team_id)?.name)
    .filter(Boolean)
    .join('、');
  return `${num}${p.name}${teamNames ? `（${teamNames}）` : ''}`;
}

export function MergePlayersSection({
  players,
  teams,
  adminPassword,
  inputCls,
  onMerged,
}: {
  players: Player[];
  teams: Team[];
  adminPassword: string;
  inputCls: string;
  onMerged: () => void;
}) {
  const [keepId, setKeepId] = useState('');
  const [removeId, setRemoveId] = useState('');
  const [usage, setUsage] = useState<{ keep: Usage; remove: Usage } | null>(null);
  const [loadingUsage, setLoadingUsage] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [checking, setChecking] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const keep = players.find((p) => p.id === keepId);
  const remove = players.find((p) => p.id === removeId);
  const ready = !!keep && !!remove && keepId !== removeId;

  useEffect(() => {
    setConfirming(false);
    setUsage(null);
    if (!ready) return;
    let cancelled = false;
    setLoadingUsage(true);
    Promise.all([loadUsage(keepId), loadUsage(removeId)])
      .then(([k, r]) => {
        if (!cancelled) setUsage({ keep: k, remove: r });
      })
      .catch((e) => {
        if (!cancelled)
          setMsg({ ok: false, text: e instanceof Error ? e.message : '讀取紀錄失敗' });
      })
      .finally(() => {
        if (!cancelled) setLoadingUsage(false);
      });
    return () => {
      cancelled = true;
    };
  }, [keepId, removeId, ready]);

  // 確認中若改了總管密碼，要重新驗證
  useEffect(() => {
    setConfirming(false);
  }, [adminPassword]);

  async function doMerge() {
    if (!ready) return;
    if (!adminPassword) {
      setMsg({ ok: false, text: '請先在上方輸入總管密碼' });
      return;
    }
    if (!confirming) {
      // 先驗證總管密碼，正確才進入確認步驟
      setChecking(true);
      setMsg(null);
      try {
        await verifyAdminPassword(adminPassword);
        setConfirming(true);
      } catch (e) {
        setMsg({ ok: false, text: e instanceof Error ? e.message : '驗證失敗' });
      } finally {
        setChecking(false);
      }
      return;
    }
    setBusy(true);
    setMsg(null);
    try {
      await mergePlayers(keepId, removeId, adminPassword);
      setMsg({ ok: true, text: `已將「${remove!.name}」合併到「${keep!.name}」` });
      setRemoveId('');
      setConfirming(false);
      onMerged();
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : '合併失敗' });
      setConfirming(false);
    } finally {
      setBusy(false);
    }
  }

  const overlapMatches = usage
    ? usage.remove.matchIds.filter((id) => usage.keep.matchIds.includes(id)).length
    : 0;
  const overlapTournaments = usage
    ? usage.remove.tournamentIds.filter((id) => usage.keep.tournamentIds.includes(id)).length
    : 0;
  const sorted = [...players].sort((a, b) => a.name.localeCompare(b.name, 'zh-Hant'));

  return (
    <section className="mt-6">
      <div className="flex items-center gap-2 text-slate-300 text-sm font-semibold mb-3">
        <GitMerge size={15} className="text-sky-400" /> 合併重複球員
      </div>
      <p className="text-slate-500 text-xs mb-3">
        同一位球員被建立兩次時使用（需上方已輸入總管密碼）。「併入」球員的比賽、盃賽出席、PK
        紀錄會移到「保留」球員，之後刪除「併入」球員，無法復原。
      </p>
      <div className="space-y-2 mb-3">
        <label className="block text-xs text-slate-400">保留的球員</label>
        <select value={keepId} onChange={(e) => setKeepId(e.target.value)} className={inputCls}>
          <option value="">請選擇</option>
          {sorted.map((p) => (
            <option key={p.id} value={p.id}>
              {playerLabel(p, teams)}
            </option>
          ))}
        </select>
        <label className="block text-xs text-slate-400">併入後刪除的球員</label>
        <select value={removeId} onChange={(e) => setRemoveId(e.target.value)} className={inputCls}>
          <option value="">請選擇</option>
          {sorted
            .filter((p) => p.id !== keepId)
            .map((p) => (
              <option key={p.id} value={p.id}>
                {playerLabel(p, teams)}
              </option>
            ))}
        </select>
      </div>

      {ready && (
        <div className="mb-3 rounded-xl border border-slate-700 bg-slate-900/60 px-3.5 py-3 text-xs text-slate-300">
          {loadingUsage || !usage ? (
            <div className="flex items-center gap-2 text-slate-400">
              <Loader2 size={14} className="animate-spin" /> 讀取紀錄中…
            </div>
          ) : (
            <ul className="space-y-1">
              <li>
                「{remove!.name}」有 {usage.remove.matchIds.length} 場比賽紀錄、
                {usage.remove.tournamentIds.length} 筆盃賽出席、
                {usage.remove.pkKicks + usage.remove.pkGoalkeeper} 筆 PK 紀錄，將移到「{keep!.name}」
              </li>
              {overlapMatches > 0 && (
                <li className="text-amber-400">
                  有 {overlapMatches} 場比賽兩人都有紀錄：出席、上場任一人有就算有，進球與助攻相加
                </li>
              )}
              {overlapTournaments > 0 && (
                <li className="text-amber-400">
                  有 {overlapTournaments} 個盃賽兩人都有出席紀錄：任一人出席就算出席
                </li>
              )}
              {keep!.jersey_number == null && remove!.jersey_number != null && (
                <li>「{keep!.name}」沒有背號，會補上 #{remove!.jersey_number}</li>
              )}
            </ul>
          )}
        </div>
      )}

      {msg && (
        <p className={`text-xs mb-2 ${msg.ok ? 'text-emerald-400' : 'text-rose-400'}`}>
          {msg.text}
        </p>
      )}
      {confirming && (
        <p className="text-xs mb-2 text-rose-400">
          確定要合併嗎？「{remove?.name}」會被刪除，無法復原。
        </p>
      )}
      <div className="flex gap-2">
        {confirming && (
          <button
            onClick={() => setConfirming(false)}
            disabled={busy}
            className="flex-1 py-2.5 rounded-xl font-bold text-sm bg-slate-700 text-slate-200 active:scale-95 transition-transform disabled:opacity-60"
          >
            取消
          </button>
        )}
        <button
          onClick={doMerge}
          disabled={!ready || busy || checking || loadingUsage}
          className={`flex-1 py-2.5 rounded-xl font-bold text-sm active:scale-95 transition-transform disabled:opacity-60 flex items-center justify-center gap-2 ${
            confirming ? 'bg-rose-500 text-white' : 'bg-sky-500 text-slate-900'
          }`}
        >
          {busy ? (
            <>
              <Loader2 size={16} className="animate-spin" /> 合併中…
            </>
          ) : checking ? (
            <>
              <Loader2 size={16} className="animate-spin" /> 驗證密碼中…
            </>
          ) : confirming ? (
            '確定合併'
          ) : (
            '合併球員'
          )}
        </button>
      </div>
    </section>
  );
}
