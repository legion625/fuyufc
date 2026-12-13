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
npm run db:export -- -Env default   # 匯出開發區資料庫結構到 deployment/db/create_stmt.sql
npm run fn:deploy -- -Env default   # 部署 Edge Function team-auth 到開發區
```

改完程式後，至少跑一次 `npm run typecheck` 和 `npm run build` 確認沒有錯誤。

## 環境與設定檔（概念同 hms 的 deployment/）

| 環境 | Supabase 專案 | Project ID | 設定檔 |
|---|---|---|---|
| 開發 | `fuyufc-dev` | `mtsqlqpdzrlopkfddvvq` | `deployment/default/.env` |
| 正式 | `fuyufc-release` | `xxtovuzlehyhlggqrpuq` | `deployment/release/.env` |

- 根目錄的 `.env` 是 Vite 實際讀取的設定（等同 hms 的 `WebContent/WEB-INF/`），切換環境時把 `deployment/<環境>/.env` 複製過來，再重新執行 `npm run dev`
- 正式網站（Render）的設定在 Render 後台的 Environment，不讀這些檔案
- 開發環境的 `.env` 有 `VITE_ENV_LABEL`，畫面頂端會出現黃色「開發環境」提示條；正式環境不設定
- **⚠️ 動手前先確認根目錄 `.env` 連的是哪一區**：連到 `fuyufc-release` 時，新增、修改、刪除的資料都是家長在用的真實資料，不要為了測試而寫入或刪除，除非使用者明確同意
- 所有 `.env` 都在 `.gitignore` 中，只存在本機，絕對不要 commit 或把金鑰貼到程式碼裡

## 程式結構

- `src/App.tsx`：主畫面與分頁切換（`tab` state）；用 hash 路由 `#/attendance/<tournamentId>` 顯示公開的出席點名頁（`AttendancePage`），不需要伺服器端路由設定
- `src/views/`：各分頁（賽果 `ResultsView`、球員 `PlayerManagement`、球隊 `TeamsView`、盃賽 `TournamentsView`、對戰 `H2HView`、排行 `StatsView`、出席 `AttendancePage`）
- `src/components/`：共用元件（`MatchCard`、`LogMatchModal`、`EditMatchModal`、`PkKicksEditor`、`VideoLinksEditor` 等）
- `src/hooks/`：讀取資料的 hooks（`useMatches`、`usePlayers`、`useTeams`、`useTournaments`）
- `src/lib/supabase.ts`：Supabase client
- `src/lib/teamAuth.ts`：呼叫 Edge Function `team-auth` 的寫入動作。寫入分三種：
  - **新增**（比賽、球員、球隊等）：前端直接寫入 Supabase，靠 RLS policy 允許，不經 Edge Function、不需密碼
  - **修改**比賽、盃賽、盃賽出席：經 Edge Function，**不需密碼**（開放編輯）
  - **刪除比賽**需球隊密碼；鎖定／刪除盃賽、更換盃賽球隊、刪除球員、刪除球隊、合併、設定密碼需總管密碼：皆經 Edge Function 驗證
  - 讀取則是前端直接查 Supabase
  - 例外：球員、球隊的修改，以及球員所屬球隊的新增／修改／刪除，前端直接寫入（不需密碼）
  - RLS 只開放上面「前端直接做」的動作給 anon；經 Edge Function 的動作在 RLS 是關閉的，Edge Function 用 service_role 不受限制。資料庫函式（`.rpc`）預設不開放給 anon，只給 service_role。新增需要密碼的寫入時，要走 Edge Function，不要放寬 RLS 或 GRANT 函式給 anon
- `src/lib/types.ts`：資料型別定義
- `src/lib/theme.tsx`：深色／淺色主題
- 匯入專案模組可用 `@/` 別名（對應 `src/`）

## 資料庫

資料表：`players`、`teams`、`player_team_memberships`、`tournaments`、`tournament_attendances`、`matches`、`match_performances`、`pk_kicks`、`match_videos`，以及完全鎖定（無 policy）的 `team_passwords`、`app_config`。

`matches` 裡兩個從賽事複製來的欄位（登錄比賽時寫入），定義不同：

- `matches.tournament`（賽事名稱）：一律等於所屬賽事的名稱，修改賽事名稱時由 trigger `sync_match_snapshot` 同步
- `matches.location`（地點）：**比賽自己的地點**，預設沿用賽事地點；修改賽事地點時，只同步「仍等於賽事舊地點」的比賽，已經不同的保留。為將來「同一賽事各場地點不同」預留，不要改成直接讀賽事地點
- 合併賽事（`merge_tournaments`）也遵守同樣的規則

`deployment/db/`（概念同 hms 的 `deployment/db/`）：

- `create_stmt.sql`：完整結構（table、index、constraint、function、trigger、policy、grant），**由 `export-schema.ps1` 匯出，不要手動修改**
- `update_db.sql`：累積式異動 SQL，每個版本一段，以 `-- 舊版本 -> 新版本` 開頭；**還沒訂版的段落一律寫 `-- 舊版本 -> unstaging`，不要預先猜新版號**（同 `release-note.md` 的 `## unstaging`），訂版時才改成實際版號
- `export-schema.ps1`：用 pg_dump（pgAdmin 附帶）匯出結構；可在檔案總管按右鍵「用 PowerShell 執行」，或 `npm run db:export -- -Env default`。連線資訊讀取 `deployment/<環境>/.env`，密碼執行時輸入，不存檔
- `seed.sql`：開發環境假資料（未來測試用），建立在 `create_stmt.sql` 之上，只在重建開發區時執行；絕對不要在正式區執行
- `bolt-migrations/`：bolt.new 時期的 migration，紀錄不完整，僅供參考，不要再執行

`tests/db/`（概念同 hms 的 srcTest，不屬於部署）：資料庫函式的情境測試，一個函式一個 `<函式名稱>.test.sql`。

- 每支測試自己建立需要的資料，不依賴 `seed.sql`；整個測試放在 DO 區塊的子交易裡，結尾一定丟出例外 rollback，不會留下任何資料
- 在 `fuyufc-dev` 的 SQL Editor 整份執行：通過時顯示「全部通過」，失敗時顯示紅色錯誤並說明哪一項不符合預期
- 修改資料庫函式時，同步更新或新增對應的測試
- 為什麼不放 Supabase 官方慣例的 `supabase/tests/database/`：那個位置是給 `supabase test db` 用的，需要 pgTAP 格式、資料庫啟用 pgTAP 擴充套件，且本機要有 Docker；目前不採用。未來若改用 pgTAP，再把測試改寫並搬到 `supabase/tests/database/`

資料庫異動流程：

1. 開發時在 `update_db.sql` 新增該版本的段落，先在 `fuyufc-dev` 執行並測試
2. 同一個版本裡檢查並更新 `seed.sql`：新增的欄位、資料表要補上有意義的假資料，改名或刪除的欄位要同步修改（即使舊的 seed 還能執行成功，也要確認假資料仍涵蓋新功能需要的情境）
3. 訂版時在 `release-note.md` 的 `🚀 部署 (Deployment)` 註明要執行的段落，再到 `fuyufc-release` 執行
4. 從 `fuyufc-dev` 重新匯出 `create_stmt.sql`，跟著訂版 commit；要比對兩邊時，兩邊都匯出（`-Output deployment\db\create_stmt.release.sql`，此檔不進 Git）

其他：

- Edge Function 原始碼在 `supabase/functions/team-auth/index.ts`（位置是 Supabase CLI 規定的），設定（`verify_jwt = false`）在 `supabase/config.toml`
- 部署 Edge Function 用 `deployment/deploy-function.ps1`：可右鍵「用 PowerShell 執行」或 `npm run fn:deploy -- -Env default`；Project ID 讀取 `deployment/<環境>/.env`，部署前一律要求輸入 yes 確認（兩個環境一致）。不要從 Supabase 後台的網頁編輯器修改，以免線上程式與 Git 不一致
- 使用者的 PowerShell 預設停用 .ps1 執行，直接在 PowerShell 打指令時用 `npx.cmd`、`npm.cmd`
- **注意**：修改 SQL 或 Edge Function 的檔案，**不會**自動套用到 Supabase。要套用必須另外在後台 SQL Editor、pgAdmin 或 Supabase CLI 操作，動手前先跟使用者確認
- 權限依賴 Supabase RLS（Row Level Security），新增資料表時要記得設定 RLS policy
- 連線用 Session pooler（免費方案的直連位址只支援 IPv6）：使用者名稱是 `postgres.<Project ID>`，主機寫在各環境 `.env` 的 `SUPABASE_DB_HOST`（兩個專案不同：release 是 `aws-0-…`、dev 是 `aws-1-…`）

## Git 分支流程（與使用者的 hms 專案相同）

使用者用 **Git Extensions**（圖形介面）操作 git，不熟 bash。說明 git 步驟時以 Git Extensions 的操作方式為主。

1. 在開發分支上修改（例如 `dev_mh`）
2. 訂版在 `master` 上進行：先把這次要併入的開發分支（可能不只一個）合併進來，再決定版號、改版號、commit `訂版 x.y.z`，並打 tag，格式 `version/x.y.z`。開發分支上不改版號
3. 合併到 `release_render` 並 push → Render 自動部署

完整的訂版與部署步驟見 `deployment/RELEASE-SOP.md`。

訂版時版本號要三處一致（`package.json` 的 `version` 是唯一來源，網站「更新紀錄」視窗標題會顯示它）：

- `package.json` 的 `version`（例如 `1.0.0`；`package-lock.json` 開頭兩處 version 一起改）
- `release-note.md` 的 `## unstaging, …` 改成 `## v1.0.0 — YYYY-MM-DD`（不一致時 `npm run build` 會顯示警告）
- Git tag `version/1.0.0`
- `main`、`dev_bolt`、`release_bolt` 是 bolt.new 時期留下的舊分支
- 除非使用者要求，不要自行 commit、push 或合併分支

## release-note.md

`release-note.md`（原 `CHANGELOG.md`）會顯示在網站的「版本更新」視窗裡。新功能、修正、部署事項都記在這一個檔案，格式：

```
## v0.2.2 — 2026-09-21
### ⚙️ 系統與功能 (Features)      ← 家長看得到
### 📱 介面與體驗 (UI / UX)        ← 家長看得到
### 🐛 錯誤修復 (Bug Fixes)        ← 家長看得到
### 📌 家長操作提醒                ← 家長看得到
### 🚀 部署 (Deployment)           ← 網站不顯示：DB 異動、Edge Function 重新部署、環境設定
### 🔧 技術調整 (Infra)            ← 網站不顯示：重構、套件升級等
```

- 家長看得到的段落：用語以家長看得懂為主，不寫技術細節
- `(Deployment)`、`(Infra)` 段落在**建置時**就被移除（`vite.config.ts` 的 `HIDDEN_SECTIONS`），不會進入網站的 JS 檔；HTML 註解也會移除

## 設計風格

- 畫面主要在手機上使用，以手機版面優先
- 維持現有的視覺風格與深色／淺色主題
- 不要額外安裝 UI 框架或圖示套件，除非使用者要求
