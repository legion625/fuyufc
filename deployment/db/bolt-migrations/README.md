# bolt.new 時期的 migration（封存）

這些是 2026-07 ～ 2026-09 在 bolt.new 開發時產生的 Supabase migration，**僅供參考，不要再執行**。

- 紀錄不完整：`tournaments` 資料表、`matches.tournament_id`、`matches.stage` 當時是直接在資料庫建立的，沒有對應的檔案。
- 正式資料庫的實際結構以 `../create_stmt.sql`（自 fuyufc-release 匯出）為準。
- 之後的資料庫異動寫在 `../update_db.sql`。
