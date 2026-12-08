import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { cpSync, mkdtempSync, readFileSync, writeFileSync, appendFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { releaseManifest } from './release-manifest.mjs';

const repo = fileURLToPath(new URL('../..', import.meta.url));
const sandbox = mkdtempSync(join(tmpdir(), 'xrmovi-local-'));
const services = ['xrmovi-document-delete', 'xrmovi-welcome-email'];
const env = { ...process.env };
for (const name of Object.keys(env)) {
  if (/^(SUPABASE_|XRMOVI_|MP_|RESEND_|PG|DATABASE_URL$)/.test(name)) delete env[name];
}
const run = (file, args, options = {}) => execFileSync(file, args, {
  cwd: sandbox, env, ...options,
});
run('npm', ['install', '--no-audit', '--no-fund', '--prefix', sandbox, 'supabase@2.120.0', '@supabase/supabase-js@2.58.0'], { stdio: 'inherit' });
const cli = join(sandbox, 'node_modules', '.bin', 'supabase');
const { createClient } = createRequire(join(sandbox, 'package.json'))('@supabase/supabase-js');
const gateway = 'http://127.0.0.1:54321';
const originForPolicy = 'https://xrmovi.com.br';
const bucket = 'xrmovi-record-attachments';
let edge;

const supabase = (args, options) => run(cli, args, options);
const git = args => execFileSync('git', args, { cwd: repo });
const selectLocalDb = value => {
  const url = new URL(value);
  assert.ok(['127.0.0.1', 'localhost'].includes(url.hostname) && url.port === '54322', 'Database must be loopback');
  return value;
};
function value(result) {
  if (result.error) throw new Error(result.error.message);
  return result.data;
}

async function until(operation, description, attempts = 35) {
  for (let attempt = 0; attempt < attempts; attempt++) {
    if (await operation()) return;
    await delay(1000);
  }
  throw new Error('Timed out: ' + description);
}

async function subscribe(channel) {
  return new Promise((resolve, reject) => {
    channel.subscribe(status => {
      if (status === 'SUBSCRIBED') resolve();
      if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') reject(new Error('Realtime ' + status));
    });
  });
}

try {
  supabase(['init'], { stdio: 'inherit' });
  for (const name of services) {
    cpSync(join(repo, 'supabase', 'functions', name), join(sandbox, 'supabase', 'functions', name), { recursive: true });
    appendFileSync(join(sandbox, 'supabase', 'config.toml'), `\n[functions.${name}]\nverify_jwt = false\n`);
  }
  // The selected workers enforce API authorization themselves. There are no provider keys.
  supabase(['start', '-x', 'studio,imgproxy,logflare,vector,supavisor'], { stdio: ['ignore', 'ignore', 'inherit'] });
  const local = JSON.parse(supabase(['status', '-o', 'json'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
  const database = selectLocalDb(local.DB_URL);
  const connection = { ...env, PGHOST: '127.0.0.1', PGPORT: '54322', PGUSER: 'postgres', PGDATABASE: 'postgres',
    PGPASSWORD: decodeURIComponent(new URL(database).password) };
  const apply = (sql, title) => {
    try {
      run('psql', ['-X', '-q', '-v', 'ON_ERROR_STOP=1'], { env: connection, input: sql });
    } catch (error) {
      throw new Error('SQL failed in ' + title + ': ' + error.stderr?.toString().slice(0, 1000));
    }
  };
  apply(git(['show', 'HEAD:supabase/verification/hosted-baseline.sql']), 'synthetic baseline');
  const manifest = releaseManifest({ cwd: repo });
  for (const migration of manifest.migrations) {
    const sql = git(['show', manifest.commit + ':' + migration.path]);
    assert.equal(createHash('sha256').update(sql).digest('hex'), migration.sha256);
    apply(sql, migration.path);
  }
  const project = /^project_id\s*=\s*"([a-z0-9_-]+)"/im.exec(
    readFileSync(join(sandbox, 'supabase', 'config.toml'), 'utf8'),
  )?.[1];
  assert.ok(project, 'Disposable Supabase project must have a valid ID');
  // The Storage table belongs to the Storage service in a real Supabase stack.
  run('docker', ['exec', '-i', 'supabase_db_' + project, 'psql', '-X', '-q', '-v', 'ON_ERROR_STOP=1',
    '-U', 'supabase_admin', '-d', 'postgres'], { input: `
    create policy xrmovi_attachment_read on storage.objects for select to authenticated
      using (bucket_id='xrmovi-record-attachments' and public.xrmovi_attachment_access(name,false));
    create policy xrmovi_attachment_insert on storage.objects for insert to authenticated
      with check (bucket_id='xrmovi-record-attachments' and public.xrmovi_attachment_access(name,true));
    notify pgrst, 'reload schema';` });
  console.log('Candidate SQL and matching Storage policies loaded in disposable Supabase');

  const sandboxKey = local.ANON_KEY || local.PUBLISHABLE_KEY;
  const service = createClient(gateway, local.SERVICE_ROLE_KEY, { auth: { persistSession: false } });
  const browser = () => createClient(gateway, sandboxKey, { auth: { persistSession: false } });
  async function member(name) {
    const client = browser();
    const email = name + '@example.invalid';
    const password = randomUUID() + '!9aB';
    value(await service.auth.admin.createUser({ email, password, email_confirm: true }));
    const session = value(await client.auth.signInWithPassword({ email, password })).session;
    const { account_id: account, company_id: company } = value(await client.rpc(
      'xrmovi_freemium_register', { company_name: name },
    ));
    const asset = value(await client.rpc('xrmovi_add_vehicle', { cid: company, p_plate: name === 'owner' ? 'HML1A23' : 'HML2B34', p_model: 'Synthetic' }));
    return { client, session, account, company, asset };
  }
  const owner = await member('owner');
  const outsider = await member('outsider');
  value(await service.storage.createBucket(bucket, { public: false }));
  const file = [owner.company, 'vehicle', owner.asset, randomUUID() + '.pdf'].join('/');
  const contents = Buffer.from('%PDF-1.7\n% synthetic homologation only\n%%EOF\n');
  const upload = client => client.storage.from(bucket).upload(file, contents, { contentType: 'application/pdf' });
  assert.ok((await upload(owner.client)).error, 'Free may not upload a premium attachment');
  value(await owner.client.rpc('xrmovi_start_trial', { cid: owner.company }));
  value(await outsider.client.rpc('xrmovi_start_trial', { cid: outsider.company }));
  value(await upload(owner.client));
  const object = value(await owner.client.storage.from(bucket).download(file));
  assert.deepEqual(Buffer.from(await object.arrayBuffer()), contents);
  assert.ok((await outsider.client.storage.from(bucket).download(file)).error, 'Another Pro company may not read the file');
  assert.ok((await browser().storage.from(bucket).download(file)).error, 'An anonymous user may not read the file');
  console.log('Storage HTTP passed Free denial, Pro upload and integrity, cross-company and anonymous denial');

  const observer = browser();
  const visitor = browser();
  const topic = 'xrmovi-online-visitors-v1';
  let viewers = new Set();
  const channel = observer.channel(topic, { config: { presence: { key: 'admin-observer-synthetic' } } });
  channel.on('presence', { event: 'sync' }, () => {
    viewers = new Set(Object.values(channel.presenceState()).flat().map(entry => entry.id).filter(Boolean));
  });
  const presence = visitor.channel(topic, { config: { presence: { key: 'visitor-synthetic', enabled: true } } });
  try {
    await Promise.all([subscribe(channel), subscribe(presence)]);
    assert.equal(await presence.track({ id: 'visitor-synthetic' }), 'ok');
    await until(() => viewers.has('visitor-synthetic'), 'visitor shown online');
    assert.equal(viewers.size, 1);
    assert.equal(await presence.untrack(), 'ok');
    await until(() => viewers.size === 0, 'visitor shown offline');
  } finally {
    await Promise.all([observer.removeAllChannels(), visitor.removeAllChannels()]);
  }
  console.log('Realtime Presence passed visitor join, leave and observing without tracking administrator');

  // Explicit serve gives this local runtime only the two functions copied above.
  const envFile = join(sandbox, 'test-edge.env');
  writeFileSync(envFile, '');
  edge = spawn(cli, ['functions', 'serve', '--env-file', envFile], { cwd: sandbox, env, stdio: ['ignore', 'ignore', 'inherit'] });
  const request = (name, body, bearer = sandboxKey) => fetch(gateway + '/functions/v1/' + name, {
    method: 'POST', headers: { origin: originForPolicy, apikey: sandboxKey, authorization: 'Bearer ' + bearer,
      'content-type': 'application/json' }, body: JSON.stringify(body), signal: AbortSignal.timeout(8000),
  });
  await until(async () => {
    const response = await request('xrmovi-welcome-email', {}).catch(() => null);
    if (!response || response.status !== 401) return false;
    return (await response.json()).error === 'Unauthorized';
  }, 'welcome runtime denies an uncredentialed worker');
  const deletion = await request('xrmovi-document-delete',
    { company_id: owner.company, attachment_id: randomUUID(), source: 'record' }, outsider.session.access_token);
  assert.equal(deletion.status, 403);
  assert.match((await deletion.json()).error, /permissão/);
  assert.deepEqual(Buffer.from(await value(await owner.client.storage.from(bucket).download(file)).arrayBuffer()), contents);
  console.log('Edge HTTP passed worker-secret denial and cross-company deletion denial with a valid real session');

  const oldPix = randomUUID();
  const ids = [oldPix, owner.account, owner.company];
  for (const id of ids) assert.match(id, /^[0-9a-f-]{36}$/i);
  apply(
    'INSERT INTO xrmovi.pix_payment_intents(id,account_id,company_id,plan_code,amount_brl,status,expires_at) ' +
    "VALUES ('" + ids.join("','") + "','freemium_pro_5',29.90,'created',now()-interval '1 day')",
    'expired synthetic Pix without a provider reference',
  );
  const prepared = await owner.client.rpc('xrmovi_pix_prepare', { p_company: owner.company });
  assert.equal(prepared.error?.code, '23514');
  assert.match(prepared.error?.message, /reconciliação/);
  const unresolved = value(await owner.client.rpc('xrmovi_pix_lookup', { p_company: owner.company }));
  assert.equal(unresolved.id, oldPix);
  assert.equal(unresolved.payment_id, null);
  console.log('Pix gateway blocks reissuing an expired unlinked intent and retains it for reconciliation');
} finally {
  edge?.kill();
  supabase(['stop', '--no-backup'], { stdio: ['ignore', 'ignore', 'inherit'] });
}
