import { Info } from 'lucide-react';
import type { MatchStatus } from '@/lib/types';
import { MATCH_STATUSES, MATCH_STATUS_LABELS } from '@/lib/types';

const activeCls: Record<MatchStatus, string> = {
  scheduled: 'bg-slate-500 text-white border-slate-500',
  live: 'bg-rose-500 text-white border-rose-500',
  finished: 'bg-emerald-500 text-slate-900 border-emerald-500',
};

/**
 * 比賽狀態選擇（未開始／比賽中／已結束）。
 * autoSwitched：比分變動時從「未開始」自動切到「比賽中」，顯示提示。
 */
export function MatchStatusPicker({
  value,
  onChange,
  autoSwitched,
}: {
  value: MatchStatus;
  onChange: (s: MatchStatus) => void;
  autoSwitched?: boolean;
}) {
  return (
    <div>
      <label className="block text-slate-400 text-xs mb-1.5 font-medium">比賽狀態</label>
      <div className="flex gap-1.5">
        {MATCH_STATUSES.map((s) => (
          <button
            key={s}
            type="button"
            onClick={() => onChange(s)}
            className={`flex-1 text-xs font-medium px-3 py-2 rounded-lg border transition-colors ${
              value === s ? activeCls[s] : 'bg-slate-900 text-slate-300 border-slate-700'
            }`}
          >
            {MATCH_STATUS_LABELS[s]}
          </button>
        ))}
      </div>
      {autoSwitched && value === 'live' ? (
        <p className="flex items-center gap-1 text-rose-300/90 text-[11px] mt-1.5">
          <Info size={12} className="shrink-0" />
          已填入比分，自動切換為「比賽中」；比賽結束後請改為「已結束」
        </p>
      ) : value !== 'finished' ? (
        <p className="text-slate-500 text-[11px] mt-1.5">
          比賽結束後請改為「已結束」，才會顯示勝／和／負
        </p>
      ) : null}
    </div>
  );
}
