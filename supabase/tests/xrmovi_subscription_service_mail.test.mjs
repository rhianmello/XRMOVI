import { test } from 'node:test';
import assert from 'node:assert/strict';
import { sendSubscriptionNotices } from '../functions/xrmovi-welcome-email/subscription-mail.mjs';

test('sends essential notices with stable keys, records failures and preserves Free messaging', async () => {
  const items = [
    { id: 'first', lease: 'lease-one', kind: 'trial_ended', email: 'notice@example.invalid' },
    { id: 'second', lease: 'lease-two', kind: 'payment', email: 'notice@example.invalid' },
  ];
  const sent = [];
  const finished = [];
  const outcome = await sendSubscriptionNotices({
    from: 'test@example.invalid', apiKey: 'test-only',
    rpc: async (name,args) => {
      if (name.endsWith('_claim')) return { data: items };
      finished.push(args);
      return { data: true };
    },
    fetchImpl: async (_url, options) => {
      sent.push({ key: options.headers['Idempotency-Key'], body: JSON.parse(options.body) });
      return sent.length === 1 ? Response.json({id:'test-receipt'}) : new Response('',{status:429});
    },
  });
  assert.deepEqual(outcome,{ status:'processed',sent:1,retries:1 });
  assert.deepEqual(sent.map(x=>x.key),['xrmovi-subscription-first','xrmovi-subscription-second']);
  assert.match(sent[0].body.subject,/Continue no XRMOVI Free/);
  assert.match(sent[1].body.subject,/Pagamento XRMOVI confirmado/);
  assert.deepEqual(finished,[
    {p_id:'first',p_lease:'lease-one',p_sent:true},
    {p_id:'second',p_lease:'lease-two',p_sent:false},
  ]);
});

test('a missing queue preserves the welcome worker and prevents the sender from running', async () => {
  const outcome = await sendSubscriptionNotices({
    rpc: async () => ({error:{code:'PGRST202'}}),
    fetchImpl: () => assert.fail('No mail may be sent without a successful claim'),
  });
  assert.deepEqual(outcome,{ status:'unavailable',sent:0,retries:0 });
});
