/*
# 比賽影片連結

1. New Tables
- `match_videos`
  - `id` (uuid, primary key)
  - `match_id` (uuid, FK → matches ON DELETE CASCADE) — which match this video belongs to
  - `url` (text, not null) — external video URL (YouTube, Google Drive, etc.)
  - `title` (text, not null) — user-defined label (e.g. "上半場", "精華")
  - `created_at` (timestamptz)

2. Security
- RLS enabled on `match_videos`.
- All four CRUD policies grant access to anon + authenticated roles (no sign-in required, consistent with the rest of the app).

3. Notes
- One match can have multiple video links.
- Deleting a match automatically removes all its video links via ON DELETE CASCADE.
- Videos are optional; matches without videos are unaffected.
*/

CREATE TABLE IF NOT EXISTS match_videos (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id uuid NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
  url text NOT NULL,
  title text NOT NULL,
  created_at timestamptz DEFAULT now()
);

CREATE INDEX IF NOT EXISTS match_videos_match_id_idx ON match_videos (match_id);

ALTER TABLE match_videos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_select_match_videos" ON match_videos;
CREATE POLICY "anon_select_match_videos" ON match_videos FOR SELECT
  TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "anon_insert_match_videos" ON match_videos;
CREATE POLICY "anon_insert_match_videos" ON match_videos FOR INSERT
  TO anon, authenticated WITH CHECK (true);

DROP POLICY IF EXISTS "anon_update_match_videos" ON match_videos;
CREATE POLICY "anon_update_match_videos" ON match_videos FOR UPDATE
  TO anon, authenticated USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "anon_delete_match_videos" ON match_videos;
CREATE POLICY "anon_delete_match_videos" ON match_videos FOR DELETE
  TO anon, authenticated USING (true);
