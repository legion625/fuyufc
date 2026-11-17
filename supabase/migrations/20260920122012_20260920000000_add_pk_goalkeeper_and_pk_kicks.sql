/*
# PK 大戰詳細記錄

1. Modified Tables
- `matches`
  - Added `pk_goalkeeper_id` (uuid, nullable, FK → players) — the player who was goalkeeper during our PK shootout. Nullable because most matches have no PK, and PK goalkeeper is optional even when there is one.

2. New Tables
- `pk_kicks`
  - `id` (uuid, primary key)
  - `match_id` (uuid, FK → matches ON DELETE CASCADE) — which match this kick belongs to
  - `kick_order` (smallint, not null) — 1-based round number (e.g. 1 = first kick of the shootout)
  - `side` (text, not null, CHECK 'our'|'opp') — whose kick: 'our' for our team, 'opp' for opponent
  - `player_id` (uuid, nullable, FK → players ON DELETE SET NULL) — the kicker; only set for 'our' side kicks
  - `scored` (boolean, not null, default false) — whether the kick was scored
  - `created_at` (timestamptz)

3. Security
- RLS enabled on `pk_kicks`.
- All four CRUD policies grant access to anon + authenticated roles (no sign-in required, consistent with the rest of the app).
- `pk_goalkeeper_id` on matches inherits existing match policies.

4. Notes
- Data is optional: old matches keep pk_our/pk_opp totals unchanged; pk_kicks rows are only created when the user enters detailed round-by-round data.
- ON DELETE CASCADE on match_id ensures pk_kicks are automatically removed when a match is deleted.
*/

-- Add goalkeeper column to matches
ALTER TABLE matches
  ADD COLUMN IF NOT EXISTS pk_goalkeeper_id uuid REFERENCES players(id) ON DELETE SET NULL;

-- Create pk_kicks table
CREATE TABLE IF NOT EXISTS pk_kicks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id uuid NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
  kick_order smallint NOT NULL,
  side text NOT NULL CHECK (side IN ('our', 'opp')),
  player_id uuid REFERENCES players(id) ON DELETE SET NULL,
  scored boolean NOT NULL DEFAULT false,
  created_at timestamptz DEFAULT now()
);

CREATE INDEX IF NOT EXISTS pk_kicks_match_id_idx ON pk_kicks (match_id);

ALTER TABLE pk_kicks ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_select_pk_kicks" ON pk_kicks;
CREATE POLICY "anon_select_pk_kicks" ON pk_kicks FOR SELECT
  TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "anon_insert_pk_kicks" ON pk_kicks;
CREATE POLICY "anon_insert_pk_kicks" ON pk_kicks FOR INSERT
  TO anon, authenticated WITH CHECK (true);

DROP POLICY IF EXISTS "anon_update_pk_kicks" ON pk_kicks;
CREATE POLICY "anon_update_pk_kicks" ON pk_kicks FOR UPDATE
  TO anon, authenticated USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "anon_delete_pk_kicks" ON pk_kicks;
CREATE POLICY "anon_delete_pk_kicks" ON pk_kicks FOR DELETE
  TO anon, authenticated USING (true);
