import { useEffect, useState } from 'react';
import { GitMerge, Loader2 } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { mergeTournaments, verifyAdminPassword } from '@/lib/teamAuth';
import { useTournaments } from '@/hooks/useTournaments';
import type { Team, Tournament } from '@/lib/types';

type Usage = {
  matches: number;
  attendancePlayerIds: string[];
};

async function loadUsage(tournamentId: string): Promise<Usage> {
  const [m, a] = await Promise.all([
    supabase
      .from('matches')
      .select('id', { count: 'exact', head: true })
      .eq('tournament_id', tournamentId),
    supabase.from('tournament_attendances').select('player_id').eq('tournament_id', tournamentId),
  ]);
  const err = m.error ?? a.error;
  if (err) throw new Error(err.message);
  return {
    matches: m.count ?? 0,
    attendancePlayerIds: (a.data ?? []).map((r) => r.player_id as string),
  };
}

function tournamentLabel(t: Tournament, teams: Team[]) {
  const team = teams.find((x) => x.id === t.team_id)?.name ?? '';
  const date = t.start_date ? `・${t.start_date}` : '';
  const lock = t.frozen ? '・已鎖定' : '';
  return `${t.name}（${team}${date}${lock}）`;
}

function minDate(a: string | null, b: string | null) {
  if (!a) return b;
  if (!b) return a;
  return a < b ? a : b;
}

function maxDate(a: string | null, b: string | null) {
  if (!a) return b;
  if (!b) return a;
  return a > b ? a : b;
}

export function MergeTournamentsSection({
  teams,
  adminPassword,
  inputCls,
  onMerged,
}: {
  teams: Team[];
  adminPassword: string;
  inputCls: string;
  onMerged: () => void;
}) {
  // 管理功能要看到所有球隊的賽事，不受畫面上的球隊篩選影響
  const { tournaments, reload } = useTournaments(teams.map((t) => t.id));

  const [targetId, setTargetId] = useState('');
  const [sourceId, setSourceId] = useState('');
  const [usage, setUsage] = useState<{ target: Usage; source: Usage } | null>(null);
  const [loadingUsage, setLoadingUsage] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [checking, setChecking] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const target = tournaments.find((t) => t.id === targetId);
  const source = tournaments.find((t) => t.id === sourceId);
  const selected = !!target && !!source && targetId !== sourceId;

  // 不允許合併的原因（畫面先擋，伺服器端也會再檢查）
  let blockReason: string | null = null;
  if (selected) {
    if (target.team_id !== source.team_id) blockReason = '只能合併同一支球隊的賽事';
    else if (target.frozen || source.frozen) blockReason = '賽事已鎖定，請先在「賽事」分頁解除鎖定';
  }
  const ready = selected && !blockReason;

  useEffect(() => {
    setConfirming(false);
    setUsage(null);
    if (!selected) return;
    let cancelled = false;
    setLoadingUsage(true);
    Promise.all([loadUsage(targetId), loadUsage(sourceId)])
      .then(([t, s]) => {
        if (!cancelled) setUsage({ target: t, source: s });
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
  }, [targetId, sourceId, selected]);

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
      await mergeTournaments(targetId, sourceId, adminPassword);
      setMsg({ ok: true, text: `已將「${source!.name}」合併到「${target!.name}」` });
      setSourceId('');
      setConfirming(false);
      reload();
      onMerged();
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : '合併失敗' });
      setConfirming(false);
    } finally {
      setBusy(false);
    }
  }

  const overlapAttendances = usage
    ? usage.source.attendancePlayerIds.filter((id) => usage.target.attendancePlayerIds.includes(id))
        .length
    : 0;
  const newStart = selected ? minDate(target.start_date, source.start_date) : null;
  const newEnd = selected ? maxDate(target.end_date, source.end_date) : null;
  const dateChanged =
    selected && (newStart !== target.start_date || newEnd !== target.end_date);

  return (
    <section className="mt-6">
      <div className="flex items-center gap-2 text-slate-300 text-sm font-semibold mb-3">
        <GitMerge size={15} className="text-violet-400" /> 合併賽事
      </div>
      <p className="text-slate-500 text-xs mb-3">
        同一個賽事被建立兩次時使用（需上方已輸入總管密碼）。「併入」賽事的比賽與出席會移到「目標」賽事，之後刪除「併入」賽事，無法復原。只能合併同一支球隊、且都未鎖定的賽事。
      </p>
      <div className="space-y-2 mb-3">
        <label className="block text-xs text-slate-400">目標賽事（保留）</label>
        <select value={targetId} onChange={(e) => setTargetId(e.target.value)} className={inputCls}>
          <option value="">請選擇</option>
          {tournaments.map((t) => (
            <option key={t.id} value={t.id}>
              {tournamentLabel(t, teams)}
            </option>
          ))}
        </select>
        <label className="block text-xs text-slate-400">併入後刪除的賽事</label>
        <select value={sourceId} onChange={(e) => setSourceId(e.target.value)} className={inputCls}>
          <option value="">請選擇</option>
          {tournaments
            .filter((t) => t.id !== targetId)
            .map((t) => (
              <option key={t.id} value={t.id}>
                {tournamentLabel(t, teams)}
              </option>
            ))}
        </select>
      </div>

      {selected && (
        <div className="mb-3 rounded-xl border border-slate-700 bg-slate-900/60 px-3.5 py-3 text-xs text-slate-300">
          {blockReason ? (
            <p className="text-rose-400">{blockReason}</p>
          ) : loadingUsage || !usage ? (
            <div className="flex items-center gap-2 text-slate-400">
              <Loader2 size={14} className="animate-spin" /> 讀取紀錄中…
            </div>
          ) : (
            <ul className="space-y-1">
              {usage.source.matches === 0 && usage.source.attendancePlayerIds.length === 0 ? (
                <li>「{source.name}」沒有比賽與出席，合併後只會刪除它</li>
              ) : (
                <li>
                  「{source.name}」有 {usage.source.matches} 場比賽、
                  {usage.source.attendancePlayerIds.length} 筆出席，將移到「{target.name}」
                </li>
              )}
              {usage.source.matches > 0 && (
                <li>
                  這些比賽的賽事名稱、地點會改成「{target.name}」
                  {target.location ? `、${target.location}` : '（目標賽事沒有地點）'}
                </li>
              )}
              {overlapAttendances > 0 && (
                <li className="text-amber-400">
                  有 {overlapAttendances} 位球員兩邊都有出席紀錄：任一邊出席就算出席
                </li>
              )}
              {dateChanged && (
                <li>
                  「{target.name}」的日期會調整為 {newStart ?? '未定'} – {newEnd ?? '未定'}
                </li>
              )}
              {source.final_rank != null && (
                <li className="text-amber-400">
                  「{source.name}」的最終名次（第 {source.final_rank} 名）會被捨棄，以「
                  {target.name}」為準
                </li>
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
          確定要合併嗎？「{source?.name}」會被刪除，無法復原。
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
            confirming ? 'bg-rose-500 text-white' : 'bg-violet-500 text-white'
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
            '合併賽事'
          )}
        </button>
      </div>
    </section>
  );
}
