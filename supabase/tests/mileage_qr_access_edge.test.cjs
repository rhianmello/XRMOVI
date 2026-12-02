const assert = require('node:assert/strict');
const { webcrypto } = require('node:crypto');
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const { join } = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const source = readFileSync(join(__dirname, '../functions/xrmovi-mileage-qr/index.ts'), 'utf8');
const code = stripTypeScriptTypes(source.replace(/^import .+\r?\n/m, ''));
const token = '00000000-0000-4000-8000-000000000001';
const vehicle = '00000000-0000-4000-8000-000000000002';

function setup({ enabled = false, submitError = false } = {}) {
  const calls = [];
  let handler;
  vm.runInNewContext(code, {
    Request, Response, File, Set, Map, Uint8Array, crypto: webcrypto,
    Deno: { serve: callback => { handler = callback; }, env: { get: key => key === 'SUPABASE_SECRET_KEYS' ? undefined : key } },
    createClient: () => ({
      rpc: async name => {
        calls.push(name);
        if(name.endsWith('_info'))return { data: enabled ? { id: vehicle, plate: 'TESTQR1' } : null };
        return submitError ? { error: { message: 'Token revogado' } } : { data: { status: 'pending' } };
      },
      storage: { from: () => ({
        upload: async () => { calls.push('upload'); return {}; },
        remove: async () => { calls.push('remove'); return {}; },
      }) },
    }),
  });
  const url = 'https://test.invalid/qr';
  return { handler, calls, url };
}

function proofRequest(url) {
  const body = new FormData();
  body.set('token', token);
  body.set('driver', 'Motorista');
  body.set('meter', '100');
  const image = new Uint8Array(150);
  image.set([137, 80, 78, 71]);
  body.set('photo', new File([image], 'painel.png', { type: 'image/png' }));
  return new Request(url, { method: 'POST', body });
}

test('an unavailable QR returns no vehicle or upload', async () => {
  const h = setup();
  const info = await h.handler(new Request(h.url, { method: 'POST',
    headers: { 'content-type': 'application/json' }, body: JSON.stringify({ token }) }));
  assert.equal(info.status, 404);
  assert.equal((await h.handler(proofRequest(h.url))).status, 404);
  assert.deepEqual(h.calls, ['xrmovi_qr_vehicle_info', 'xrmovi_qr_vehicle_info']);
});

test('an approved token records a pending proof and a revoked token cleans up its upload', async () => {
  const succeeded = setup({ enabled: true });
  const response = await succeeded.handler(proofRequest(succeeded.url));
  assert.equal(response.status, 200);
  assert.equal((await response.json()).status, 'pending');
  assert.deepEqual(succeeded.calls, ['xrmovi_qr_vehicle_info', 'upload', 'xrmovi_qr_submit']);
  const revoked = setup({ enabled: true, submitError: true });
  assert.equal((await revoked.handler(proofRequest(revoked.url))).status, 400);
  assert.deepEqual(revoked.calls, ['xrmovi_qr_vehicle_info', 'upload', 'xrmovi_qr_submit', 'remove']);
});
