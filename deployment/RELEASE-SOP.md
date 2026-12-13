# 訂版與部署 SOP

這份 SOP 說明從「開發分支改好」到「家長看到新版本」的完整步驟。
Git 操作以 **Git Extensions** 為主；範例版本號以 `1.0.0` 表示，請換成實際版號。

```
開發分支 A ─┐
開發分支 B ─┼─合併─► master ─► 決定版號、訂版 commit、打 tag ─► 合併 ─► release_render ─push─► Render 自動部署
開發分支 C ─┘
   ①準備                        ②訂版                                    ③部署                      ④確認
```

| 名詞 | 意思 |
|---|---|
| 訂版 | 在 `master` 上決定這次要併入哪些開發分支，合併後再決定版號、整理 release-note、打 tag。這時正式網站還沒有變 |
| 部署 | 把 `master` 合併到 `release_render` 並 push，Render 自動建置後，正式網站才會更新 |

---

## ① 準備（在每個要併入的開發分支上）

開發分支**不改版號**。版號要等 master 決定併入哪些分支之後才知道。

- [ ] 改動都已 commit，沒有遺漏的檔案
- [ ] 在專案資料夾執行，兩個都沒有錯誤：
  ```
  npm.cmd run typecheck
  npm.cmd run build
  ```
- npm.cmd run typecheck: 成功：只顯示一行 > tsc --noEmit -p tsconfig.app.json，接著回到提示字元，沒有其他訊息。
- npm.cmd run build

- [ ] `release-note.md` 的 `## unstaging, …` 底下已寫好這個分支做了什麼（開發時就該寫）

---

## ② 訂版（在 master 上）

### 2-1 合併開發分支到 master

1. 工具列的分支下拉選單（或 **Commands → Checkout branch**）→ 切換到 **`master`**
2. 決定這次要併入哪些開發分支（可以不只一個）
3. 每個分支各做一次：**Commands → Merge branches** → 選開發分支 → **Merge**
   - 每次合併會在 master 上產生一個合併 commit
4. 有衝突的話先停下來處理（或找 Claude 協助），不要硬合

> **多個分支時，`release-note.md` 幾乎一定會衝突**：每個分支都在同一個 `## unstaging` 段落底下加了內容。處理方式是**兩邊都保留**，把同類的項目放在同一個 `###` 段落下，只留一個 `## unstaging` 標題。

### 2-2 確認合併後的程式

各分支單獨沒問題，合在一起不一定沒問題，所以在 master 上再檢查一次：

- [ ] 執行，兩個都沒有錯誤：
  ```
  npm.cmd run typecheck
  npm.cmd run build
  ```

### 2-3 決定版號

看合併進來的內容決定。格式 `主版本.次版本.修訂`：

| 改動 | 加哪一碼 | 例子 |
|---|---|---|
| 平台、架構的大改動 | 主版本 | 0.2.2 → **1**.0.0 |
| 新功能 | 次版本 | 1.0.0 → 1.**1**.0 |
| 只有錯誤修正或技術調整 | 修訂 | 1.1.0 → 1.1.**1** |

多個分支一起併入時，以**最大的那一項**為準（例如一個修 bug、一個加新功能 → 加次版本）。

### 2-4 修改版號（兩個檔案，三個地方）

- [ ] `package.json`：`"version": "1.0.0"`
- [ ] `package-lock.json`：開頭的兩個 `"version"`（第 3 行附近、`"packages"` → `""` 底下）都改成 `1.0.0`
- [ ] `release-note.md`：`## unstaging, YYYY-MM-DD` 改成 `## v1.0.0 — YYYY-MM-DD`（日期是訂版當天）
- [ ] `deployment/db/update_db.sql`：`-- 舊版本 -> unstaging` 改成 `-- 舊版本 -> 1.0.0`（沒有資料庫異動就沒有這段）

### 2-5 檢查 release-note.md

- [ ] 各分支的內容都在，沒有在解衝突時漏掉
- [ ] 家長看得到的段落（Features、UI/UX、Bug Fixes、家長操作提醒）用家長看得懂的話寫，沒有技術名詞
- [ ] `### 🚀 部署 (Deployment)` 寫清楚這次要做的事：要不要執行 `update_db.sql`、要不要重新部署 Edge Function、要不要改 Render 的環境設定（多個分支的資料庫異動要合併成同一個版本段落 `-- 舊版本 -> 1.0.0`）
- [ ] 再執行一次 `npm.cmd run build`，**不能出現「版本號不一致」警告**

### 2-6 訂版 commit

- [ ] Git Extensions → **Commit**（在 master 上），訊息：`訂版 1.0.0`

### 2-7 打 tag

1. 在剛才的「訂版 1.0.0」commit 上按右鍵 → **Create new tag**（或 **Commands → Create tag**）
2. Tag name：`version/1.0.0`
3. 按 **Create tag**

---

## ③ 部署

### 3-1 正式區資料庫（只有 release-note 的 Deployment 段落要求時才做）

⚠️ 這一步會**直接改到家長正在用的資料庫**，請一步一步來。

1. 執行前先備份（Free 方案沒有自動備份，要自己備份）：
   - pgAdmin → **fuyufc-release** → Databases → **postgres** 按右鍵 → **Backup…**
   - Filename：`D:\MyModule\fuyufc\deployment\db\backup\fuyufc-release-YYYY-MM-DD.backup`，Format：**Custom**
   - 按 **Backup**，看到「Successfully completed」且檔案大小大於 0
   - 這個資料夾已被 `.gitignore` 忽略；檔案含家長的真實資料，不要分享出去
2. pgAdmin → **fuyufc-release** → postgres → **Query Tool**
3. **確認分頁標題是 fuyufc-release**（如果有設定顏色，應該是紅色）
4. 打開 `deployment/db/update_db.sql`，**只選取這次版本的段落**（例如 `-- 0.2.2 -> 1.0.0`）→ 執行選取範圍
5. 確認沒有錯誤訊息

### 3-2 Edge Function（只有 Deployment 段落要求時才做）

1. 對 `deployment/deploy-function.ps1` 按右鍵 → **用 PowerShell 執行**
2. 選 **2（release）** → 確認畫面上的 Project ID 是 `xxtovuzlehyhlggqrpuq` → 輸入 **yes**
3. 看到綠色「部署完成」

> 資料庫和 Edge Function 要在網站（3-3）**之前**部署：新版網站可能需要新的欄位或新的 Edge Function 功能，順序反過來，家長會在中間的幾分鐘遇到錯誤。

### 3-3 網站（合併到 release_render 並 push）

1. 切換到 **`release_render`**
2. **Commands → Merge branches** → 選 **`master`** → **Merge**
3. **Push**（工具列的上箭頭）：
   - 勾選 push **`master`** 和 **`release_render`**
   - 勾選 **Push tags**（或在 Push 視窗的 Tags 分頁選 `version/1.0.0`），tag 才會上 GitHub
4. Push 之後，Render 會自動開始建置

---

## ④ 部署後確認

### 4-1 Render 建置

- [ ] Render 後台 → fuyufc → **Events**，最新一筆顯示 **Deploy live**（約數分鐘）
- [ ] 如果顯示 **Failed**，打開 Logs 看錯誤；正式網站會繼續跑舊版，不會壞掉

### 4-2 正式網站

打開 https://fuyufc.onrender.com （手機也看一次）：

- [ ] 頁面頂端**沒有**黃色「開發環境」提示條（有的話代表連到了開發區，立即處理）
- [ ] 「更新紀錄」視窗標題顯示 **目前版本 v1.0.0**
- [ ] 視窗裡看得到這次家長可見的內容，**看不到** Deployment、Infra 段落
- [ ] 賽果、球員等資料正常顯示（是真實資料，不是「測試小將」）
- [ ] 這次修改的功能實際操作一次（只看，不要為了測試而新增或刪除真實資料）

### 4-3 收尾

- [ ] 若這次有資料庫異動：從 fuyufc-dev 重新匯出結構 `npm.cmd run db:export -- -Env default`，確認 `create_stmt.sql` 有變化就 commit
- [ ] 還要繼續使用的開發分支，各自切過去把 `master` 合併回來（**Commands → Merge branches** → `master`），讓開發分支拿到訂版 commit 和其他分支的改動；這次沒併入的分支也要做，以免下次合併時衝突變多
- [ ] 在 `release-note.md` 最上面新增下一版的段落 `## unstaging, YYYY-MM-DD`

---

## 出問題時：退回上一版

正式網站有問題，又不能馬上修好時：

1. **Render 後台 → Events** → 找到上一次成功的部署 → **Rollback**（最快，幾分鐘內恢復）
2. 之後在開發分支修正，重新走一次這份 SOP，版號加一碼（例如 1.0.1）

注意：Rollback 只會退回**網站**。如果這次有執行 `update_db.sql` 或部署 Edge Function，它們**不會**跟著退回，要另外判斷是否需要處理。
