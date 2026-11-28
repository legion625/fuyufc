import { useState } from 'react';
import { Plus, Trash2, Link2, ExternalLink } from 'lucide-react';

export type VideoDraft = {
  id?: string;
  url: string;
  title: string;
};

export function VideoLinksEditor({
  videos,
  onChange,
}: {
  videos: VideoDraft[];
  onChange: (videos: VideoDraft[]) => void;
}) {
  const [newUrl, setNewUrl] = useState('');
  const [newTitle, setNewTitle] = useState('');

  function add() {
    const url = newUrl.trim();
    if (!url) return;
    const title = newTitle.trim() || '影片';
    onChange([...videos, { url, title }]);
    setNewUrl('');
    setNewTitle('');
  }

  function remove(idx: number) {
    onChange(videos.filter((_, i) => i !== idx));
  }

  function update(idx: number, patch: Partial<VideoDraft>) {
    onChange(videos.map((v, i) => (i === idx ? { ...v, ...patch } : v)));
  }

  const inputCls =
    'flex-1 min-w-0 bg-slate-800 border border-slate-600 rounded-lg px-2.5 py-2 text-white text-xs placeholder:text-slate-500 focus:outline-none focus:border-emerald-500';

  return (
    <div className="space-y-2">
      {videos.length > 0 && (
        <div className="space-y-1.5">
          {videos.map((v, idx) => (
            <div key={idx} className="rounded-xl bg-slate-900/60 border border-slate-700/60 p-2.5">
              <div className="flex items-center gap-2">
                <Link2 size={13} className="text-slate-500 shrink-0" />
                <input
                  value={v.title}
                  onChange={(e) => update(idx, { title: e.target.value })}
                  placeholder="標題"
                  className={inputCls}
                />
                <button
                  onClick={() => remove(idx)}
                  className="text-slate-500 hover:text-rose-400 transition-colors shrink-0"
                  aria-label="刪除此連結"
                >
                  <Trash2 size={13} />
                </button>
              </div>
              <input
                value={v.url}
                onChange={(e) => update(idx, { url: e.target.value })}
                placeholder="https://..."
                className={`${inputCls} mt-1.5`}
              />
            </div>
          ))}
        </div>
      )}

      {/* Add new link */}
      <div className="rounded-xl bg-slate-900/40 border border-dashed border-slate-600/60 p-2.5 space-y-1.5">
        <input
          value={newTitle}
          onChange={(e) => setNewTitle(e.target.value)}
          placeholder="標題（例如：上半場、精華）"
          className={inputCls}
        />
        <div className="flex items-center gap-2">
          <input
            value={newUrl}
            onChange={(e) => setNewUrl(e.target.value)}
            placeholder="貼上影片連結"
            className={inputCls}
            onKeyDown={(e) => {
              if (e.key === 'Enter') {
                e.preventDefault();
                add();
              }
            }}
          />
          <button
            onClick={add}
            disabled={!newUrl.trim()}
            className="shrink-0 flex items-center gap-1 px-2.5 py-2 rounded-lg bg-emerald-500/15 border border-emerald-500/30 text-emerald-400 text-xs font-medium hover:bg-emerald-500/25 transition-colors disabled:opacity-40 disabled:cursor-not-allowed"
          >
            <Plus size={13} /> 新增
          </button>
        </div>
      </div>
    </div>
  );
}

export function VideoLinksDisplay({ videos }: { videos: { id: string; url: string; title: string }[] }) {
  if (videos.length === 0) return null;
  return (
    <div className="flex flex-wrap gap-1.5">
      {videos.map((v) => (
        <a
          key={v.id}
          href={v.url}
          target="_blank"
          rel="noopener noreferrer"
          className="inline-flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg bg-rose-500/10 text-rose-300 border border-rose-500/25 text-xs font-medium hover:bg-rose-500/20 transition-colors active:scale-95"
        >
          <ExternalLink size={12} className="shrink-0" />
          <span className="truncate max-w-[40vw]">{v.title}</span>
        </a>
      ))}
    </div>
  );
}
