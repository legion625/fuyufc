-- ============================================================
-- FUYU FC 資料庫結構（public schema，只有結構、不含資料）
-- 來源：default（mtsqlqpdzrlopkfddvvq）
-- 產生方式：deployment/db/export-schema.ps1（請勿手動修改，重新匯出即可）
-- 用途：在全新的 Supabase 專案 SQL Editor 執行，建立完整結構
-- ============================================================

BEGIN;

--
-- PostgreSQL database dump
--

-- Dumped from database version 17.12
-- Dumped by pg_dump version 17.5

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: pg_database_owner
--


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: pg_database_owner
--


--
-- Name: merge_players(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.merge_players(p_keep uuid, p_remove uuid, p_admin_password text) RETURNS boolean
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

--
-- Name: merge_tournaments(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.merge_tournaments(p_target uuid, p_source uuid, p_admin_password text) RETURNS boolean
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

--
-- Name: set_admin_password(text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.set_admin_password(p_old text, p_new text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'extensions'
    AS $$
BEGIN
IF NOT verify_admin_password(p_old) THEN
RETURN false;
END IF;
UPDATE app_config
SET value = encode(digest(p_new, 'sha256'), 'hex'), updated_at = now()
WHERE key = 'admin_password_hash';
RETURN true;
END;
$$;


ALTER FUNCTION public.set_admin_password(p_old text, p_new text) OWNER TO postgres;

--
-- Name: set_team_password(uuid, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.set_team_password(p_team uuid, p_password text, p_admin_password text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'extensions'
    AS $$
BEGIN
IF NOT verify_admin_password(p_admin_password) THEN
RETURN false;
END IF;
INSERT INTO team_passwords (team_id, password_hash, updated_at)
VALUES (p_team, encode(digest(p_password, 'sha256'), 'hex'), now())
ON CONFLICT (team_id) DO UPDATE SET
password_hash = EXCLUDED.password_hash,
updated_at = now();
RETURN true;
END;
$$;


ALTER FUNCTION public.set_team_password(p_team uuid, p_password text, p_admin_password text) OWNER TO postgres;

--
-- Name: set_tournament_frozen(uuid, boolean, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.set_tournament_frozen(p_tournament uuid, p_frozen boolean, p_admin_password text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'extensions'
    AS $$
BEGIN
IF NOT verify_admin_password(p_admin_password) THEN
RETURN false;
END IF;
UPDATE tournaments SET frozen = p_frozen WHERE id = p_tournament;
RETURN true;
END;
$$;


ALTER FUNCTION public.set_tournament_frozen(p_tournament uuid, p_frozen boolean, p_admin_password text) OWNER TO postgres;

--
-- Name: sync_match_snapshot_fn(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.sync_match_snapshot_fn() RETURNS trigger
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

--
-- Name: sync_membership_active_fn(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.sync_membership_active_fn() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
NEW.active := (NEW.status = 'active');
RETURN NEW;
END;
$$;


ALTER FUNCTION public.sync_membership_active_fn() OWNER TO postgres;

--
-- Name: verify_admin_password(text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.verify_admin_password(p_password text) RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public', 'extensions'
    AS $$
SELECT EXISTS (
SELECT 1 FROM app_config
WHERE key = 'admin_password_hash'
AND value = encode(digest(p_password, 'sha256'), 'hex')
);
$$;


ALTER FUNCTION public.verify_admin_password(p_password text) OWNER TO postgres;

--
-- Name: verify_team_password(uuid, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.verify_team_password(p_team uuid, p_password text) RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public', 'extensions'
    AS $$
SELECT EXISTS (
SELECT 1 FROM team_passwords
WHERE team_id = p_team
AND password_hash = encode(digest(p_password, 'sha256'), 'hex')
);
$$;


ALTER FUNCTION public.verify_team_password(p_team uuid, p_password text) OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: app_config; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.app_config (
    key text NOT NULL,
    value text NOT NULL,
    updated_at timestamp with time zone DEFAULT now()
);


ALTER TABLE public.app_config OWNER TO postgres;

--
-- Name: match_performances; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.match_performances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    match_id uuid NOT NULL,
    player_id uuid NOT NULL,
    attended boolean DEFAULT false NOT NULL,
    goals integer DEFAULT 0 NOT NULL,
    assists integer DEFAULT 0 NOT NULL,
    played boolean DEFAULT false NOT NULL
);


ALTER TABLE public.match_performances OWNER TO postgres;

--
-- Name: match_videos; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.match_videos (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    match_id uuid NOT NULL,
    url text NOT NULL,
    title text NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);


ALTER TABLE public.match_videos OWNER TO postgres;

--
-- Name: matches; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.matches (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    match_date date NOT NULL,
    tournament text NOT NULL,
    location text NOT NULL,
    opponent text NOT NULL,
    our_score integer DEFAULT 0 NOT NULL,
    opp_score integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    team_id uuid NOT NULL,
    tournament_id uuid,
    stage integer DEFAULT 0 NOT NULL,
    pk_our smallint,
    pk_opp smallint,
    notes text DEFAULT ''::text,
    kit text,
    weather text,
    pk_goalkeeper_id uuid,
    status text DEFAULT 'finished'::text NOT NULL,
    CONSTRAINT matches_status_check CHECK ((status = ANY (ARRAY['scheduled'::text, 'live'::text, 'finished'::text])))
);


ALTER TABLE public.matches OWNER TO postgres;

--
-- Name: pk_kicks; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.pk_kicks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    match_id uuid NOT NULL,
    kick_order smallint NOT NULL,
    side text NOT NULL,
    player_id uuid,
    scored boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT pk_kicks_side_check CHECK ((side = ANY (ARRAY['our'::text, 'opp'::text])))
);


ALTER TABLE public.pk_kicks OWNER TO postgres;

--
-- Name: player_team_memberships; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.player_team_memberships (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    player_id uuid NOT NULL,
    team_id uuid NOT NULL,
    active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    status text DEFAULT 'active'::text NOT NULL,
    CONSTRAINT player_team_memberships_status_check CHECK ((status = ANY (ARRAY['active'::text, 'inactive'::text, 'not_joined'::text])))
);


ALTER TABLE public.player_team_memberships OWNER TO postgres;

--
-- Name: players; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.players (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    jersey_number integer,
    created_at timestamp with time zone DEFAULT now(),
    jersey_name text
);


ALTER TABLE public.players OWNER TO postgres;

--
-- Name: team_passwords; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.team_passwords (
    team_id uuid NOT NULL,
    password_hash text NOT NULL,
    updated_at timestamp with time zone DEFAULT now()
);


ALTER TABLE public.team_passwords OWNER TO postgres;

--
-- Name: teams; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.teams (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    slug text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    home_kit_color text DEFAULT '#1e40af'::text NOT NULL,
    away_kit_color text DEFAULT '#ffffff'::text NOT NULL
);


ALTER TABLE public.teams OWNER TO postgres;

--
-- Name: tournament_attendances; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.tournament_attendances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tournament_id uuid NOT NULL,
    player_id uuid NOT NULL,
    attended boolean DEFAULT true NOT NULL
);


ALTER TABLE public.tournament_attendances OWNER TO postgres;

--
-- Name: tournaments; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.tournaments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    team_id uuid NOT NULL,
    start_date date,
    end_date date,
    location text,
    final_rank integer,
    created_at timestamp with time zone DEFAULT now(),
    frozen boolean DEFAULT false NOT NULL,
    type text DEFAULT 'cup'::text NOT NULL
);


ALTER TABLE public.tournaments OWNER TO postgres;

--
-- Name: app_config app_config_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.app_config
    ADD CONSTRAINT app_config_pkey PRIMARY KEY (key);


--
-- Name: match_performances match_performances_match_id_player_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.match_performances
    ADD CONSTRAINT match_performances_match_id_player_id_key UNIQUE (match_id, player_id);


--
-- Name: match_performances match_performances_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.match_performances
    ADD CONSTRAINT match_performances_pkey PRIMARY KEY (id);


--
-- Name: match_videos match_videos_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.match_videos
    ADD CONSTRAINT match_videos_pkey PRIMARY KEY (id);


--
-- Name: matches matches_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_pkey PRIMARY KEY (id);


--
-- Name: pk_kicks pk_kicks_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.pk_kicks
    ADD CONSTRAINT pk_kicks_pkey PRIMARY KEY (id);


--
-- Name: player_team_memberships player_team_memberships_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.player_team_memberships
    ADD CONSTRAINT player_team_memberships_pkey PRIMARY KEY (id);


--
-- Name: player_team_memberships player_team_memberships_player_id_team_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.player_team_memberships
    ADD CONSTRAINT player_team_memberships_player_id_team_id_key UNIQUE (player_id, team_id);


--
-- Name: players players_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.players
    ADD CONSTRAINT players_pkey PRIMARY KEY (id);


--
-- Name: team_passwords team_passwords_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.team_passwords
    ADD CONSTRAINT team_passwords_pkey PRIMARY KEY (team_id);


--
-- Name: teams teams_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.teams
    ADD CONSTRAINT teams_pkey PRIMARY KEY (id);


--
-- Name: teams teams_slug_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.teams
    ADD CONSTRAINT teams_slug_key UNIQUE (slug);


--
-- Name: tournament_attendances tournament_attendances_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tournament_attendances
    ADD CONSTRAINT tournament_attendances_pkey PRIMARY KEY (id);


--
-- Name: tournament_attendances tournament_attendances_tournament_id_player_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tournament_attendances
    ADD CONSTRAINT tournament_attendances_tournament_id_player_id_key UNIQUE (tournament_id, player_id);


--
-- Name: tournaments tournaments_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tournaments
    ADD CONSTRAINT tournaments_pkey PRIMARY KEY (id);


--
-- Name: idx_matches_date; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_matches_date ON public.matches USING btree (match_date DESC);


--
-- Name: idx_matches_opponent; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_matches_opponent ON public.matches USING btree (opponent);


--
-- Name: idx_matches_team; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_matches_team ON public.matches USING btree (team_id);


--
-- Name: idx_matches_tournament; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_matches_tournament ON public.matches USING btree (tournament_id);


--
-- Name: idx_memberships_player; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_memberships_player ON public.player_team_memberships USING btree (player_id);


--
-- Name: idx_memberships_status; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_memberships_status ON public.player_team_memberships USING btree (status);


--
-- Name: idx_memberships_team; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_memberships_team ON public.player_team_memberships USING btree (team_id);


--
-- Name: idx_performances_match; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_performances_match ON public.match_performances USING btree (match_id);


--
-- Name: idx_performances_player; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_performances_player ON public.match_performances USING btree (player_id);


--
-- Name: idx_t_att_player; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_t_att_player ON public.tournament_attendances USING btree (player_id);


--
-- Name: idx_t_att_tournament; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_t_att_tournament ON public.tournament_attendances USING btree (tournament_id);


--
-- Name: idx_tournaments_team; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_tournaments_team ON public.tournaments USING btree (team_id);


--
-- Name: match_videos_match_id_idx; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX match_videos_match_id_idx ON public.match_videos USING btree (match_id);


--
-- Name: pk_kicks_match_id_idx; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX pk_kicks_match_id_idx ON public.pk_kicks USING btree (match_id);


--
-- Name: tournaments sync_match_snapshot; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER sync_match_snapshot AFTER UPDATE OF name, location ON public.tournaments FOR EACH ROW EXECUTE FUNCTION public.sync_match_snapshot_fn();


--
-- Name: player_team_memberships sync_membership_active; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER sync_membership_active BEFORE INSERT OR UPDATE OF status ON public.player_team_memberships FOR EACH ROW EXECUTE FUNCTION public.sync_membership_active_fn();


--
-- Name: match_performances match_performances_match_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.match_performances
    ADD CONSTRAINT match_performances_match_id_fkey FOREIGN KEY (match_id) REFERENCES public.matches(id) ON DELETE CASCADE;


--
-- Name: match_performances match_performances_player_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.match_performances
    ADD CONSTRAINT match_performances_player_id_fkey FOREIGN KEY (player_id) REFERENCES public.players(id) ON DELETE CASCADE;


--
-- Name: match_videos match_videos_match_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.match_videos
    ADD CONSTRAINT match_videos_match_id_fkey FOREIGN KEY (match_id) REFERENCES public.matches(id) ON DELETE CASCADE;


--
-- Name: matches matches_pk_goalkeeper_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_pk_goalkeeper_id_fkey FOREIGN KEY (pk_goalkeeper_id) REFERENCES public.players(id) ON DELETE SET NULL;


--
-- Name: matches matches_team_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.teams(id);


--
-- Name: matches matches_tournament_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.matches
    ADD CONSTRAINT matches_tournament_id_fkey FOREIGN KEY (tournament_id) REFERENCES public.tournaments(id) ON DELETE SET NULL;


--
-- Name: pk_kicks pk_kicks_match_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.pk_kicks
    ADD CONSTRAINT pk_kicks_match_id_fkey FOREIGN KEY (match_id) REFERENCES public.matches(id) ON DELETE CASCADE;


--
-- Name: pk_kicks pk_kicks_player_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.pk_kicks
    ADD CONSTRAINT pk_kicks_player_id_fkey FOREIGN KEY (player_id) REFERENCES public.players(id) ON DELETE SET NULL;


--
-- Name: player_team_memberships player_team_memberships_player_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.player_team_memberships
    ADD CONSTRAINT player_team_memberships_player_id_fkey FOREIGN KEY (player_id) REFERENCES public.players(id) ON DELETE CASCADE;


--
-- Name: player_team_memberships player_team_memberships_team_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.player_team_memberships
    ADD CONSTRAINT player_team_memberships_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.teams(id) ON DELETE CASCADE;


--
-- Name: team_passwords team_passwords_team_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.team_passwords
    ADD CONSTRAINT team_passwords_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.teams(id) ON DELETE CASCADE;


--
-- Name: tournament_attendances tournament_attendances_player_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tournament_attendances
    ADD CONSTRAINT tournament_attendances_player_id_fkey FOREIGN KEY (player_id) REFERENCES public.players(id) ON DELETE CASCADE;


--
-- Name: tournament_attendances tournament_attendances_tournament_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tournament_attendances
    ADD CONSTRAINT tournament_attendances_tournament_id_fkey FOREIGN KEY (tournament_id) REFERENCES public.tournaments(id) ON DELETE CASCADE;


--
-- Name: tournaments tournaments_team_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tournaments
    ADD CONSTRAINT tournaments_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.teams(id) ON DELETE CASCADE;


--
-- Name: player_team_memberships anon_delete_memberships; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_delete_memberships ON public.player_team_memberships FOR DELETE TO authenticated, anon USING (true);


--
-- Name: match_videos anon_insert_match_videos; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_insert_match_videos ON public.match_videos FOR INSERT TO authenticated, anon WITH CHECK ((NOT (EXISTS ( SELECT 1
   FROM (public.matches m
     JOIN public.tournaments t ON ((t.id = m.tournament_id)))
  WHERE ((m.id = match_videos.match_id) AND t.frozen)))));


--
-- Name: matches anon_insert_matches; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_insert_matches ON public.matches FOR INSERT TO authenticated, anon WITH CHECK (((tournament_id IS NULL) OR (NOT (EXISTS ( SELECT 1
   FROM public.tournaments t
  WHERE ((t.id = matches.tournament_id) AND t.frozen))))));


--
-- Name: player_team_memberships anon_insert_memberships; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_insert_memberships ON public.player_team_memberships FOR INSERT TO authenticated, anon WITH CHECK (true);


--
-- Name: match_performances anon_insert_performances; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_insert_performances ON public.match_performances FOR INSERT TO authenticated, anon WITH CHECK ((NOT (EXISTS ( SELECT 1
   FROM (public.matches m
     JOIN public.tournaments t ON ((t.id = m.tournament_id)))
  WHERE ((m.id = match_performances.match_id) AND t.frozen)))));


--
-- Name: pk_kicks anon_insert_pk_kicks; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_insert_pk_kicks ON public.pk_kicks FOR INSERT TO authenticated, anon WITH CHECK ((NOT (EXISTS ( SELECT 1
   FROM (public.matches m
     JOIN public.tournaments t ON ((t.id = m.tournament_id)))
  WHERE ((m.id = pk_kicks.match_id) AND t.frozen)))));


--
-- Name: players anon_insert_players; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_insert_players ON public.players FOR INSERT TO authenticated, anon WITH CHECK (true);


--
-- Name: tournament_attendances anon_insert_t_att; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_insert_t_att ON public.tournament_attendances FOR INSERT TO authenticated, anon WITH CHECK ((NOT (EXISTS ( SELECT 1
   FROM public.tournaments t
  WHERE ((t.id = tournament_attendances.tournament_id) AND t.frozen)))));


--
-- Name: teams anon_insert_teams; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_insert_teams ON public.teams FOR INSERT TO authenticated, anon WITH CHECK (true);


--
-- Name: tournaments anon_insert_tournaments; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_insert_tournaments ON public.tournaments FOR INSERT TO authenticated, anon WITH CHECK ((frozen IS NOT TRUE));


--
-- Name: match_videos anon_select_match_videos; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_select_match_videos ON public.match_videos FOR SELECT TO authenticated, anon USING (true);


--
-- Name: matches anon_select_matches; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_select_matches ON public.matches FOR SELECT TO authenticated, anon USING (true);


--
-- Name: player_team_memberships anon_select_memberships; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_select_memberships ON public.player_team_memberships FOR SELECT TO authenticated, anon USING (true);


--
-- Name: match_performances anon_select_performances; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_select_performances ON public.match_performances FOR SELECT TO authenticated, anon USING (true);


--
-- Name: pk_kicks anon_select_pk_kicks; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_select_pk_kicks ON public.pk_kicks FOR SELECT TO authenticated, anon USING (true);


--
-- Name: players anon_select_players; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_select_players ON public.players FOR SELECT TO authenticated, anon USING (true);


--
-- Name: tournament_attendances anon_select_t_att; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_select_t_att ON public.tournament_attendances FOR SELECT TO authenticated, anon USING (true);


--
-- Name: teams anon_select_teams; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_select_teams ON public.teams FOR SELECT TO authenticated, anon USING (true);


--
-- Name: tournaments anon_select_tournaments; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_select_tournaments ON public.tournaments FOR SELECT TO authenticated, anon USING (true);


--
-- Name: player_team_memberships anon_update_memberships; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_update_memberships ON public.player_team_memberships FOR UPDATE TO authenticated, anon USING (true) WITH CHECK (true);


--
-- Name: players anon_update_players; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_update_players ON public.players FOR UPDATE TO authenticated, anon USING (true) WITH CHECK (true);


--
-- Name: tournament_attendances anon_update_t_att; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_update_t_att ON public.tournament_attendances FOR UPDATE TO authenticated, anon USING ((NOT (EXISTS ( SELECT 1
   FROM public.tournaments t
  WHERE ((t.id = tournament_attendances.tournament_id) AND t.frozen))))) WITH CHECK (((attended = true) AND (NOT (EXISTS ( SELECT 1
   FROM public.tournaments t
  WHERE ((t.id = tournament_attendances.tournament_id) AND t.frozen))))));


--
-- Name: teams anon_update_teams; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY anon_update_teams ON public.teams FOR UPDATE TO authenticated, anon USING (true) WITH CHECK (true);


--
-- Name: app_config; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.app_config ENABLE ROW LEVEL SECURITY;

--
-- Name: match_performances; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.match_performances ENABLE ROW LEVEL SECURITY;

--
-- Name: match_videos; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.match_videos ENABLE ROW LEVEL SECURITY;

--
-- Name: matches; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.matches ENABLE ROW LEVEL SECURITY;

--
-- Name: pk_kicks; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.pk_kicks ENABLE ROW LEVEL SECURITY;

--
-- Name: player_team_memberships; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.player_team_memberships ENABLE ROW LEVEL SECURITY;

--
-- Name: players; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.players ENABLE ROW LEVEL SECURITY;

--
-- Name: team_passwords; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.team_passwords ENABLE ROW LEVEL SECURITY;

--
-- Name: teams; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.teams ENABLE ROW LEVEL SECURITY;

--
-- Name: tournament_attendances; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.tournament_attendances ENABLE ROW LEVEL SECURITY;

--
-- Name: tournaments; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.tournaments ENABLE ROW LEVEL SECURITY;

--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: pg_database_owner
--

GRANT USAGE ON SCHEMA public TO postgres;
GRANT USAGE ON SCHEMA public TO anon;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE ON SCHEMA public TO service_role;


--
-- Name: FUNCTION merge_players(p_keep uuid, p_remove uuid, p_admin_password text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.merge_players(p_keep uuid, p_remove uuid, p_admin_password text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.merge_players(p_keep uuid, p_remove uuid, p_admin_password text) TO service_role;


--
-- Name: FUNCTION merge_tournaments(p_target uuid, p_source uuid, p_admin_password text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.merge_tournaments(p_target uuid, p_source uuid, p_admin_password text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.merge_tournaments(p_target uuid, p_source uuid, p_admin_password text) TO service_role;


--
-- Name: FUNCTION set_admin_password(p_old text, p_new text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.set_admin_password(p_old text, p_new text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.set_admin_password(p_old text, p_new text) TO service_role;


--
-- Name: FUNCTION set_team_password(p_team uuid, p_password text, p_admin_password text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.set_team_password(p_team uuid, p_password text, p_admin_password text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.set_team_password(p_team uuid, p_password text, p_admin_password text) TO service_role;


--
-- Name: FUNCTION set_tournament_frozen(p_tournament uuid, p_frozen boolean, p_admin_password text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.set_tournament_frozen(p_tournament uuid, p_frozen boolean, p_admin_password text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.set_tournament_frozen(p_tournament uuid, p_frozen boolean, p_admin_password text) TO service_role;


--
-- Name: FUNCTION sync_match_snapshot_fn(); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.sync_match_snapshot_fn() TO anon;
GRANT ALL ON FUNCTION public.sync_match_snapshot_fn() TO authenticated;
GRANT ALL ON FUNCTION public.sync_match_snapshot_fn() TO service_role;


--
-- Name: FUNCTION sync_membership_active_fn(); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.sync_membership_active_fn() TO anon;
GRANT ALL ON FUNCTION public.sync_membership_active_fn() TO authenticated;
GRANT ALL ON FUNCTION public.sync_membership_active_fn() TO service_role;


--
-- Name: FUNCTION verify_admin_password(p_password text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.verify_admin_password(p_password text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.verify_admin_password(p_password text) TO service_role;


--
-- Name: FUNCTION verify_team_password(p_team uuid, p_password text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.verify_team_password(p_team uuid, p_password text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.verify_team_password(p_team uuid, p_password text) TO service_role;


--
-- Name: TABLE app_config; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.app_config TO anon;
GRANT ALL ON TABLE public.app_config TO authenticated;
GRANT ALL ON TABLE public.app_config TO service_role;


--
-- Name: TABLE match_performances; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.match_performances TO anon;
GRANT ALL ON TABLE public.match_performances TO authenticated;
GRANT ALL ON TABLE public.match_performances TO service_role;


--
-- Name: TABLE match_videos; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.match_videos TO anon;
GRANT ALL ON TABLE public.match_videos TO authenticated;
GRANT ALL ON TABLE public.match_videos TO service_role;


--
-- Name: TABLE matches; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.matches TO anon;
GRANT ALL ON TABLE public.matches TO authenticated;
GRANT ALL ON TABLE public.matches TO service_role;


--
-- Name: TABLE pk_kicks; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.pk_kicks TO anon;
GRANT ALL ON TABLE public.pk_kicks TO authenticated;
GRANT ALL ON TABLE public.pk_kicks TO service_role;


--
-- Name: TABLE player_team_memberships; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.player_team_memberships TO anon;
GRANT ALL ON TABLE public.player_team_memberships TO authenticated;
GRANT ALL ON TABLE public.player_team_memberships TO service_role;


--
-- Name: TABLE players; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.players TO anon;
GRANT ALL ON TABLE public.players TO authenticated;
GRANT ALL ON TABLE public.players TO service_role;


--
-- Name: TABLE team_passwords; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.team_passwords TO anon;
GRANT ALL ON TABLE public.team_passwords TO authenticated;
GRANT ALL ON TABLE public.team_passwords TO service_role;


--
-- Name: TABLE teams; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.teams TO anon;
GRANT ALL ON TABLE public.teams TO authenticated;
GRANT ALL ON TABLE public.teams TO service_role;


--
-- Name: TABLE tournament_attendances; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.tournament_attendances TO anon;
GRANT ALL ON TABLE public.tournament_attendances TO authenticated;
GRANT ALL ON TABLE public.tournament_attendances TO service_role;


--
-- Name: TABLE tournaments; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.tournaments TO anon;
GRANT ALL ON TABLE public.tournaments TO authenticated;
GRANT ALL ON TABLE public.tournaments TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: supabase_admin
--


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: supabase_admin
--


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: supabase_admin
--


--
-- PostgreSQL database dump complete
--


COMMIT;
