import assert from 'node:assert/strict';
import { test } from 'node:test';
import { welcomeMessage } from '../functions/xrmovi-welcome-email/message.ts';

test('a new Free account receives the permanent limits in its welcome copy', () => {
  const email = welcomeMessage('pending');
  assert.match(email.html,/uma empresa e cadastrar até três veículos e três motoristas ativos/);
  assert.match(email.html,/tempo indeterminado e dispensa cartão/);
  assert.match(email.html,/href="https:\/\/xrmovi\.com\.br\/v3\//);
});

test('trial and paid welcome copy reflect their own status', () => {
  const trial = welcomeMessage('trial');
  const paid = welcomeMessage('active');
  assert.match(trial.html,/sete dias/);
  assert.match(trial.html,/continuar no XRMOVI Free/);
  assert.match(paid.html,/recursos contratados/);
  assert.doesNotMatch(paid.html,/Seu teste/);
});
