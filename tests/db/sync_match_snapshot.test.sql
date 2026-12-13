-- ============================================================
-- 測試：trigger sync_match_snapshot（修改賽事時同步比賽的名稱、地點）
--
-- 執行方式：Supabase 後台 → fuyufc-dev → SQL Editor，整份貼上執行
--   全部通過：結果顯示「sync_match_snapshot：全部通過」
--   有失敗：顯示紅色錯誤「測試失敗：…」
--
-- 不會留下任何資料（寫法同 merge_players.test.sql）。
-- 雖然會全部還原，仍請只在 fuyufc-dev 執行。
-- ============================================================

DO $$
DECLARE
  t1 uuid := gen_random_uuid();     -- 球隊
  tr uuid := gen_random_uuid();     -- 被修改的賽事
  tr2 uuid := gen_random_uuid();    -- 其他賽事（不可受影響）
  m1 uuid := gen_random_uuid();     -- 沿用賽事地點的比賽
  m2 uuid := gen_random_uuid();     -- 有自己地點的比賽
  m3 uuid := gen_random_uuid();     -- 其他賽事的比賽
  v_result text;
  rec record;
BEGIN
  BEGIN  -- 子交易：結尾一定 rollback

    -- ---------- 準備情境 ----------
    INSERT INTO public.teams (id, name, slug) VALUES
      (t1, '測試同步隊', 'sync-test-' || t1);

    INSERT INTO public.tournaments (id, name, team_id, location) VALUES
      (tr,  '舊名稱', t1, '舊地點'),
      (tr2, '他盃',   t1, '舊地點');   -- 同樣的地點，但不是被修改的賽事

    INSERT INTO public.matches (id, match_date, tournament, location, opponent, team_id, tournament_id) VALUES
      (m1, '2026-04-01', '舊名稱', '舊地點', '對手A', t1, tr),
      (m2, '2026-04-02', '舊名稱', 'B 場地', '對手B', t1, tr),
      (m3, '2026-04-03', '他盃',   '舊地點', '對手C', t1, tr2);

    -- ---------- 案例 1：只改名稱 → 所有比賽名稱同步，地點不動 ----------
    UPDATE public.tournaments SET name = '新名稱' WHERE id = tr;

    SELECT tournament, location INTO rec FROM public.matches WHERE id = m1;
    IF (rec.tournament = '新名稱' AND rec.location = '舊地點') IS NOT TRUE THEN
      RAISE EXCEPTION '案例1：比賽1 應為 新名稱／舊地點，實際 %／%', rec.tournament, rec.location;
    END IF;
    SELECT tournament, location INTO rec FROM public.matches WHERE id = m2;
    IF (rec.tournament = '新名稱' AND rec.location = 'B 場地') IS NOT TRUE THEN
      RAISE EXCEPTION '案例1：比賽2 應為 新名稱／B 場地，實際 %／%', rec.tournament, rec.location;
    END IF;

    -- ---------- 案例 2：改地點 → 只同步沿用賽事地點的比賽 ----------
    UPDATE public.tournaments SET location = '新地點' WHERE id = tr;

    SELECT location INTO rec FROM public.matches WHERE id = m1;
    IF rec.location IS DISTINCT FROM '新地點' THEN
      RAISE EXCEPTION '案例2：沿用賽事地點的比賽應改為新地點，實際 %', rec.location;
    END IF;
    SELECT location INTO rec FROM public.matches WHERE id = m2;
    IF rec.location IS DISTINCT FROM 'B 場地' THEN
      RAISE EXCEPTION '案例2：有自己地點的比賽不應被改動，實際 %', rec.location;
    END IF;

    -- ---------- 案例 3：地點清空 → 沿用的比賽地點變成空字串（欄位不可為 NULL） ----------
    UPDATE public.tournaments SET location = NULL WHERE id = tr;

    SELECT location INTO rec FROM public.matches WHERE id = m1;
    IF rec.location IS DISTINCT FROM '' THEN
      RAISE EXCEPTION '案例3：賽事地點清空後，沿用的比賽地點應為空字串，實際 %', rec.location;
    END IF;

    -- ---------- 案例 4：從空白改成有地點 → 地點空白的比賽跟著更新 ----------
    UPDATE public.tournaments SET location = '再次設定' WHERE id = tr;

    SELECT location INTO rec FROM public.matches WHERE id = m1;
    IF rec.location IS DISTINCT FROM '再次設定' THEN
      RAISE EXCEPTION '案例4：地點空白的比賽應跟著更新，實際 %', rec.location;
    END IF;

    -- ---------- 案例 5：其他賽事完全不受影響 ----------
    SELECT tournament, location INTO rec FROM public.matches WHERE id = m3;
    IF (rec.tournament = '他盃' AND rec.location = '舊地點') IS NOT TRUE THEN
      RAISE EXCEPTION '案例5：其他賽事的比賽被改動了：%／%', rec.tournament, rec.location;
    END IF;

    -- 全部通過：用例外讓子交易 rollback
    RAISE EXCEPTION '__ALL_PASSED__';

  EXCEPTION WHEN OTHERS THEN
    v_result := SQLERRM;
  END;

  IF v_result IS DISTINCT FROM '__ALL_PASSED__' THEN
    RAISE EXCEPTION '測試失敗：%', v_result;
  END IF;
END $$;

SELECT 'sync_match_snapshot：全部通過' AS result;
