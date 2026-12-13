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
-- 1.0.0 -> 1.1.0（版號訂版時確定）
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
