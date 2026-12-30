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
    for (const row of data || []) baseline.set(row.team_id, {signature: signature(row.data), updatedAt: row.updated_at, name: row.data?.teams?.[0]?.name || row.team_id});
    return joinRows(data || []);
  }

  function conflictError(teamName) {
    const error = new Error('Data družstva „' + teamName + '“ mezitím v cloudu změnil někdo jiný.');
    error.code = 'CLOUD_CONFLICT';
    error.teamName = teamName;
    return error;
  }

  function nextTimestamp(previous) {
    const now = Date.now();
    const prev = previous ? Date.parse(previous) : 0;
    return new Date(Math.max(now, (Number.isFinite(prev) ? prev : 0) + 1)).toISOString();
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

  async function persist(state, onStatus, options) {
    const force = !!(options && options.force);
    saveQueue = saveQueue.catch(() => {}).then(async () => {
      onStatus?.('Ukládám do Supabase…', 'busy');
      const currentIds = new Set((state.teams || []).map(x => x.id));
      for (const [teamId, base] of [...baseline]) {
        if (!currentIds.has(teamId)) {
          let query = client.from('team_app_state').delete().eq('team_id', teamId);
          if (!force && base.updatedAt) query = query.eq('updated_at', base.updatedAt);
          const {data: deleted, error} = await query.select('team_id');
          if (error) throw error;
          if (!force && base.updatedAt && !(deleted || []).length) {
            const {data: existing, error: readError} = await client.from('team_app_state').select('team_id').eq('team_id', teamId).maybeSingle();
            if (readError) throw readError;
            if (existing) throw conflictError(base.name || teamId);
          }
          baseline.delete(teamId);
        }
      }
      for (const team of state.teams || []) {
        const data = partition(state, team);
        const base = baseline.get(team.id);
        if (base && base.signature === signature(data)) continue;
        await ensureTeam(team);
        const updatedAt = nextTimestamp(base && base.updatedAt);
        if (force) {
          const {error} = await client.from('team_app_state').upsert(
            {team_id: team.id, data, updated_at: updatedAt},
            {onConflict:'team_id'}
          );
          if (error) throw error;
        } else if (!base) {
          const {error} = await client.from('team_app_state').insert(
            {team_id: team.id, data, updated_at: updatedAt}
          );
          if (error) {
            if (error.code === '23505') throw conflictError(team.name || team.id);
            throw error;
          }
        } else {
          // Podmíněný update: uspěje jen tehdy, když se verze v cloudu od
          // načtení nezměnila. Jinak data mezitím uložil někdo jiný a
          // uložení se zastaví místo tichého přepsání jeho změn.
          const {data: updated, error} = await client.from('team_app_state')
            .update({data, updated_at: updatedAt})
            .eq('team_id', team.id)
            .eq('updated_at', base.updatedAt)
            .select('team_id');
          if (error) throw error;
          if (!(updated || []).length) throw conflictError(team.name || team.id);
        }
        baseline.set(team.id, {signature: signature(data), updatedAt, name: team.name || team.id});
      }
      onStatus?.('Vše uloženo v Supabase', 'ok');
    }).catch(error => {
      if (error && error.code === 'CLOUD_CONFLICT') {
        onStatus?.('⚠ ' + error.message + ' Tvoje změny zatím nejsou uložené.', 'error');
      } else {
        onStatus?.('Chyba synchronizace: ' + (error.message || 'zkontroluj připojení'), 'error');
      }
      throw error;
    });
    return saveQueue;
  }

  window.TrainingCloud = {client, load, persist};
})();
