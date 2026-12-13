// 非正式環境提示條：只有在 .env 設了 VITE_ENV_LABEL 時才會顯示。
// 正式網站（Render）不設這個變數，所以家長看不到。
const label = import.meta.env.VITE_ENV_LABEL as string | undefined;

export default function EnvBanner() {
  if (!label) return null;
  return (
    <div className="sticky top-0 z-50 bg-amber-500 text-black text-xs font-bold text-center py-1">
      ⚠️ {label}
    </div>
  );
}
