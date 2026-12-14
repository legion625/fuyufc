const FUNCTION_URL = `${import.meta.env.VITE_SUPABASE_URL}/functions/v1/team-auth`;
const HEADERS = {
  Authorization: `Bearer ${import.meta.env.VITE_SUPABASE_ANON_KEY}`,
  'Content-Type': 'application/json',
};

type Perf = {
  player_id: string;
  attended: boolean;
  played: boolean;
  goals: number;
  assists: number;
};

type PkKickRow = {
  kick_order: number;
  side: string;
  player_id: string | null;
  scored: boolean;
};

type VideoRow = {
  url: string;
  title: string;
};

type TournamentAtt = {
  player_id: string;
  attended: boolean;
};

async function post(body: Record<string, unknown>) {
  const res = await fetch(FUNCTION_URL, {
    method: 'POST',
    headers: HEADERS,
    body: JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok || !data.ok) {
    throw new Error(data.error ?? `請求失敗（${res.status}）`);
  }
  return data;
}

export async function deleteMatch(matchId: string, password: string) {
  return post({ action: 'delete-match', matchId, password });
}

export async function updateMatch(
  matchId: string,
  fields: {
    matchDate?: string;
    opponent?: string;
    ourScore?: number;
    oppScore?: number;
    pkOur?: number | null;
    pkOpp?: number | null;
    pkGoalkeeperId?: string | null;
    stage?: number;
    kit?: string | null;
    weather?: string | null;
    status?: string;
    notes?: string;
    performances?: Perf[];
    pkKicks?: PkKickRow[];
    videos?: VideoRow[];
  }
) {
  return post({ action: 'update-match', matchId, ...fields });
}

export async function updateTournament(
  tournamentId: string,
  fields: {
    tournamentName?: string;
    type?: string;
    startDate?: string | null;
    endDate?: string | null;
    location?: string | null;
    finalRank?: number | null;
  }
) {
  return post({ action: 'update-tournament', tournamentId, ...fields });
}

export async function setTournamentAttendance(
  tournamentId: string,
  attendances: TournamentAtt[]
) {
  return post({ action: 'set-tournament-attendance', tournamentId, attendances });
}

export async function setTournamentFrozen(
  tournamentId: string,
  frozen: boolean,
  adminPassword: string
) {
  return post({ action: 'set-tournament-frozen', tournamentId, frozen, adminPassword });
}

export async function deleteTournament(tournamentId: string, adminPassword: string) {
  return post({ action: 'delete-tournament', tournamentId, adminPassword });
}

export async function changeTournamentTeam(
  tournamentId: string,
  teamId: string,
  adminPassword: string
) {
  return post({ action: 'change-tournament-team', tournamentId, teamId, adminPassword });
}

/** 只驗證總管密碼，供畫面在執行前先檢查；實際動作在伺服器端仍會再驗證一次 */
export async function verifyAdminPassword(adminPassword: string) {
  return post({ action: 'verify-admin-password', adminPassword });
}

export async function mergePlayers(
  keepPlayerId: string,
  removePlayerId: string,
  adminPassword: string
) {
  return post({ action: 'merge-players', keepPlayerId, removePlayerId, adminPassword });
}

export async function mergeTournaments(
  targetTournamentId: string,
  sourceTournamentId: string,
  adminPassword: string
) {
  return post({ action: 'merge-tournaments', targetTournamentId, sourceTournamentId, adminPassword });
}

export async function deletePlayer(playerId: string, adminPassword: string) {
  return post({ action: 'delete-player', playerId, adminPassword });
}

export async function deleteTeam(teamId: string, adminPassword: string) {
  return post({ action: 'delete-team', teamId, adminPassword });
}

export async function setTeamPassword(
  teamId: string,
  newPassword: string,
  adminPassword: string
) {
  return post({ action: 'set-team-password', teamId, newPassword, adminPassword });
}

export async function setAdminPassword(oldPassword: string, newPassword: string) {
  return post({ action: 'set-admin-password', oldPassword, newPassword });
}
