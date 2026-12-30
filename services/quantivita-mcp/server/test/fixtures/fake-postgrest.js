// In-memory stand-in for Supabase's PostgREST + Auth HTTP API, for end-to-end tests of
// QUANTIVITA_STORAGE=postgres without a database. Implements only what supabase-js sends
// for the queries in src/postgres-store.js and src/identity.js: filters eq/in/is/not.is/gte/lte,
// order, offset/limit, upsert with on_conflict, insert, update, delete, rpc, /auth/v1/user.
// Mimics two Postgres details that matter for round-trips: timestamptz output format and
// unique constraints (409 / 23505).
import http from 'node:http';
import { once } from 'node:events';

const PRIMARY_KEYS = {
  workouts: ['id'],
  workout_health_metadata: ['workout_id'],
  quantivita_workout_details: ['workout_id'],
  health_daily_entries: ['user_id', 'date'],
  quantivita_profiles: ['user_id'],
  quantivita_deleted_workouts: ['user_id', 'quantivita_workout_id'],
  quantivita_workout_merges: ['id'],
  quantivita_plan_libraries: ['user_id'],
  quantivita_vitaplate_nutrition: ['user_id'],
  quantivita_vitaplate_food_days: ['user_id', 'date'],
  quantivita_strava_links: ['user_id', 'quantivita_workout_id'],
  quantivita_strava_activities: ['user_id', 'strava_activity_id'],
  quantivita_integrations: ['user_id', 'provider'],
  quantivita_accounts: ['id'],
};
const UNIQUE = {
  workouts: [['user_id', 'quantivita_workout_id'], ['apple_health_workout_id'], ['strava_activity_id']],
};
// Columns Postgres fills from an identity sequence on first insert.
const IDENTITY = { quantivita_workout_details: 'seq' };
const RESERVED = new Set(['select', 'order', 'offset', 'limit', 'on_conflict', 'columns']);

function pgTimestamp(value) {
  const ms = Date.parse(value);
  if (!Number.isFinite(ms)) return value;
  return new Date(ms).toISOString().replace(/\.?0*Z$/, '+00:00');
}

function outputRow(row) {
  const out = {};
  for (const [key, value] of Object.entries(row)) {
    out[key] = value != null && (key.endsWith('_at') || key === 'start_time' || key === 'end_time') ? pgTimestamp(value) : value;
  }
  return out;
}

function parseList(raw) {
  const inner = raw.replace(/^\(/, '').replace(/\)$/, '');
  const values = [];
  let current = '';
  let quoted = false;
  for (const char of inner) {
    if (char === '"') { quoted = !quoted; continue; }
    if (char === ',' && !quoted) { values.push(current); current = ''; continue; }
    current += char;
  }
  if (inner.length) values.push(current);
  return values;
}

// Top-level columns of a select list; embedded resources such as `exercises:exercise_id ( id )`
// are only given back when the stored row has them under that name.
function selectColumns(select) {
  const columns = [];
  let depth = 0;
  let current = '';
  for (const char of select) {
    if (char === '(') depth += 1;
    if (char === ')') depth -= 1;
    if (char === ',' && depth === 0) { columns.push(current); current = ''; continue; }
    current += char;
  }
  columns.push(current);
  return columns.map((column) => column.trim()).filter((column) => column && !column.includes('('));
}

const embeddedNames = (select) => [...select.matchAll(/([a-z_]+):[a-z_]+\s*\(/g)].map((match) => match[1]);

function matches(row, filters) {
  return filters.every(([column, expression]) => {
    const value = row[column];
    if (expression.startsWith('eq.')) return String(value) === expression.slice(3);
    if (expression.startsWith('in.')) return parseList(expression.slice(3)).includes(String(value));
    if (expression === 'is.null') return value == null;
    if (expression === 'not.is.null') return value != null;
    const range = expression.match(/^(gte|lte)\.(.*)$/);
    if (range) {
      const [left, right] = [Date.parse(value), Date.parse(range[2])];
      const comparison = Number.isFinite(left) && Number.isFinite(right) ? left - right : String(value).localeCompare(range[2]);
      return value != null && (range[1] === 'gte' ? comparison >= 0 : comparison <= 0);
    }
    throw new Error(`fake-postgrest: unsupported filter ${column}=${expression}`);
  });
}

export async function startFakeSupabase({ users = {}, rpc = {}, buckets = {} } = {}) {
  const tables = new Map();
  let identity = 0;
  const withIdentity = (name, row) => (IDENTITY[name] ? { ...row, [IDENTITY[name]]: ++identity } : { ...row });
  const table = (name) => { if (!tables.has(name)) tables.set(name, []); return tables.get(name); };
  const requests = [];

  function violatesUnique(name, rows, candidate) {
    for (const columns of UNIQUE[name] || []) {
      if (columns.some((column) => candidate[column] == null)) continue;
      if (rows.some((row) => row !== candidate && columns.every((column) => String(row[column]) === String(candidate[column])))) return columns;
    }
    return null;
  }

  function upsert(name, incoming, onConflict) {
    const rows = table(name);
    const keys = onConflict ? onConflict.split(',') : PRIMARY_KEYS[name] || ['id'];
    const written = [];
    for (const value of incoming) {
      const existing = rows.find((row) => keys.every((key) => String(row[key]) === String(value[key])));
      const next = existing ? Object.assign(existing, value) : withIdentity(name, value);
      if (!existing) rows.push(next);
      const conflict = violatesUnique(name, rows, next);
      if (conflict) {
        if (!existing) rows.splice(rows.indexOf(next), 1);
        return { error: { code: '23505', message: `duplicate key value violates unique constraint on ${name}(${conflict})` } };
      }
      written.push(next);
    }
    return { written };
  }

  const server = http.createServer(async (request, response) => {
    let body = '';
    for await (const chunk of request) body += chunk;
    const url = new URL(request.url, 'http://fake');
    requests.push({ method: request.method, path: url.pathname, search: url.search });
    const send = (status, payload) => {
      response.writeHead(status, { 'content-type': 'application/json' });
      response.end(payload === undefined ? '' : JSON.stringify(payload));
    };

    if (url.pathname === '/auth/v1/user') {
      const token = String(request.headers.authorization || '').replace(/^Bearer /, '');
      const user = users[token];
      return user ? send(200, user) : send(401, { code: 401, msg: 'invalid JWT' });
    }
    // Storage: `buckets` is { name: [paths] }.
    if (url.pathname === '/storage/v1/bucket') return send(200, Object.keys(buckets).map((id) => ({ id, name: id })));
    const listMatch = url.pathname.match(/^\/storage\/v1\/object\/list\/(.+)$/);
    if (listMatch) {
      const { prefix, limit } = JSON.parse(body);
      const names = new Map();
      for (const file of buckets[listMatch[1]].filter((name) => name.startsWith(`${prefix}/`))) {
        const [first, ...rest] = file.slice(prefix.length + 1).split('/');
        names.set(first, rest.length ? null : file);
      }
      return send(200, [...names].slice(0, limit).map(([name, id]) => ({ name, id })));
    }
    const objectMatch = url.pathname.match(/^\/storage\/v1\/object\/([^/]+)$/);
    if (objectMatch && request.method === 'DELETE') {
      const { prefixes } = JSON.parse(body);
      const removed = buckets[objectMatch[1]].filter((name) => prefixes.includes(name));
      buckets[objectMatch[1]] = buckets[objectMatch[1]].filter((name) => !prefixes.includes(name));
      return send(200, removed.map((name) => ({ name })));
    }
    const rpcMatch = url.pathname.match(/^\/rest\/v1\/rpc\/(.+)$/);
    if (rpcMatch) {
      const handler = rpc[rpcMatch[1]];
      if (!handler) return send(404, { message: `no rpc ${rpcMatch[1]}` });
      try { return send(200, await handler(JSON.parse(body || '{}'), { tables, table })); }
      catch (error) { return send(400, { code: 'P0001', message: error.message }); }
    }
    const tableMatch = url.pathname.match(/^\/rest\/v1\/([a-z_]+)$/);
    if (!tableMatch) return send(404, { message: 'not found' });
    const name = tableMatch[1];
    const filters = [...url.searchParams.entries()].filter(([key]) => !RESERVED.has(key));
    const prefer = String(request.headers.prefer || '');
    const wantsObject = String(request.headers.accept || '').includes('vnd.pgrst.object');
    const project = (rows) => {
      const select = url.searchParams.get('select');
      const shaped = !select || select === '*' ? rows : rows.map((row) => Object.fromEntries(
        [...selectColumns(select), ...embeddedNames(select).filter((name) => row[name] !== undefined)].map((column) => [column, row[column]]),
      ));
      const out = shaped.map(outputRow);
      if (!wantsObject) return out;
      return out.length === 1 ? out[0] : null;
    };

    try {
      if (request.method === 'GET') {
        let rows = table(name).filter((row) => matches(row, filters));
        const order = url.searchParams.get('order');
        if (order) {
          const [column, direction] = order.split('.');
          const compare = (a, b) => (typeof a[column] === 'number' && typeof b[column] === 'number'
            ? a[column] - b[column] : String(a[column]).localeCompare(String(b[column])));
          rows = [...rows].sort((a, b) => compare(a, b) * (direction === 'desc' ? -1 : 1));
        }
        const offset = Number(url.searchParams.get('offset') || 0);
        const limit = url.searchParams.has('limit') ? Number(url.searchParams.get('limit')) : rows.length;
        rows = rows.slice(offset, offset + limit);
        const shaped = project(rows);
        if (wantsObject && shaped === null) return send(406, { code: 'PGRST116', message: 'no single row' });
        return send(200, shaped);
      }
      if (request.method === 'POST') {
        const values = JSON.parse(body || '[]');
        const list = Array.isArray(values) ? values : [values];
        let written;
        if (prefer.includes('resolution=merge-duplicates')) {
          const result = upsert(name, list, url.searchParams.get('on_conflict'));
          if (result.error) return send(409, result.error);
          written = result.written;
        } else {
          written = [];
          for (const value of list) {
            const row = withIdentity(name, value);
            table(name).push(row);
            if (violatesUnique(name, table(name), row)) {
              table(name).pop();
              return send(409, { code: '23505', message: `duplicate key on ${name}` });
            }
            written.push(row);
          }
        }
        return prefer.includes('return=representation') ? send(201, project(written)) : send(201);
      }
      if (request.method === 'PATCH') {
        const patch = JSON.parse(body || '{}');
        const rows = table(name).filter((row) => matches(row, filters));
        for (const row of rows) Object.assign(row, patch);
        return prefer.includes('return=representation') ? send(200, project(rows)) : send(204);
      }
      if (request.method === 'DELETE') {
        const rows = table(name);
        const kept = rows.filter((row) => !matches(row, filters));
        tables.set(name, kept);
        return send(204);
      }
      return send(405, { message: 'method not allowed' });
    } catch (error) {
      return send(400, { message: error.message });
    }
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    tables,
    table,
    requests,
    async close() { server.closeAllConnections(); server.close(); await once(server, "close"); },
  };
}
