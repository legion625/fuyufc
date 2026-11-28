# CLAUDE.md

富譽FC（FUYU FC）少年足球隊的賽果紀錄網站。使用者是專案擁有者，熟悉 Java／系統分析，但對前端（React、npm）較不熟，請一步一步說明，並使用**繁體中文**溝通。

## 技術架構

- 前端：React 18 + TypeScript + Vite 5 + Tailwind CSS，圖示用 `lucide-react`
- 後端與資料庫：Supabase（PostgreSQL + 自動 REST API + Edge Functions），專案在使用者自己的 Supabase 帳號（組織 legion625's Org，Free 方案）
- 部署：Render Static Site，網址 https://fuyufc.onrender.com
- 原本用 bolt.new 開發，已於 2026-11 搬出；**不要再到 bolt.new 修改程式**，GitHub 是唯一正式版本
- 舊網址 https://fuyufc.bolt.host 仍在過渡期，之後會下架

## 常用指令

```
npm install        # 安裝套件
npm run dev        # 本機開發，http://localhost:5173
npm run build      # 正式建置（輸出到 dist/）
npm run lint       # ESLint
npm run typecheck  # TypeScript 型別檢查
```

改完程式後，至少跑一次 `npm run typecheck` 和 `npm run build` 確認沒有錯誤。

## ⚠️ 本機連的是正式資料庫

`.env` 裡的 `VITE_SUPABASE_URL`、`VITE_SUPABASE_ANON_KEY` 指向**正式**的 Supabase 專案，家長們用的就是同一份資料。

- 本機測試時，新增、修改、刪除的資料都是真的
- 不要為了測試而寫入或刪除資料，除非使用者明確同意
- `.env` 已在 `.gitignore` 中，絕對不要 commit 或把金鑰貼到程式碼裡

## 程式結構

- `src/App.tsx`：主畫面與分頁切換（`tab` state）；用 hash 路由 `#/attendance/<tournamentId>` 顯示公開的出席點名頁（`AttendancePage`），不需要伺服器端路由設定
- `src/views/`：各分頁（賽果 `ResultsView`、球員 `PlayerManagement`、球隊 `TeamsView`、盃賽 `TournamentsView`、對戰 `H2HView`、排行 `StatsView`、出席 `AttendancePage`）
- `src/components/`：共用元件（`MatchCard`、`LogMatchModal`、`EditMatchModal`、`PkKicksEditor`、`VideoLinksEditor` 等）
- `src/hooks/`：讀取資料的 hooks（`useMatches`、`usePlayers`、`useTeams`、`useTournaments`）
- `src/lib/supabase.ts`：Supabase client
- `src/lib/teamAuth.ts`：**所有寫入動作**（新增／修改／刪除比賽、出席等）都透過 Edge Function `team-auth` 並附上球隊密碼；讀取則是前端直接查 Supabase
- `src/lib/types.ts`：資料型別定義
- `src/lib/theme.tsx`：深色／淺色主題
- 匯入專案模組可用 `@/` 別名（對應 `src/`）

## 資料庫

資料表：`players`、`teams`、`player_team_memberships`、`tournaments`、`tournament_attendances`、`matches`、`match_performances`、`pk_kicks`、`match_videos`。

- 資料表結構的修改放在 `supabase/migrations/`，檔名以時間戳開頭
- Edge Function 原始碼在 `supabase/functions/team-auth/index.ts`
- **注意**：修改 migration 或 Edge Function 的檔案，**不會**自動套用到 Supabase。要套用必須另外用 Supabase CLI 或後台操作，動手前先跟使用者確認
- 權限依賴 Supabase RLS（Row Level Security），新增資料表時要記得設定 RLS policy

## Git 分支流程（與使用者的 hms 專案相同）

使用者用 **Git Extensions**（圖形介面）操作 git，不熟 bash。說明 git 步驟時以 Git Extensions 的操作方式為主。

1. 在開發分支上修改（例如 `dev_mh`）
2. 合併到 `master` = 訂版，並打 tag，格式 `version/x.y.z`
3. 合併到 `release_render` 並 push → Render 自動部署
- `main`、`dev_bolt`、`release_bolt` 是 bolt.new 時期留下的舊分支
- 除非使用者要求，不要自行 commit、push 或合併分支

## CHANGELOG

`CHANGELOG.md` 的內容會顯示在網站的「版本更新」視窗裡，是給家長看的。新功能或修正要記錄，格式沿用既有寫法：

```
## v0.2.2 — 2026-09-21
### ⚙️ 系統與功能 (Features)
### 📱 介面與體驗 (UI / UX)
### 🐛 錯誤修復 (Bug Fixes)
### 📌 家長操作提醒
```

用語以家長看得懂為主，不寫技術細節。

## 設計風格

- 畫面主要在手機上使用，以手機版面優先
- 維持現有的視覺風格與深色／淺色主題
- 不要額外安裝 UI 框架或圖示套件，除非使用者要求
