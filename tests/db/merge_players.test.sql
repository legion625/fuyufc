-- ============================================================
-- 測試：merge_players（合併重複球員）
--
-- 執行方式：Supabase 後台 → fuyufc-dev → SQL Editor，整份貼上執行
--   全部通過：結果顯示「merge_players：全部通過」
--   有失敗：顯示紅色錯誤「測試失敗：…」，說明哪一項不符合預期
--
-- 不會留下任何資料：
--   測試資料、總管密碼都在 DO 區塊內的子交易建立，
--   測完一定丟出例外讓子交易 rollback（不論成功或失敗），資料庫維持原狀。
--   測試用自己建立的球隊、球員、比賽，不依賴 seed.sql 的資料。
--
-- 雖然會全部還原，仍請只在 fuyufc-dev 執行。
-- ============================================================

DO $$
DECLARE
  -- 測試用 id
  t1 uuid := gen_random_uuid();   -- 球隊 1
  t2 uuid := gen_random_uuid();   -- 球隊 2
  tr1 uuid := gen_random_uuid();  -- 盃賽 1（已鎖定）
  tr2 uuid := gen_random_uuid();  -- 盃賽 2
  m1 uuid := gen_random_uuid();   -- 比賽 1：兩人都有表現
  m2 uuid := gen_random_uuid();   -- 比賽 2：只有併入球員
  m3 uuid := gen_random_uuid();   -- 比賽 3：只有保留球員
  k uuid := gen_random_uuid();    -- 保留球員
  r uuid := gen_random_uuid();    -- 併入球員
  o uuid := gen_random_uuid();    -- 不相干的球員
  pw text := '__merge_players_test__';
  v_result text;
  v_ok boolean;
  v_int int;
  rec record;
BEGIN
  BEGIN  -- 子交易：結尾一定 rollback

    -- ---------- 準備情境 ----------
    -- 測試用總管密碼（子交易結束後還原成原本的密碼）
    INSERT INTO public.app_config (key, value)
    VALUES ('admin_password_hash', encode(extensions.digest(pw, 'sha256'), 'hex'))
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;

    INSERT INTO public.teams (id, name, slug) VALUES
      (t1, '測試合併隊1', 'merge-test-' || t1),
      (t2, '測試合併隊2', 'merge-test-' || t2);

    INSERT INTO public.players (id, name, jersey_number, jersey_name) VALUES
      (k, '測試甲', NULL, 'KEEP'),   -- 沒有背號，應由 r 補上
      (r, '測試甲', 9,    'REM'),
      (o, '測試乙', 5,    'OTHER');

    INSERT INTO public.player_team_memberships (player_id, team_id, status) VALUES
      (k, t1, 'inactive'),
      (r, t1, 'active'),       -- 與 k 重疊，active 較高 → k 應變 active
      (r, t2, 'not_joined'),   -- k 沒有 → 應移到 k
      (o, t1, 'active');

    INSERT INTO public.tournaments (id, name, team_id, frozen) VALUES
      (tr1, '測試合併盃1', t1, true),   -- 已鎖定：照樣合併
      (tr2, '測試合併盃2', t1, false);

    INSERT INTO public.matches (id, match_date, tournament, location, opponent, team_id, tournament_id, pk_goalkeeper_id) VALUES
      (m1, '2026-01-01', '測試合併盃1', '測試場', '對手A', t1, tr1, r),
      (m2, '2026-01-02', '測試合併盃1', '測試場', '對手B', t1, tr1, NULL),
      (m3, '2026-01-03', '測試合併盃2', '測試場', '對手C', t1, tr2, NULL);

    INSERT INTO public.match_performances (match_id, player_id, attended, played, goals, assists) VALUES
      (m1, k, true,  false, 1, 0),
      (m1, r, true,  true,  2, 1),   -- 重疊 → k：出席 t、上場 t、進球 3、助攻 1
      (m1, o, true,  true,  4, 4),   -- 不相干，不可變動
      (m2, r, true,  false, 0, 2),   -- 只有 r → 移到 k
      (m3, k, false, false, 0, 0);   -- 只有 k → 不變

    INSERT INTO public.tournament_attendances (tournament_id, player_id, attended) VALUES
      (tr1, k, false),
      (tr1, r, true),    -- 重疊 → k 出席 true
      (tr2, r, true);    -- 只有 r → 移到 k

    INSERT INTO public.pk_kicks (match_id, kick_order, side, player_id, scored) VALUES
      (m1, 1, 'our', r, true),
      (m1, 2, 'our', o, false);

    -- ---------- 案例 1：總管密碼錯誤 → 回傳 false，資料不變 ----------
    v_ok := public.merge_players(k, r, 'wrong-password');
    IF v_ok IS DISTINCT FROM false THEN
      RAISE EXCEPTION '案例1：密碼錯誤應回傳 false，實際 %', v_ok;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.players WHERE id = r) THEN
      RAISE EXCEPTION '案例1：密碼錯誤卻刪除了併入球員';
    END IF;

    -- ---------- 案例 2：同一位球員 → 丟出例外 ----------
    v_ok := NULL;
    BEGIN
      v_ok := public.merge_players(k, k, pw);
    EXCEPTION WHEN OTHERS THEN
      v_ok := false;
    END;
    IF v_ok IS DISTINCT FROM false THEN
      RAISE EXCEPTION '案例2：保留與併入是同一人時應丟出例外';
    END IF;

    -- ---------- 案例 3：正常合併 ----------
    v_ok := public.merge_players(k, r, pw);
    IF v_ok IS DISTINCT FROM true THEN
      RAISE EXCEPTION '案例3：合併應回傳 true，實際 %', v_ok;
    END IF;

    -- 3-1 併入球員已刪除，且沒有任何資料還指向它
    IF EXISTS (SELECT 1 FROM public.players WHERE id = r) THEN
      RAISE EXCEPTION '3-1：併入球員沒有被刪除';
    END IF;
    SELECT (SELECT count(*) FROM public.player_team_memberships WHERE player_id = r)
         + (SELECT count(*) FROM public.match_performances WHERE player_id = r)
         + (SELECT count(*) FROM public.tournament_attendances WHERE player_id = r)
         + (SELECT count(*) FROM public.pk_kicks WHERE player_id = r)
         + (SELECT count(*) FROM public.matches WHERE pk_goalkeeper_id = r)
      INTO v_int;
    IF v_int <> 0 THEN
      RAISE EXCEPTION '3-1：仍有 % 筆資料指向併入球員', v_int;
    END IF;

    -- 3-2 基本資料：背號由 r 補上，球衣名字保留 k 的
    SELECT * INTO rec FROM public.players WHERE id = k;
    IF rec.jersey_number IS DISTINCT FROM 9 OR rec.jersey_name IS DISTINCT FROM 'KEEP' THEN
      RAISE EXCEPTION '3-2：基本資料不符，背號 %、球衣名字 %', rec.jersey_number, rec.jersey_name;
    END IF;

    -- 3-3 所屬球隊
    SELECT status, active INTO rec FROM public.player_team_memberships WHERE player_id = k AND team_id = t1;
    IF rec.status IS DISTINCT FROM 'active' OR rec.active IS DISTINCT FROM true THEN
      RAISE EXCEPTION '3-3：球隊1 狀態應為 active，實際 %（active=%）', rec.status, rec.active;
    END IF;
    SELECT status INTO rec FROM public.player_team_memberships WHERE player_id = k AND team_id = t2;
    IF rec.status IS DISTINCT FROM 'not_joined' THEN
      RAISE EXCEPTION '3-3：球隊2 應移到保留球員且為 not_joined，實際 %', rec.status;
    END IF;
    SELECT count(*) INTO v_int FROM public.player_team_memberships WHERE player_id = k;
    IF v_int <> 2 THEN
      RAISE EXCEPTION '3-3：保留球員應有 2 筆所屬球隊，實際 %', v_int;
    END IF;

    -- 3-4 比賽表現
    SELECT * INTO rec FROM public.match_performances WHERE match_id = m1 AND player_id = k;
    IF (rec.attended AND rec.played AND rec.goals = 3 AND rec.assists = 1) IS NOT TRUE THEN
      RAISE EXCEPTION '3-4：比賽1 重疊應為 出席t 上場t 進球3 助攻1，實際 % % % %',
        rec.attended, rec.played, rec.goals, rec.assists;
    END IF;
    SELECT * INTO rec FROM public.match_performances WHERE match_id = m2 AND player_id = k;
    IF (rec.attended AND NOT rec.played AND rec.goals = 0 AND rec.assists = 2) IS NOT TRUE THEN
      RAISE EXCEPTION '3-4：比賽2 應移到保留球員（出席t 上場f 進球0 助攻2）';
    END IF;
    SELECT * INTO rec FROM public.match_performances WHERE match_id = m3 AND player_id = k;
    IF (NOT rec.attended AND NOT rec.played AND rec.goals = 0 AND rec.assists = 0) IS NOT TRUE THEN
      RAISE EXCEPTION '3-4：比賽3 保留球員原本的紀錄不應改變';
    END IF;
    SELECT count(*) INTO v_int FROM public.match_performances WHERE player_id = k;
    IF v_int <> 3 THEN
      RAISE EXCEPTION '3-4：保留球員應有 3 筆比賽表現，實際 %', v_int;
    END IF;
    SELECT * INTO rec FROM public.match_performances WHERE match_id = m1 AND player_id = o;
    IF (rec.goals = 4 AND rec.assists = 4) IS NOT TRUE THEN
      RAISE EXCEPTION '3-4：不相干球員的紀錄被改動了';
    END IF;

    -- 3-5 盃賽出席
    SELECT attended INTO v_ok FROM public.tournament_attendances WHERE tournament_id = tr1 AND player_id = k;
    IF v_ok IS DISTINCT FROM true THEN
      RAISE EXCEPTION '3-5：盃賽1 重疊應為出席，實際 %', v_ok;
    END IF;
    SELECT attended INTO v_ok FROM public.tournament_attendances WHERE tournament_id = tr2 AND player_id = k;
    IF v_ok IS DISTINCT FROM true THEN
      RAISE EXCEPTION '3-5：盃賽2 出席應移到保留球員';
    END IF;

    -- 3-6 PK 踢球者、PK 守門員
    IF NOT EXISTS (SELECT 1 FROM public.pk_kicks WHERE match_id = m1 AND kick_order = 1 AND player_id = k) THEN
      RAISE EXCEPTION '3-6：PK 踢球者應改為保留球員';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.pk_kicks WHERE match_id = m1 AND kick_order = 2 AND player_id = o) THEN
      RAISE EXCEPTION '3-6：不相干球員的 PK 紀錄被改動了';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.matches WHERE id = m1 AND pk_goalkeeper_id = k) THEN
      RAISE EXCEPTION '3-6：PK 守門員應改為保留球員';
    END IF;

    -- 全部通過：用例外讓子交易 rollback
    RAISE EXCEPTION '__ALL_PASSED__';

  EXCEPTION WHEN OTHERS THEN
    v_result := SQLERRM;  -- 到這裡時，子交易內的所有異動都已還原
  END;

  IF v_result IS DISTINCT FROM '__ALL_PASSED__' THEN
    RAISE EXCEPTION '測試失敗：%', v_result;
  END IF;
END $$;

SELECT 'merge_players：全部通過' AS result;
