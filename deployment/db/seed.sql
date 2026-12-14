-- ============================================================
-- 開發環境假資料（只給 fuyufc-dev 用，絕對不要在正式資料庫執行）
-- 球員、對手皆為虛構。
--
-- 密碼（開發環境專用）：
--   U8 球隊密碼  fuyu8
--   U10 球隊密碼 fuyu10
--   總管密碼     admin
--
-- 前提：已先執行 create_stmt.sql 建立結構。
-- ============================================================

-- 整份包在一個交易裡：任何一句失敗，全部還原，不會留下一半的資料
BEGIN;

-- create_stmt.sql（pg_dump 匯出）會把連線的 search_path 清空；
-- 若在同一個連線接著執行本檔，不指定就會找不到資料表。SET LOCAL 只在這個交易內有效
SET LOCAL search_path TO public, extensions;

-- 防呆：已經有比賽資料就中止，避免誤跑在正式資料庫
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM matches) THEN
    RAISE EXCEPTION '資料庫已有比賽資料，seed 中止（這可能是正式資料庫！）';
  END IF;
END $$;

-- 總管密碼
INSERT INTO app_config (key, value)
VALUES ('admin_password_hash', encode(extensions.digest('admin', 'sha256'), 'hex'))
ON CONFLICT (key) DO NOTHING;

-- 球隊
INSERT INTO teams (id, name, slug, home_kit_color, away_kit_color) VALUES
  ('00000000-0000-0000-0000-0000000000a1', '測試小將 U8', 'u8', '#1e40af', '#ffffff'),
  ('00000000-0000-0000-0000-0000000000a2', '測試小將 U10', 'u10', '#b91c1c', '#ffffff')
ON CONFLICT (slug) DO NOTHING;

INSERT INTO team_passwords (team_id, password_hash)
SELECT id, encode(extensions.digest(CASE slug WHEN 'u8' THEN 'fuyu8' ELSE 'fuyu10' END, 'sha256'), 'hex')
FROM teams WHERE slug IN ('u8', 'u10')
ON CONFLICT (team_id) DO NOTHING;

-- 球員
INSERT INTO players (id, name, jersey_number, jersey_name) VALUES
  ('00000000-0000-0000-0000-000000000101', '王小明', 7,  'MING'),
  ('00000000-0000-0000-0000-000000000102', '李大華', 10, 'HUA'),
  ('00000000-0000-0000-0000-000000000103', '陳阿宏', 1,  'HONG'),
  ('00000000-0000-0000-0000-000000000104', '林小安', 5,  'AN'),
  ('00000000-0000-0000-0000-000000000105', '張志豪', 9,  'HAO'),
  ('00000000-0000-0000-0000-000000000106', '黃子軒', 11, 'XUAN'),
  ('00000000-0000-0000-0000-000000000107', '吳承恩', 3,  'EN'),
  ('00000000-0000-0000-0000-000000000108', '劉品睿', 8,  'RUI');

-- 球員所屬球隊（前 6 位在 U8，後 2 位在 U10）
INSERT INTO player_team_memberships (player_id, team_id, status)
SELECT p.id, t.id, 'active'
FROM players p, teams t
WHERE t.slug = 'u8' AND p.jersey_number IN (7, 10, 1, 5, 9, 11);

INSERT INTO player_team_memberships (player_id, team_id, status)
SELECT p.id, t.id, 'active'
FROM players p, teams t
WHERE t.slug = 'u10' AND p.jersey_number IN (3, 8);

-- 盃賽
INSERT INTO tournaments (id, name, type, team_id, start_date, end_date, location, final_rank)
SELECT '00000000-0000-0000-0000-000000000201', '測試春季盃', 'cup', id,
       '2026-10-04', '2026-10-05', '測試運動公園', 3
FROM teams WHERE slug = 'u8';

INSERT INTO tournaments (id, name, type, team_id, start_date, end_date, location)
SELECT '00000000-0000-0000-0000-000000000202', '測試秋冬聯賽', 'league', id,
       '2026-11-01', '2026-12-20', '測試田徑場'
FROM teams WHERE slug = 'u8';

-- 比賽（舊欄位 tournament / location 仍為 NOT NULL，一併填入）
INSERT INTO matches (id, match_date, tournament, location, opponent, our_score, opp_score,
                     team_id, tournament_id, stage, pk_our, pk_opp, notes, kit, weather)
SELECT v.id::uuid, v.d::date, v.tn, v.loc, v.opp, v.os, v.ps,
       (SELECT id FROM teams WHERE slug = 'u8'), v.tid::uuid, v.stage, v.pko, v.pkp, v.notes, v.kit, v.weather
FROM (VALUES
  ('00000000-0000-0000-0000-000000000301', '2026-10-04', '測試春季盃', '測試運動公園', '藍鯨足球', 3, 1,
   '00000000-0000-0000-0000-000000000201', 0, NULL::smallint, NULL::smallint, '開場就進球！', 'home', 'sunny'),
  ('00000000-0000-0000-0000-000000000302', '2026-10-04', '測試春季盃', '測試運動公園', '火焰少年', 1, 2,
   '00000000-0000-0000-0000-000000000201', 0, NULL, NULL, '', 'away', 'cloudy'),
  ('00000000-0000-0000-0000-000000000303', '2026-10-05', '測試春季盃', '測試運動公園', '綠洲 FC', 2, 2,
   '00000000-0000-0000-0000-000000000201', 3, 3::smallint, 2::smallint, '季軍賽 PK 大戰獲勝', 'home', 'sunny'),
  ('00000000-0000-0000-0000-000000000304', '2026-11-08', '測試秋冬聯賽', '測試田徑場', '藍鯨足球', 4, 0,
   '00000000-0000-0000-0000-000000000202', 0, NULL, NULL, '', NULL, NULL)
) AS v(id, d, tn, loc, opp, os, ps, tid, stage, pko, pkp, notes, kit, weather);

-- 比賽狀態（測試「未開始」「比賽中」用）：上面的比賽都是預設的 finished（已結束）
--   306 比賽中：比分 1:1，不顯示勝／和／負、不計入勝和負，但進球計入排行
--   307 未開始：比分 0:0，畫面不顯示比分
INSERT INTO matches (id, match_date, tournament, location, opponent, our_score, opp_score,
                     team_id, tournament_id, stage, status)
SELECT v.id::uuid, v.d::date, '測試秋冬聯賽', '測試田徑場', v.opp, v.os, v.ps,
       (SELECT id FROM teams WHERE slug = 'u8'), '00000000-0000-0000-0000-000000000202'::uuid, 0, v.status
FROM (VALUES
  ('00000000-0000-0000-0000-000000000306', '2026-12-13', '火焰少年', 1, 1, 'live'),
  ('00000000-0000-0000-0000-000000000307', '2026-12-20', '綠洲 FC',  0, 0, 'scheduled')
) AS v(id, d, opp, os, ps, status);

-- 個人表現
INSERT INTO match_performances (match_id, player_id, attended, played, goals, assists) VALUES
  ('00000000-0000-0000-0000-000000000301', '00000000-0000-0000-0000-000000000101', true, true, 2, 0),
  ('00000000-0000-0000-0000-000000000301', '00000000-0000-0000-0000-000000000102', true, true, 1, 1),
  ('00000000-0000-0000-0000-000000000301', '00000000-0000-0000-0000-000000000103', true, true, 0, 0),
  ('00000000-0000-0000-0000-000000000301', '00000000-0000-0000-0000-000000000104', true, true, 0, 1),
  ('00000000-0000-0000-0000-000000000302', '00000000-0000-0000-0000-000000000105', true, true, 1, 0),
  ('00000000-0000-0000-0000-000000000302', '00000000-0000-0000-0000-000000000103', true, true, 0, 0),
  ('00000000-0000-0000-0000-000000000302', '00000000-0000-0000-0000-000000000106', true, false, 0, 0),
  ('00000000-0000-0000-0000-000000000303', '00000000-0000-0000-0000-000000000101', true, true, 1, 0),
  ('00000000-0000-0000-0000-000000000303', '00000000-0000-0000-0000-000000000102', true, true, 1, 0),
  ('00000000-0000-0000-0000-000000000303', '00000000-0000-0000-0000-000000000103', true, true, 0, 0),
  ('00000000-0000-0000-0000-000000000304', '00000000-0000-0000-0000-000000000105', true, true, 2, 1),
  ('00000000-0000-0000-0000-000000000304', '00000000-0000-0000-0000-000000000106', true, true, 2, 0),
  ('00000000-0000-0000-0000-000000000306', '00000000-0000-0000-0000-000000000105', true, true, 1, 0);

-- PK 紀錄（季軍賽）
UPDATE matches SET pk_goalkeeper_id = '00000000-0000-0000-0000-000000000103'
WHERE id = '00000000-0000-0000-0000-000000000303';

INSERT INTO pk_kicks (match_id, kick_order, side, player_id, scored) VALUES
  ('00000000-0000-0000-0000-000000000303', 1, 'our', '00000000-0000-0000-0000-000000000101', true),
  ('00000000-0000-0000-0000-000000000303', 1, 'opp', NULL, true),
  ('00000000-0000-0000-0000-000000000303', 2, 'our', '00000000-0000-0000-0000-000000000102', true),
  ('00000000-0000-0000-0000-000000000303', 2, 'opp', NULL, false),
  ('00000000-0000-0000-0000-000000000303', 3, 'our', '00000000-0000-0000-0000-000000000105', true),
  ('00000000-0000-0000-0000-000000000303', 3, 'opp', NULL, true);

-- 盃賽出席
INSERT INTO tournament_attendances (tournament_id, player_id, attended)
SELECT '00000000-0000-0000-0000-000000000201', id, true FROM players
WHERE jersey_number IN (7, 10, 1, 5, 9, 11);

-- 重複賽事（測試「合併賽事」用）：測試春季盃第二天被另外建立成一個賽事
--   有 1 場比賽、2 筆出席（王小明與春季盃重疊、林小安未出席）
INSERT INTO tournaments (id, name, type, team_id, start_date, end_date, location)
SELECT '00000000-0000-0000-0000-000000000203', '春季盃第二天', 'cup', id,
       '2026-10-06', '2026-10-06', '測試運動公園'
FROM teams WHERE slug = 'u8';

INSERT INTO matches (id, match_date, tournament, location, opponent, our_score, opp_score, team_id, tournament_id, stage)
SELECT '00000000-0000-0000-0000-000000000305', '2026-10-06', '春季盃第二天', '測試運動公園', '火焰少年', 1, 0,
       id, '00000000-0000-0000-0000-000000000203', 0
FROM teams WHERE slug = 'u8';

INSERT INTO match_performances (match_id, player_id, attended, played, goals, assists) VALUES
  ('00000000-0000-0000-0000-000000000305', '00000000-0000-0000-0000-000000000101', true, true, 1, 0);

INSERT INTO tournament_attendances (tournament_id, player_id, attended) VALUES
  ('00000000-0000-0000-0000-000000000203', '00000000-0000-0000-0000-000000000101', true),
  ('00000000-0000-0000-0000-000000000203', '00000000-0000-0000-0000-000000000104', false);

-- 重複球員（測試「合併重複球員」用）：王小明被重複建立，第二筆沒有背號
--   與 101 重疊：U8 所屬球隊（這筆是 inactive）、季軍賽 303 的表現、春季盃出席
--   只有這筆有：比賽 302 的表現
INSERT INTO players (id, name, jersey_number, jersey_name) VALUES
  ('00000000-0000-0000-0000-000000000109', '王小明', NULL, NULL);

INSERT INTO player_team_memberships (player_id, team_id, status)
SELECT '00000000-0000-0000-0000-000000000109', id, 'inactive' FROM teams WHERE slug = 'u8';

INSERT INTO match_performances (match_id, player_id, attended, played, goals, assists) VALUES
  ('00000000-0000-0000-0000-000000000302', '00000000-0000-0000-0000-000000000109', true, true, 0, 1),
  ('00000000-0000-0000-0000-000000000303', '00000000-0000-0000-0000-000000000109', true, false, 0, 1);

INSERT INTO tournament_attendances (tournament_id, player_id, attended) VALUES
  ('00000000-0000-0000-0000-000000000201', '00000000-0000-0000-0000-000000000109', true);

-- 影片連結
INSERT INTO match_videos (match_id, url, title) VALUES
  ('00000000-0000-0000-0000-000000000301', 'https://www.youtube.com/watch?v=dQw4w9WgXcQ', '測試影片');

COMMIT;
