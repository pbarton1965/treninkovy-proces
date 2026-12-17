(() => {
  const cfg = window.SUPABASE_CONFIG;
  const baseline = new Map();
  let saveQueue = Promise.resolve();
  const client = window.supabase.createClient(cfg.url, cfg.publishableKey);

  const keys = ['teams','players','matches','trainings','standings','attendance','ratings'];
  const clone = (x) => JSON.parse(JSON.stringify(x));
  const signature = (x) => JSON.stringify(x);

  function joinRows(rows) {
    const merged = {teams:[], players:[], matches:[], trainings:[], standings:[], attendance:[], ratings:[]};
    for (const row of rows) {
      const part = row.data || {};
      for (const key of keys) if (Array.isArray(part[key])) merged[key].push(...part[key]);
      if (part.importInfo && !merged.importInfo) merged.importInfo = part.importInfo;
      if (!merged.selectedTeam && part.selectedTeam) merged.selectedTeam = part.selectedTeam;
    }
    if (!merged.selectedTeam) merged.selectedTeam = merged.teams[0]?.id || '';
    return merged;
  }

  function partition(state, team) {
    const trainingIds = new Set((state.trainings || []).filter(x => x.teamId === team.id).map(x => x.id));
    return {
      teams: [team],
      players: (state.players || []).filter(x => x.teamId === team.id),
      matches: (state.matches || []).filter(x => x.teamId === team.id),
      trainings: (state.trainings || []).filter(x => x.teamId === team.id),
      standings: (state.standings || []).filter(x => x.teamId === team.id),
      attendance: (state.attendance || []).filter(x => trainingIds.has(x.trainingId)),
      ratings: (state.ratings || []).filter(x => x.teamId === team.id),
      selectedTeam: team.id,
      ...(state.importInfo ? {importInfo: state.importInfo} : {})
    };
  }

  async function load() {
    const {data, error} = await client.from('team_app_state').select('team_id,data,updated_at').order('team_id');
    if (error) throw error;
    baseline.clear();
    for (const row of data || []) baseline.set(row.team_id, signature(row.data));
    return joinRows(data || []);
  }

  async function ensureTeam(team) {
    const {data: existing, error: readError} = await client.from('teams').select('id').eq('id', team.id).maybeSingle();
    if (readError) throw readError;
    if (existing) return;
    const {data: anyTeam, error: teamReadError} = await client.from('teams').select('club_id').limit(1).maybeSingle();
    if (teamReadError) throw teamReadError;
    if (!anyTeam?.club_id) throw new Error('V databázi není klub, ke kterému lze nové družstvo přiřadit.');
    const {error} = await client.from('teams').insert({
      id: team.id, club_id: anyTeam.club_id, name: team.name,
      category: team.category || null, source: team.source || null, legacy_data: team
    });
    if (error) throw error;
  }

  async function persist(state, onStatus) {
    saveQueue = saveQueue.catch(() => {}).then(async () => {
      onStatus?.('Ukládám do Supabase…', 'busy');
      const currentIds = new Set((state.teams || []).map(x => x.id));
      for (const [teamId] of baseline) {
        if (!currentIds.has(teamId)) {
          const {error} = await client.from('team_app_state').delete().eq('team_id', teamId);
          if (error) throw error;
          baseline.delete(teamId);
        }
      }
      for (const team of state.teams || []) {
        const data = partition(state, team);
        if (baseline.get(team.id) === signature(data)) continue;
        await ensureTeam(team);
        const {error} = await client.from('team_app_state').upsert(
          {team_id: team.id, data, updated_at: new Date().toISOString()},
          {onConflict:'team_id'}
        );
        if (error) throw error;
        baseline.set(team.id, signature(data));
      }
      onStatus?.('Vše uloženo v Supabase', 'ok');
    }).catch(error => {
      onStatus?.('Chyba synchronizace: ' + (error.message || 'zkontroluj připojení'), 'error');
      throw error;
    });
    return saveQueue;
  }

  window.TrainingCloud = {client, load, persist};
})();
