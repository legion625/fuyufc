-- ============================================================
-- 測試：merge_tournaments（合併賽事）
--
-- 執行方式：Supabase 後台 → fuyufc-dev → SQL Editor，整份貼上執行
--   全部通過：結果顯示「merge_tournaments：全部通過」
--   有失敗：顯示紅色錯誤「測試失敗：…」，說明哪一項不符合預期
--
-- 不會留下任何資料（寫法同 merge_players.test.sql）：
--   全部在 DO 區塊的子交易內執行，結尾一定丟出例外 rollback。
-- 雖然會全部還原，仍請只在 fuyufc-dev 執行。
-- ============================================================

DO $$
DECLARE
  t1 uuid := gen_random_uuid();     -- 球隊 1
  t2 uuid := gen_random_uuid();     -- 球隊 2
  tgt uuid := gen_random_uuid();    -- 目標賽事（球隊 1）
  src uuid := gen_random_uuid();    -- 併入賽事（球隊 1）
  oth uuid := gen_random_uuid();    -- 其他賽事（球隊 2），用來測不同球隊
  frz uuid := gen_random_uuid();    -- 已鎖定賽事（球隊 1）
  m1 uuid := gen_random_uuid();     -- 目標賽事原有的比賽
  m2 uuid := gen_random_uuid();     -- 併入賽事的比賽
  m3 uuid := gen_random_uuid();     -- 併入賽事的比賽
  m4 uuid := gen_random_uuid();     -- 其他賽事的比賽（不可變動）
  m5 uuid := gen_random_uuid();     -- 併入賽事的比賽，但有自己的地點（地點不可被覆蓋）
  p1 uuid := gen_random_uuid();     -- 兩邊都有出席紀錄
  p2 uuid := gen_random_uuid();     -- 只有併入賽事有
  p3 uuid := gen_random_uuid();     -- 只有目標賽事有
  pw text := '__merge_tournaments_test__';
  v_result text;
  v_ok boolean;
  v_int int;
  rec record;
BEGIN
  BEGIN  -- 子交易：結尾一定 rollback

    -- ---------- 準備情境 ----------
    INSERT INTO public.app_config (key, value)
    VALUES ('admin_password_hash', encode(extensions.digest(pw, 'sha256'), 'hex'))
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;

    INSERT INTO public.teams (id, name, slug) VALUES
      (t1, '測試合併賽事隊1', 'merge-t-test-' || t1),
      (t2, '測試合併賽事隊2', 'merge-t-test-' || t2);

    INSERT INTO public.tournaments (id, name, team_id, start_date, end_date, location, final_rank, frozen) VALUES
      (tgt, '目標盃', t1, '2026-03-02', '2026-03-03', '目標場', 2,    false),
      (src, '併入盃', t1, '2026-03-01', '2026-03-05', '併入場', 1,    false),
      (oth, '他隊盃', t2, '2026-03-01', NULL,          NULL,     NULL, false),
      (frz, '鎖定盃', t1, NULL,          NULL,          NULL,     NULL, true);

    INSERT INTO public.matches (id, match_date, tournament, location, opponent, team_id, tournament_id) VALUES
      (m1, '2026-03-02', '目標盃', '目標場', '對手A', t1, tgt),
      (m2, '2026-03-01', '併入盃', '併入場', '對手B', t1, src),
      (m3, '2026-03-05', '併入盃', '併入場', '對手C', t1, src),
      (m4, '2026-03-01', '他隊盃', '',       '對手D', t2, oth),
      (m5, '2026-03-04', '併入盃', '自訂場', '對手E', t1, src);

    INSERT INTO public.players (id, name) VALUES
      (p1, '測試出席1'), (p2, '測試出席2'), (p3, '測試出席3');

    INSERT INTO public.tournament_attendances (tournament_id, player_id, attended) VALUES
      (tgt, p1, false),
      (src, p1, true),    -- 重疊 → 目標賽事 p1 出席 true
      (src, p2, true),    -- 只有併入 → 移到目標
      (tgt, p3, false);   -- 只有目標 → 不變

    -- ---------- 案例 1：總管密碼錯誤 → 回傳 false，資料不變 ----------
    v_ok := public.merge_tournaments(tgt, src, 'wrong-password');
    IF v_ok IS DISTINCT FROM false THEN
      RAISE EXCEPTION '案例1：密碼錯誤應回傳 false，實際 %', v_ok;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.tournaments WHERE id = src) THEN
      RAISE EXCEPTION '案例1：密碼錯誤卻刪除了併入賽事';
    END IF;

    -- ---------- 案例 2：同一個賽事 → 例外 ----------
    v_ok := NULL;
    BEGIN
      v_ok := public.merge_tournaments(tgt, tgt, pw);
    EXCEPTION WHEN OTHERS THEN
      v_ok := false;
    END;
    IF v_ok IS DISTINCT FROM false THEN
      RAISE EXCEPTION '案例2：同一個賽事應丟出例外';
    END IF;

    -- ---------- 案例 3：不同球隊 → 例外，資料不變 ----------
    v_ok := NULL;
    BEGIN
      v_ok := public.merge_tournaments(tgt, oth, pw);
    EXCEPTION WHEN OTHERS THEN
      v_ok := false;
    END;
    IF v_ok IS DISTINCT FROM false THEN
      RAISE EXCEPTION '案例3：不同球隊應丟出例外';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.matches WHERE id = m4 AND tournament_id = oth) THEN
      RAISE EXCEPTION '案例3：不同球隊被拒絕，但比賽卻被移動了';
    END IF;

    -- ---------- 案例 4：任一邊已鎖定 → 例外（目標鎖定、併入鎖定都要擋） ----------
    v_ok := NULL;
    BEGIN
      v_ok := public.merge_tournaments(frz, src, pw);
    EXCEPTION WHEN OTHERS THEN
      v_ok := false;
    END;
    IF v_ok IS DISTINCT FROM false THEN
      RAISE EXCEPTION '案例4：目標賽事已鎖定應丟出例外';
    END IF;
    v_ok := NULL;
    BEGIN
      v_ok := public.merge_tournaments(tgt, frz, pw);
    EXCEPTION WHEN OTHERS THEN
      v_ok := false;
    END;
    IF v_ok IS DISTINCT FROM false THEN
      RAISE EXCEPTION '案例4：併入賽事已鎖定應丟出例外';
    END IF;

    -- ---------- 案例 5：正常合併 ----------
    v_ok := public.merge_tournaments(tgt, src, pw);
    IF v_ok IS DISTINCT FROM true THEN
      RAISE EXCEPTION '案例5：合併應回傳 true，實際 %', v_ok;
    END IF;

    -- 5-1 併入賽事已刪除，沒有資料還指向它
    IF EXISTS (SELECT 1 FROM public.tournaments WHERE id = src) THEN
      RAISE EXCEPTION '5-1：併入賽事沒有被刪除';
    END IF;
    SELECT (SELECT count(*) FROM public.matches WHERE tournament_id = src)
         + (SELECT count(*) FROM public.tournament_attendances WHERE tournament_id = src)
      INTO v_int;
    IF v_int <> 0 THEN
      RAISE EXCEPTION '5-1：仍有 % 筆資料指向併入賽事', v_int;
    END IF;

    -- 5-2 比賽：全部歸到目標賽事，名稱改成目標賽事名稱；
    --     沿用併入賽事地點的改成目標賽事地點，有自己地點的保留
    SELECT count(*) INTO v_int FROM public.matches
    WHERE tournament_id = tgt AND tournament = '目標盃' AND location = '目標場';
    IF v_int <> 3 THEN
      RAISE EXCEPTION '5-2：目標賽事應有 3 場比賽且名稱、地點已更新，實際 % 場', v_int;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.matches
                   WHERE id = m5 AND tournament_id = tgt AND tournament = '目標盃' AND location = '自訂場') THEN
      RAISE EXCEPTION '5-2：有自己地點的比賽，地點不應被覆蓋';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.matches
                   WHERE id = m4 AND tournament_id = oth AND tournament = '他隊盃') THEN
      RAISE EXCEPTION '5-2：其他賽事的比賽被改動了';
    END IF;

    -- 5-3 出席
    SELECT attended INTO v_ok FROM public.tournament_attendances WHERE tournament_id = tgt AND player_id = p1;
    IF v_ok IS DISTINCT FROM true THEN
      RAISE EXCEPTION '5-3：重疊的出席應為 true，實際 %', v_ok;
    END IF;
    SELECT attended INTO v_ok FROM public.tournament_attendances WHERE tournament_id = tgt AND player_id = p2;
    IF v_ok IS DISTINCT FROM true THEN
      RAISE EXCEPTION '5-3：併入賽事的出席應移到目標賽事';
    END IF;
    SELECT attended INTO v_ok FROM public.tournament_attendances WHERE tournament_id = tgt AND player_id = p3;
    IF v_ok IS DISTINCT FROM false THEN
      RAISE EXCEPTION '5-3：目標賽事原有的出席不應改變';
    END IF;
    SELECT count(*) INTO v_int FROM public.tournament_attendances WHERE tournament_id = tgt;
    IF v_int <> 3 THEN
      RAISE EXCEPTION '5-3：目標賽事應有 3 筆出席，實際 %', v_int;
    END IF;

    -- 5-4 目標賽事：日期擴大，其他欄位不變
    SELECT * INTO rec FROM public.tournaments WHERE id = tgt;
    IF (rec.start_date = '2026-03-01' AND rec.end_date = '2026-03-05') IS NOT TRUE THEN
      RAISE EXCEPTION '5-4：日期應為 2026-03-01 – 2026-03-05，實際 % – %', rec.start_date, rec.end_date;
    END IF;
    IF (rec.name = '目標盃' AND rec.location = '目標場' AND rec.final_rank = 2) IS NOT TRUE THEN
      RAISE EXCEPTION '5-4：名稱、地點、名次應維持目標賽事的值，實際 %、%、%', rec.name, rec.location, rec.final_rank;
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

SELECT 'merge_tournaments：全部通過' AS result;
