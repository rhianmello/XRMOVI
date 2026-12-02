const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const { join } = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const source = readFileSync(join(__dirname, '../functions/xrmovi-document-delete/index.ts'), 'utf8');
const code = stripTypeScriptTypes(source.replace(/^import .+\r?\n/m, ''));
const company = '00000000-0000-4000-8000-000000000001';
const attachment = '00000000-0000-4000-8000-000000000002';
const actor = '00000000-0000-4000-8000-000000000003';
const path = company + '/vehicle/00000000-0000-4000-8000-000000000004/00000000-0000-4000-8000-000000000005.pdf';

function harness({ prepared, storageError = null }) {
  let handler;
  const calls = [];
  vm.runInNewContext(code, {
    Request, Response,
    console: { error() {} },
    Deno: { serve: callback => { handler = callback; }, env: { get: key => key } },
    createClient: (_url, key) => ({
      auth: { getUser: async () => ({ data: { user: { id: actor } } }) },
      rpc: async (name, args) => {
        calls.push({ key, name, args });
        return name.endsWith('_prepare') ? { data: prepared } : { data: true };
      },
      storage: {
        from: bucket => ({ remove: async paths => {
          calls.push({ key, name: 'remove', bucket, paths });
          return { error: storageError };
        } }),
      },
    }),
  });
  const invoke = () => handler(new Request('https://test.invalid/delete', {
    method: 'POST',
    headers: { authorization: 'Bearer synthetic-token' },
    body: JSON.stringify({ company_id: company, source: 'record', attachment_id: attachment }),
  }));
  return { invoke, calls };
}

test('a denied request or completed replay never invokes privileged Storage', async () => {
  const denied = harness({ prepared: null });
  assert.equal((await denied.invoke()).status, 403);
  const replay = harness({ prepared: { attachment_id: attachment, source: 'record', already_deleted: true } });
  const response = await replay.invoke();
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { deleted: true });
  assert.equal(denied.calls.length, 1);
  assert.equal(replay.calls.length, 1);
});

test('only a confirmed Storage removal reaches the audit finalization', async () => {
  const prepared = { attachment_id: attachment, source: 'record', bucket: 'xrmovi-record-attachments', path };
  const failed = harness({ prepared, storageError: { name: 'SyntheticStorageError' } });
  assert.equal((await failed.invoke()).status, 502);
  assert.deepEqual(failed.calls.map(call => call.name), ['xrmovi_document_delete_prepare', 'remove']);
  const succeeded = harness({ prepared });
  assert.equal((await succeeded.invoke()).status, 200);
  assert.deepEqual(succeeded.calls.map(call => call.name),
    ['xrmovi_document_delete_prepare', 'remove', 'xrmovi_document_delete_commit']);
  assert.equal(succeeded.calls.at(-1).args.p_actor, actor);
  assert.equal(succeeded.calls.at(-1).args.p_path, path);
});
