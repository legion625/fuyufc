-- ============================================================
-- FUYU FC 資料庫異動 SQL（累積式）
--
-- 寫法：每個版本一段，以「-- 舊版本 -> 新版本」開頭，依時間往下累加。
-- 流程：
--   1. 開發時先在 fuyufc-dev 執行並測試
--   2. 訂版時，在 release-note.md 的「🚀 部署 (Deployment)」段落註明要執行哪一段
--   3. 在 fuyufc-release 執行該段
--   4. 重新匯出 create_stmt.sql（deployment/db/export-schema.ps1）
--
-- 基準：v0.2.2 的完整結構見 create_stmt.sql（2026-12-13 自 fuyufc-release 匯出）。
-- bolt.new 時期（v0.2.2 以前）的異動紀錄封存在 bolt-migrations/，僅供參考，不要再執行。
-- ============================================================



-- ============================================================
-- 1.0.0 -> 1.1.0
-- 合併重複球員：merge_players(保留球員, 併入球員, 總管密碼)
--   把「併入球員」的所有紀錄移到「保留球員」，最後刪除「併入球員」。
--   整個函式在同一個交易內執行，任何一步失敗都會整筆還原。
--   兩人有重疊紀錄時：
--     所屬球隊：狀態取較高者（active > inactive > not_joined）
--     比賽表現：出席、上場取 OR；進球、助攻相加
--     盃賽出席：出席取 OR
--   球員基本資料以保留球員為準，背號、球衣名字空白時才用併入球員的補上。
--   總管密碼錯誤回傳 false；其他錯誤（同一人、找不到球員）丟出例外。
-- ============================================================
CREATE OR REPLACE FUNCTION public.merge_players(p_keep uuid, p_remove uuid, p_admin_password text)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_remove players%ROWTYPE;
BEGIN
  IF NOT verify_admin_password(p_admin_password) THEN
    RETURN false;
  END IF;
  IF p_keep IS NULL OR p_remove IS NULL OR p_keep = p_remove THEN
    RAISE EXCEPTION '請選擇兩位不同的球員';
  END IF;
  PERFORM 1 FROM players WHERE id = p_keep FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '找不到保留的球員';
  END IF;
  SELECT * INTO v_remove FROM players WHERE id = p_remove FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '找不到要併入的球員';
  END IF;

  -- 1. 所屬球隊
  UPDATE player_team_memberships k
  SET status = r.status
  FROM player_team_memberships r
  WHERE k.player_id = p_keep AND r.player_id = p_remove AND k.team_id = r.team_id
    AND (CASE r.status WHEN 'active' THEN 3 WHEN 'inactive' THEN 2 ELSE 1 END)
      > (CASE k.status WHEN 'active' THEN 3 WHEN 'inactive' THEN 2 ELSE 1 END);
  DELETE FROM player_team_memberships r
  WHERE r.player_id = p_remove
    AND EXISTS (SELECT 1 FROM player_team_memberships k
                WHERE k.player_id = p_keep AND k.team_id = r.team_id);
  UPDATE player_team_memberships SET player_id = p_keep WHERE player_id = p_remove;

  -- 2. 比賽表現
  UPDATE match_performances k
  SET attended = k.attended OR r.attended,
      played   = k.played OR r.played,
      goals    = k.goals + r.goals,
      assists  = k.assists + r.assists
  FROM match_performances r
  WHERE k.player_id = p_keep AND r.player_id = p_remove AND k.match_id = r.match_id;
  DELETE FROM match_performances r
  WHERE r.player_id = p_remove
    AND EXISTS (SELECT 1 FROM match_performances k
                WHERE k.player_id = p_keep AND k.match_id = r.match_id);
  UPDATE match_performances SET player_id = p_keep WHERE player_id = p_remove;

  -- 3. 盃賽出席
  UPDATE tournament_attendances k
  SET attended = k.attended OR r.attended
  FROM tournament_attendances r
  WHERE k.player_id = p_keep AND r.player_id = p_remove AND k.tournament_id = r.tournament_id;
  DELETE FROM tournament_attendances r
  WHERE r.player_id = p_remove
    AND EXISTS (SELECT 1 FROM tournament_attendances k
                WHERE k.player_id = p_keep AND k.tournament_id = r.tournament_id);
  UPDATE tournament_attendances SET player_id = p_keep WHERE player_id = p_remove;

  -- 4. PK 踢球者、PK 守門員
  UPDATE pk_kicks SET player_id = p_keep WHERE player_id = p_remove;
  UPDATE matches SET pk_goalkeeper_id = p_keep WHERE pk_goalkeeper_id = p_remove;

  -- 5. 補齊基本資料，刪除併入球員
  UPDATE players
  SET jersey_number = COALESCE(jersey_number, v_remove.jersey_number),
      jersey_name   = COALESCE(NULLIF(jersey_name, ''), v_remove.jersey_name)
  WHERE id = p_keep;
  DELETE FROM players WHERE id = p_remove;

  RETURN true;
END;
$$;

ALTER FUNCTION public.merge_players(p_keep uuid, p_remove uuid, p_admin_password text) OWNER TO postgres;
GRANT ALL ON FUNCTION public.merge_players(p_keep uuid, p_remove uuid, p_admin_password text) TO anon;
GRANT ALL ON FUNCTION public.merge_players(p_keep uuid, p_remove uuid, p_admin_password text) TO authenticated;
GRANT ALL ON FUNCTION public.merge_players(p_keep uuid, p_remove uuid, p_admin_password text) TO service_role;

-- ------------------------------------------------------------
-- （同一版本）合併賽事：merge_tournaments(目標賽事, 併入賽事, 總管密碼)
--   把「併入賽事」的比賽、出席移到「目標賽事」，最後刪除「併入賽事」。
--   限制：只能合併同一支球隊的賽事；任一邊已鎖定就不允許。
--   比賽：tournament_id 改為目標；tournament（名稱）改成目標賽事名稱；
--         location（地點）只有在「等於併入賽事地點」時才改成目標賽事地點，比賽自己的地點保留
--   出席：兩邊都有同一位球員時，出席取 OR
--   目標賽事日期擴大涵蓋兩邊（開始日取早、結束日取晚）；其他欄位以目標賽事為準。
--   總管密碼錯誤回傳 false；其他錯誤丟出例外。
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.merge_tournaments(p_target uuid, p_source uuid, p_admin_password text)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_target tournaments%ROWTYPE;
  v_source tournaments%ROWTYPE;
BEGIN
  IF NOT verify_admin_password(p_admin_password) THEN
    RETURN false;
  END IF;
  IF p_target IS NULL OR p_source IS NULL OR p_target = p_source THEN
    RAISE EXCEPTION '請選擇兩個不同的賽事';
  END IF;
  SELECT * INTO v_target FROM tournaments WHERE id = p_target FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '找不到目標賽事';
  END IF;
  SELECT * INTO v_source FROM tournaments WHERE id = p_source FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '找不到要併入的賽事';
  END IF;
  IF v_target.team_id <> v_source.team_id THEN
    RAISE EXCEPTION '只能合併同一支球隊的賽事';
  END IF;
  IF v_target.frozen OR v_source.frozen THEN
    RAISE EXCEPTION '賽事已鎖定，請先解除鎖定';
  END IF;

  -- 1. 出席
  UPDATE tournament_attendances t
  SET attended = t.attended OR s.attended
  FROM tournament_attendances s
  WHERE t.tournament_id = p_target AND s.tournament_id = p_source AND t.player_id = s.player_id;
  DELETE FROM tournament_attendances s
  WHERE s.tournament_id = p_source
    AND EXISTS (SELECT 1 FROM tournament_attendances t
                WHERE t.tournament_id = p_target AND t.player_id = s.player_id);
  UPDATE tournament_attendances SET tournament_id = p_target WHERE tournament_id = p_source;

  -- 2. 比賽（必須在刪除賽事前搬移，否則 FK 的 ON DELETE SET NULL 會把比賽變成未分類）
  --    地點只改「仍沿用併入賽事地點」的比賽；比賽自己有不同地點的保留（規則同 trigger sync_match_snapshot）
  UPDATE matches
  SET tournament_id = p_target,
      tournament    = v_target.name,
      location      = CASE WHEN location = COALESCE(v_source.location, '')
                           THEN COALESCE(v_target.location, '')
                           ELSE location END
  WHERE tournament_id = p_source;

  -- 3. 目標賽事日期擴大涵蓋兩邊（LEAST / GREATEST 會忽略 NULL）
  UPDATE tournaments
  SET start_date = LEAST(start_date, v_source.start_date),
      end_date   = GREATEST(end_date, v_source.end_date)
  WHERE id = p_target;

  -- 4. 刪除併入賽事
  DELETE FROM tournaments WHERE id = p_source;

  RETURN true;
END;
$$;

ALTER FUNCTION public.merge_tournaments(p_target uuid, p_source uuid, p_admin_password text) OWNER TO postgres;
GRANT ALL ON FUNCTION public.merge_tournaments(p_target uuid, p_source uuid, p_admin_password text) TO anon;
GRANT ALL ON FUNCTION public.merge_tournaments(p_target uuid, p_source uuid, p_admin_password text) TO authenticated;
GRANT ALL ON FUNCTION public.merge_tournaments(p_target uuid, p_source uuid, p_admin_password text) TO service_role;

-- ------------------------------------------------------------
-- （同一版本）修改賽事名稱或地點時，同步底下比賽的快照欄位
--   matches.tournament（賽事名稱）：一律同步成新名稱
--   matches.location（地點）：保留為「比賽自己的地點」，可以和賽事地點不同；
--     只同步「仍等於賽事舊地點」的比賽（代表它沿用賽事地點），已經不同的不動。
--   用 trigger 而不是寫在 Edge Function：和修改賽事在同一個交易內完成，
--   不論從哪裡修改賽事（Edge Function、SQL Editor）都會同步。
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sync_match_snapshot_fn()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.name IS DISTINCT FROM OLD.name THEN
    UPDATE public.matches SET tournament = NEW.name
    WHERE tournament_id = NEW.id;
  END IF;
  IF NEW.location IS DISTINCT FROM OLD.location THEN
    UPDATE public.matches SET location = COALESCE(NEW.location, '')
    WHERE tournament_id = NEW.id AND location = COALESCE(OLD.location, '');
  END IF;
  RETURN NEW;
END;
$$;

ALTER FUNCTION public.sync_match_snapshot_fn() OWNER TO postgres;

DROP TRIGGER IF EXISTS sync_match_snapshot ON public.tournaments;
CREATE TRIGGER sync_match_snapshot
AFTER UPDATE OF name, location ON public.tournaments
FOR EACH ROW EXECUTE FUNCTION public.sync_match_snapshot_fn();

-- 一次性資料修正：修正 trigger 建立前已經不一致的比賽
--   目前畫面上沒有任何地方能單獨修改比賽地點，所以現有比賽的地點都是賽事地點的快照，可以直接對齊。
--   ⚠️ 正式區執行時會修改既有比賽資料（只動名稱、地點這兩個快照欄位）。可先執行下面的 SELECT 看會影響哪些比賽：
--   SELECT m.match_date, m.opponent, m.tournament, t.name, m.location, t.location
--   FROM matches m JOIN tournaments t ON t.id = m.tournament_id
--   WHERE m.tournament IS DISTINCT FROM t.name OR m.location IS DISTINCT FROM COALESCE(t.location, '');
UPDATE public.matches m
SET tournament = t.name,
    location   = COALESCE(t.location, '')
FROM public.tournaments t
WHERE m.tournament_id = t.id
  AND (m.tournament IS DISTINCT FROM t.name OR m.location IS DISTINCT FROM COALESCE(t.location, ''));

-- ============================================================
-- 1.1.0 -> 1.2.0
-- 收緊 RLS：需要密碼或只經 Edge Function 的寫入，前端公開的 anon key 不能直接做
--   背景：原本各表的 policy 對 anon 全開（USING (true)），用 REST API 直接
--         DELETE /rest/v1/matches?id=eq... 就能繞過 Edge Function 的密碼檢查。
--   Edge Function 用 service_role 連線，不受 RLS 限制；SECURITY DEFINER 函式以擁有者 postgres 執行，
--   資料表沒有 FORCE ROW LEVEL SECURITY，也不受限制。所以以下調整只影響「前端直接寫入」。
--
--   前端仍可直接做的事（調整後）：
--     讀取：全部資料表
--     新增：比賽（含表現、PK、影片）、盃賽、盃賽出席、球員、球隊、球員所屬球隊
--           比賽與出席不能加到已鎖定的盃賽；新增的盃賽不能直接是鎖定狀態
--     修改：球員、球隊、球員所屬球隊；盃賽出席只能改成「出席」且盃賽未鎖定（點名頁的 upsert 需要）
--     刪除：球員所屬球隊（球隊頁移除隊員）
--   改經 Edge Function：比賽、盃賽的修改與刪除（原本就是）、刪除球員、刪除球隊（新增，需總管密碼）
-- ------------------------------------------------------------

-- 1. 拿掉 anon 的刪除權限
DROP POLICY IF EXISTS anon_delete_matches      ON public.matches;
DROP POLICY IF EXISTS anon_delete_performances ON public.match_performances;
DROP POLICY IF EXISTS anon_delete_pk_kicks     ON public.pk_kicks;
DROP POLICY IF EXISTS anon_delete_match_videos ON public.match_videos;
DROP POLICY IF EXISTS anon_delete_tournaments  ON public.tournaments;
DROP POLICY IF EXISTS anon_delete_t_att        ON public.tournament_attendances;
DROP POLICY IF EXISTS anon_delete_players      ON public.players;
DROP POLICY IF EXISTS anon_delete_teams        ON public.teams;

-- 2. 拿掉 anon 的修改權限
DROP POLICY IF EXISTS anon_update_matches      ON public.matches;
DROP POLICY IF EXISTS anon_update_performances ON public.match_performances;
DROP POLICY IF EXISTS anon_update_pk_kicks     ON public.pk_kicks;
DROP POLICY IF EXISTS anon_update_match_videos ON public.match_videos;
DROP POLICY IF EXISTS anon_update_tournaments  ON public.tournaments;

-- 3. 盃賽出席：只能改成「出席」，且盃賽未鎖定（出席點名頁、登錄比賽用 upsert，衝突時會走 UPDATE）
DROP POLICY IF EXISTS anon_update_t_att ON public.tournament_attendances;
CREATE POLICY anon_update_t_att ON public.tournament_attendances FOR UPDATE TO authenticated, anon
  USING (NOT EXISTS (SELECT 1 FROM public.tournaments t WHERE t.id = tournament_attendances.tournament_id AND t.frozen))
  WITH CHECK (attended = true
              AND NOT EXISTS (SELECT 1 FROM public.tournaments t WHERE t.id = tournament_attendances.tournament_id AND t.frozen));

-- 4. 新增時檢查盃賽未鎖定
DROP POLICY IF EXISTS anon_insert_t_att ON public.tournament_attendances;
CREATE POLICY anon_insert_t_att ON public.tournament_attendances FOR INSERT TO authenticated, anon
  WITH CHECK (NOT EXISTS (SELECT 1 FROM public.tournaments t WHERE t.id = tournament_attendances.tournament_id AND t.frozen));

DROP POLICY IF EXISTS anon_insert_matches ON public.matches;
CREATE POLICY anon_insert_matches ON public.matches FOR INSERT TO authenticated, anon
  WITH CHECK (matches.tournament_id IS NULL
              OR NOT EXISTS (SELECT 1 FROM public.tournaments t WHERE t.id = matches.tournament_id AND t.frozen));

DROP POLICY IF EXISTS anon_insert_performances ON public.match_performances;
CREATE POLICY anon_insert_performances ON public.match_performances FOR INSERT TO authenticated, anon
  WITH CHECK (NOT EXISTS (SELECT 1 FROM public.matches m JOIN public.tournaments t ON t.id = m.tournament_id
                          WHERE m.id = match_performances.match_id AND t.frozen));

DROP POLICY IF EXISTS anon_insert_pk_kicks ON public.pk_kicks;
CREATE POLICY anon_insert_pk_kicks ON public.pk_kicks FOR INSERT TO authenticated, anon
  WITH CHECK (NOT EXISTS (SELECT 1 FROM public.matches m JOIN public.tournaments t ON t.id = m.tournament_id
                          WHERE m.id = pk_kicks.match_id AND t.frozen));

DROP POLICY IF EXISTS anon_insert_match_videos ON public.match_videos;
CREATE POLICY anon_insert_match_videos ON public.match_videos FOR INSERT TO authenticated, anon
  WITH CHECK (NOT EXISTS (SELECT 1 FROM public.matches m JOIN public.tournaments t ON t.id = m.tournament_id
                          WHERE m.id = match_videos.match_id AND t.frozen));

DROP POLICY IF EXISTS anon_insert_tournaments ON public.tournaments;
CREATE POLICY anon_insert_tournaments ON public.tournaments FOR INSERT TO authenticated, anon
  WITH CHECK (frozen IS NOT TRUE);

-- 5. 驗證密碼、管理用的函式只給 Edge Function（service_role）呼叫
--    前端沒有直接呼叫任何資料庫函式（.rpc）。不收回的話，可以直接打 /rest/v1/rpc/verify_admin_password 無限次猜密碼。
--    PostgreSQL 預設把函式的 EXECUTE 給 PUBLIC，所以 PUBLIC 也要收回。
REVOKE EXECUTE ON FUNCTION public.verify_admin_password(text)                        FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.verify_team_password(uuid, text)                   FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.set_admin_password(text, text)                     FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.set_team_password(uuid, text, text)                FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.set_tournament_frozen(uuid, boolean, text)         FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.merge_players(uuid, uuid, text)                    FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.merge_tournaments(uuid, uuid, text)                FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.verify_admin_password(text)                        TO service_role;
GRANT  EXECUTE ON FUNCTION public.verify_team_password(uuid, text)                   TO service_role;
GRANT  EXECUTE ON FUNCTION public.set_admin_password(text, text)                     TO service_role;
GRANT  EXECUTE ON FUNCTION public.set_team_password(uuid, text, text)                TO service_role;
GRANT  EXECUTE ON FUNCTION public.set_tournament_frozen(uuid, boolean, text)         TO service_role;
GRANT  EXECUTE ON FUNCTION public.merge_players(uuid, uuid, text)                    TO service_role;
GRANT  EXECUTE ON FUNCTION public.merge_tournaments(uuid, uuid, text)                TO service_role;

-- 6. 之後新建的函式預設不給 anon／authenticated 執行（要開放給前端時再個別 GRANT）
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated;



-- ============================================================
-- 1.2.0 -> unstaging
-- 比賽狀態：matches.status
--   scheduled 未開始、live 比賽中、finished 已結束
--   只有 finished 的比賽才顯示勝／和／負、計入勝和負統計（判斷在前端）
--   既有比賽全部視為 finished；預設值也是 finished，舊版前端新增的比賽不受影響
--   新增：前端直接 INSERT（RLS 沿用 anon_insert_matches，不需調整）
--   修改：經 Edge Function team-auth 的 update-match（需重新部署）
-- ============================================================
ALTER TABLE public.matches
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'finished';

ALTER TABLE public.matches DROP CONSTRAINT IF EXISTS matches_status_check;
ALTER TABLE public.matches
  ADD CONSTRAINT matches_status_check CHECK (status IN ('scheduled', 'live', 'finished'));
