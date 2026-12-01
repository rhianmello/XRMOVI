const assert = require('node:assert/strict');
const { createHash, webcrypto } = require('node:crypto');
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const { join } = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const source = readFileSync(join(__dirname, '../functions/xrmovi-staff-access/index.ts'), 'utf8');
const code = stripTypeScriptTypes(source.replace(/^import .+\r?\n/m, ''));
const company = '00000000-0000-4000-8000-000000000001';
const invite = '00000000-0000-4000-8000-000000000002';
const actor = '00000000-0000-4000-8000-000000000003';
const worker = '00000000-0000-4000-8000-000000000004';
const session = '00000000-0000-4000-8000-000000000005';
const token = `test.${Buffer.from(JSON.stringify({ session_id: session })).toString('base64url')}.signature`;

function harness({ existing = false, forbidden = false, finalize = true } = {}) {
  const calls = [];
  let handler;
  const answers = {
    xrmovi_staff_prepare_enrollment: forbidden ? { error: { code: '42501' } } : { data: invite },
    xrmovi_staff_enrollment_details: { data: { company_id: company, email: 'staff@example.invalid', full_name: 'Equipe', existing_auth: existing } },
    xrmovi_staff_finalize_managed: { data: finalize ? { user_id: worker } : null },
    xrmovi_staff_rotation_salt: { data: '1'.repeat(64) },
    xrmovi_staff_rotation_begin: { data: invite },
    xrmovi_staff_rotation_finish: { data: true },
    xrmovi_staff_reissue_prepare: forbidden ? { error: { code: '42501' } } : { data: invite },
    xrmovi_staff_reissue_finish: { data: finalize },
  };
  vm.runInNewContext(code, { Request, Response, Set, Date, TextEncoder, atob, crypto: webcrypto,
    Deno: { serve: fn => { handler = fn; }, env: { get: key => key } },
    createClient: (_url, key) => ({
      rpc: async (name, args) => { calls.push({ key, name, args }); return answers[name] || {}; },
      auth: {
        getUser: async () => ({ data: { user: { id: actor } } }),
        admin: {
          createUser: async args => { calls.push({ key, name: 'create', args }); return { data: { user: { id: worker } } }; },
          updateUserById: async (id, attributes) => { calls.push({ key, name: 'update', args: { id, ...attributes } }); return {}; },
        },
      },
    }),
  });
  return { calls, invoke: input => handler(new Request('https://test.invalid/staff', { method: 'POST',
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' }, body: JSON.stringify(input) })) };
}

test('a forbidden manager cannot create or reset Auth identities', async () => {
  const h = harness({ forbidden: true });
  assert.equal((await h.invoke({ action: 'enroll', company_id: company })).status, 403);
  assert.equal((await h.invoke({ action: 'reissue', company_id: company, user_id: worker })).status, 403);
  assert.deepEqual(h.calls.map(call => call.name), ['xrmovi_staff_prepare_enrollment','xrmovi_staff_reissue_prepare']);
});

test('an existing identity requires acceptance and never receives a manager-generated password', async () => {
  const h = harness({ existing: true });
  const response = await h.invoke({ action: 'enroll', company_id: company });
  assert.deepEqual(await response.json(), { status: 'acceptance_required' });
  assert.equal(h.calls.some(call => ['create','update'].includes(call.name)), false);
});

test('a new employee receives a unique temporary password only after linkage, with no-store', async () => {
  const first = harness();
  const second = harness();
  const response = await first.invoke({ action: 'enroll', company_id: company });
  const data = await response.json();
  const other = await (await second.invoke({ action: 'enroll', company_id: company })).json();
  assert.equal(response.status, 201);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.match(data.temporary_password, /^[0-9a-f]{64}$/);
  assert.notEqual(data.temporary_password, other.temporary_password);
  const stored = first.calls.at(-1).args;
  assert.equal(stored.p_verifier, createHash('sha256').update(`xrmovi-staff-v1:${stored.p_salt}:${data.temporary_password}`).digest('hex'));
  assert.equal(JSON.stringify(stored).includes(data.temporary_password), false);
  const failed = await harness({ finalize: false }).invoke({ action: 'enroll', company_id: company });
  assert.equal(failed.status, 409);
  assert.equal(Object.hasOwn(await failed.json(), 'temporary_password'), false);
});

test('rotation acts on the validated identity and session, never the body user id', async () => {
  const h = harness();
  const response = await h.invoke({ action: 'rotate', user_id: worker, password: 'Unrelated9!', confirm_password: 'Unrelated9!' });
  assert.deepEqual(await response.json(), { status: 'reauthenticate' });
  assert.equal(h.calls[1].args.p_session, session);
  assert.equal(h.calls[2].args.id, actor);
  assert.equal(h.calls.at(-1).args.p_user, actor);
});
