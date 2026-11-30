const assert = require('node:assert/strict');
const fs = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const pixProvider = require('../functions/_shared/xrmovi-pix-provider.js');
const testCompany = '10000000-0000-4000-8000-000000000011';
const testIntent = '10000000-0000-4000-8000-000000000012';
const paymentId = '123456789';
const source = fs.readFileSync(path.join(__dirname, '../functions/xrmovi-pix/index.ts'), 'utf8');
const executable = stripTypeScriptTypes(source.replace(/^import .* from ".*";\r?\n/gm, ''));

function harness({ reference = null, payment = {}, searchMatches = 1, existingIntent = true,
  expiration = Date.now() + 60_000, closeResult = 'expired' } = {}) {
  const present = { id: testIntent, plan: 'freemium_pro_5', amount: 29.90, status: 'created',
    payment_id: reference, created_at: new Date(Date.now() - 90_000).toISOString(),
    expires_at: new Date(expiration).toISOString() };
  const providerPayment = { id: paymentId, external_reference: testIntent, payment_method_id: 'pix',
    transaction_amount: 29.90, currency_id: 'BRL', collector_id: 10284642,
    live_mode: true, status: 'approved', date_approved: new Date().toISOString(), ...payment };
  const calls = { provider: [], rpc: [] };
  const handlers = {
    xrmovi_checkout_reconcile_lookup: { account_id: 'test-account' },
    xrmovi_pix_lookup: existingIntent ? present : null,
    xrmovi_pix_recover_reference: true,
    xrmovi_pix_settle: { status: 'paid', paid_through: '2027-01-01' },
    xrmovi_pix_record_unpaid: closeResult,
    xrmovi_pix_existing_card: null,
    xrmovi_pix_prepare: present,
  };
  let handler;
  vm.runInNewContext(executable, {
    ...pixProvider, Date, Request, Response, URL, URLSearchParams, AbortSignal, console,
    Deno: { env: { get: key => ({ SUPABASE_URL: 'https://database.test', SUPABASE_ANON_KEY: 'anon-test',
      SUPABASE_SERVICE_ROLE_KEY: 'server-test', XRMOVI_MP_ACCESS_TOKEN: 'APP_USR-test',
      XRMOVI_BILLING_ENABLED: 'true', XRMOVI_BILLING_PILOT_ONLY: 'false' })[key] },
    serve: fn => { handler = fn; } },
    createClient: () => ({ auth: { getUser: async () => ({ data: { user: { email: 'owner@example.invalid' } } }) },
      rpc: async (name, args) => { calls.rpc.push({ name, args }); return { data: handlers[name], error: null }; } }),
    fetch: async (raw, { method = 'GET' } = {}) => {
      const url = new URL(raw);
      calls.provider.push({ url, method });
      if (url.pathname === '/v1/payments/search') {
        return Response.json({ paging: { total: searchMatches },
          results: Array.from({ length: searchMatches }, () => providerPayment) });
      }
      if (url.pathname === `/v1/payments/${paymentId}`) return Response.json(providerPayment);
      throw new Error('Unexpected provider request in fixture');
    },
  });
  return { calls, invoke: body => handler(new Request('https://database.test/functions/v1/xrmovi-pix', {
    method: 'POST', headers: { authorization: 'Bearer test-owner', 'content-type': 'application/json' },
    body: JSON.stringify({ company_id: testCompany, ...body }),
  })) };
}

test('lost Pix response is recovered by GET and records only the verified payment', async () => {
  const h = harness();
  const response = await h.invoke({ action: 'check' });
  assert.equal(response.status, 200);
  assert.equal((await response.json()).status, 'paid');
  assert.equal(h.calls.provider[0].url.searchParams.get('external_reference'), testIntent);
  assert.deepEqual(h.calls.provider.map(call => [call.method, call.url.pathname]), [
    ['GET', '/v1/payments/search'], ['GET', `/v1/payments/${paymentId}`],
  ]);
  assert.deepEqual(h.calls.rpc.slice(-2).map(call => call.name), ['xrmovi_pix_recover_reference', 'xrmovi_pix_settle']);
  assert.equal(h.calls.rpc.at(-1).args.p_payment, paymentId);
});

test('an unresolved expired-looking Pix stays reserved without another charge', async () => {
  const h = harness({ searchMatches: 0, expiration: Date.now() - 60_000 });
  const response = await h.invoke({ action: 'check' });
  assert.equal(response.status, 200);
  assert.equal((await response.json()).status, 'pending');
  assert.deepEqual(h.calls.provider.map(call => call.method), ['GET']);
  assert.deepEqual(h.calls.rpc.map(call => call.name), ['xrmovi_checkout_reconcile_lookup', 'xrmovi_pix_lookup']);
});

test('linked Pix cancelled as expired persists terminal state without settling', async () => {
  const h = harness({ reference: paymentId, payment: { status: 'cancelled', status_detail: 'expired' } });
  const response = await h.invoke({ action: 'check' });
  assert.equal((await response.json()).status, 'expired');
  assert.equal(h.calls.rpc.at(-1).name, 'xrmovi_pix_record_unpaid');
  assert.deepEqual(h.calls.provider.map(call => call.url.pathname), [`/v1/payments/${paymentId}`]);
});

test('invalid payer details are rejected before reserving or switching payment methods', async () => {
  const h = harness({ existingIntent: false });
  const response = await h.invoke({ action: 'create', payer_name: '', payer_cpf: '' });
  assert.equal(response.status, 400);
  assert.equal(h.calls.provider.length, 0);
  assert.deepEqual(h.calls.rpc.map(call => call.name), ['xrmovi_checkout_reconcile_lookup', 'xrmovi_pix_lookup']);
});
