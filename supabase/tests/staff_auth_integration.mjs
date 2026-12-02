import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { pathToFileURL } from 'node:url';
import { runInNewContext } from 'node:vm';

async function request(baseUrl, route, method, token, input) {
  const headers = { 'content-type': 'application/json' };
  if (token) headers.authorization = 'Bearer ' + token;
  const params = { method, headers, signal: AbortSignal.timeout(10000) };
  if (input !== undefined) params.body = JSON.stringify(input);
  const response = await fetch(baseUrl + route, params);
  const payload = await response.text();
  return {
    status: response.status,
    value: payload ? JSON.parse(payload) : null,
  };
}

function succeeded(result, description) {
  assert.ok(result.status >= 200 && result.status < 300,
    `${description}: HTTP ${result.status} (${result.value?.code || result.value?.error_code || 'sem código'}).`);
  return result.value;
}

export async function runStaffAuthIntegration({ authUrl, restUrl, serviceToken, anonToken }) {
  for (const address of [authUrl, restUrl]) {
    const target = new URL(address);
    assert.equal(target.protocol, 'http:', 'Use os serviços HTTP locais descartáveis.');
    assert.equal(target.hostname, '127.0.0.1', 'O teste cria somente contas no ambiente local.');
    assert.ok(target.port && target.pathname === '/' && !target.search && !target.hash,
      'Informe a origem do serviço local e sua porta.');
  }
  const rpc = (name, token, args = {}) => request(restUrl, '/rpc/' + name, 'POST', token, args);
  const ownerPassword = 'Owner-' + randomBytes(12).toString('hex');
  const label = randomBytes(6).toString('hex');
  const ownerEmail = 'owner-' + label + '@example.test';
  const staffEmail = 'staff-' + label + '@example.test';
  const createUser = (email, password) => request(authUrl, '/admin/users', 'POST', serviceToken,
    { email, password, email_confirm: true });
  const signIn = (email, password) => request(authUrl, '/token?grant_type=password', 'POST', null, { email, password });
  succeeded(await createUser(ownerEmail, ownerPassword), 'criação Auth do titular');
  const ownerLogin = succeeded(await signIn(ownerEmail, ownerPassword), 'login do titular');
  const registered = succeeded(await rpc('xrmovi_freemium_register', ownerLogin.access_token,
    { company_name: 'Frota de homologação' }), 'cadastro Free');
  const company = registered.company_id;
  assert.equal(succeeded(await rpc('xrmovi_access_status', ownerLogin.access_token, { cid: company }), 'acesso Free').tier, 'free');
  const renamed = succeeded(await rpc('xrmovi_company_name_save', ownerLogin.access_token,
    { cid: company, p_name: '  Frota Free de homologação  ' }), 'edição do nome no Free');
  assert.equal(renamed.name, 'Frota Free de homologação');
  const freeOverview = succeeded(await rpc('xrmovi_account_overview', ownerLogin.access_token, { cid: company }), 'Minha assinatura Free');
  assert.equal(freeOverview.effective_access.tier, 'free');
  assert.equal(freeOverview.effective_access.limits.vehicles, 3);
  assert.equal((await rpc('xrmovi_team_list', ownerLogin.access_token, { cid: company })).value?.code, '42501');
  succeeded(await rpc('xrmovi_start_trial', ownerLogin.access_token, { cid: company }), 'ativação do teste');

  const edgeFile = new URL('../functions/xrmovi-staff-access/index.ts', import.meta.url);
  const source = stripTypeScriptTypes((await readFile(edgeFile, 'utf8')).replace(/^import .+\r?\n/m, ''));
  let handler;
  const values = { SUPABASE_URL: authUrl, SUPABASE_ANON_KEY: anonToken, SUPABASE_SERVICE_ROLE_KEY: serviceToken };
  const sdkShape = result => result.status >= 200 && result.status < 300
    ? { data: result.value, error: null } : { data: null, error: { ...result.value, status: result.status } };
  runInNewContext(source, {
    Request, Response, Set, Date, TextEncoder, atob, crypto: globalThis.crypto,
    Deno: { serve: fn => { handler = fn; }, env: { get: key => values[key] } },
    createClient: (_url, key, config) => ({
      rpc: async (name, args) => sdkShape(await rpc(name, config.global?.headers.Authorization.slice(7) || key, args)),
      auth: {
        getUser: async token => {
          const result = sdkShape(await request(authUrl, '/user', 'GET', token));
          return { data: { user: result.data }, error: result.error };
        },
        admin: {
          createUser: async attributes => {
            const result = sdkShape(await request(authUrl, '/admin/users', 'POST', key, attributes));
            return { data: { user: result.data }, error: result.error };
          },
          updateUserById: async (id, attributes) =>
            sdkShape(await request(authUrl, '/admin/users/' + id, 'PUT', key, attributes)),
        },
      },
    }),
  });
  const callEdge = async (token, body) => {
    const response = await handler(new Request(authUrl + '/staff-access', {
      method: 'POST', headers: { authorization: 'Bearer ' + token }, body: JSON.stringify(body),
    }));
    return { status: response.status, value: await response.json() };
  };

  const enrolled = succeeded(await callEdge(ownerLogin.access_token, {
    action: 'enroll', company_id: company, email: staffEmail, full_name: 'Funcionário de homologação',
    role: 'collaborator', status: 'active', permissions: [{ module: 'vehicles', operation: 'view' }],
  }), 'cadastro do funcionário');
  assert.equal(enrolled.status, 'created');
  const directory = () => rpc('xrmovi_staff_list', ownerLogin.access_token, { cid: company });
  const listed = succeeded(await directory(), 'diretório da equipe');
  assert.equal(listed[0]?.password_change_required, true);
  assert.equal(listed[0]?.can_reissue, true);
  assert.ok(!JSON.stringify(listed).includes(enrolled.temporary_password));
  const temporary = enrolled.temporary_password;
  const first = succeeded(await signIn(staffEmail, temporary), 'login real com senha temporária');
  const firstState = succeeded(await rpc('xrmovi_staff_credentials_status', first.access_token), 'estado temporário');
  assert.equal(firstState.password_change_required, true);
  assert.equal(firstState.ready, false);
  assert.equal((await rpc('xrmovi_my_vehicles', first.access_token, { cid: company })).value?.code, '42501');
  const realPassword = 'Staff-' + randomBytes(12).toString('hex');
  assert.equal((await callEdge(first.access_token,
    { action: 'rotate', password: temporary, confirm_password: temporary })).status, 409);
  succeeded(await callEdge(first.access_token, {
    action: 'rotate', password: realPassword, confirm_password: realPassword,
  }), 'troca obrigatória');
  assert.equal((await rpc('xrmovi_my_vehicles', first.access_token, { cid: company })).value?.code, '42501');
  assert.ok((await signIn(staffEmail, temporary)).status >= 400);
  const second = succeeded(await signIn(staffEmail, realPassword), 'login real com senha definitiva');
  assert.equal(succeeded(await rpc('xrmovi_staff_credentials_status', second.access_token), 'nova sessão').ready, true);
  succeeded(await rpc('xrmovi_my_vehicles', second.access_token, { cid: company }), 'leitura autorizada');
  assert.equal((await rpc('xrmovi_drivers_list', second.access_token, { cid: company })).value?.code, '42501');
  assert.equal((await rpc('xrmovi_account_overview', second.access_token, { cid: company })).value?.code, '42501');
  assert.equal((await rpc('xrmovi_team_list', second.access_token, { cid: company })).value?.code, '42501');

  const link = { cid: company, p_user: second.user.id };
  succeeded(await rpc('xrmovi_staff_presence_ping', second.access_token, { p_company: company }), 'presença online');
  let presence = succeeded(await rpc('xrmovi_staff_presence_list', ownerLogin.access_token,
    { p_company: company }), 'monitoramento de presença');
  assert.equal(presence.find(row => row.user_id === second.user.id)?.online, true);
  succeeded(await rpc('xrmovi_staff_presence_logout', second.access_token, { p_company: company }), 'presença offline');
  presence = succeeded(await rpc('xrmovi_staff_presence_list', ownerLogin.access_token,
    { p_company: company }), 'monitoramento após saída');
  assert.equal(presence.find(row => row.user_id === second.user.id)?.online, false);
  assert.ok(presence.find(row => row.user_id === second.user.id)?.last_seen_at);
  const rejectedEdit = await rpc('xrmovi_staff_update', ownerLogin.access_token, {
    ...link, p_name: 'Nome indevido', p_job_title: null, p_role: 'owner', p_permissions: [],
  });
  assert.ok(rejectedEdit.status >= 400);
  assert.equal(succeeded(await directory(), 'rollback da edição')[0]?.full_name, 'Funcionário de homologação');
  succeeded(await rpc('xrmovi_staff_update', ownerLogin.access_token, {
    ...link, p_name: 'Funcionário de homologação', p_job_title: 'Frota', p_role: 'collaborator',
    p_permissions: [{ module: 'drivers', operation: 'view' }],
  }), 'alteração de permissão com sessão ativa');
  assert.equal((await rpc('xrmovi_my_vehicles', second.access_token, { cid: company })).value?.code, '42501');
  succeeded(await rpc('xrmovi_drivers_list', second.access_token, { cid: company }), 'novo direito na mesma sessão');
  succeeded(await rpc('xrmovi_staff_set_status', ownerLogin.access_token,
    { ...link, p_status: 'blocked', p_reason: 'Verificação de homologação' }), 'bloqueio');
  assert.equal((await rpc('xrmovi_drivers_list', second.access_token, { cid: company })).value?.code, '42501');
  succeeded(await rpc('xrmovi_staff_set_status', ownerLogin.access_token,
    { ...link, p_status: 'active', p_reason: 'Verificação de homologação' }), 'desbloqueio');
  succeeded(await rpc('xrmovi_drivers_list', second.access_token, { cid: company }), 'acesso após desbloqueio');

  const reissued = succeeded(await callEdge(ownerLogin.access_token, {
    action: 'reissue', company_id: company, user_id: second.user.id,
  }), 'redefinição administrativa');
  assert.equal((await rpc('xrmovi_drivers_list', second.access_token, { cid: company })).value?.code, '42501');
  const reissuedLogin = succeeded(await signIn(staffEmail, reissued.temporary_password), 'login após redefinição');
  assert.equal(succeeded(await rpc('xrmovi_staff_credentials_status', reissuedLogin.access_token),
    'redemanda de troca').password_change_required, true);

  const independentEmail = 'independent-' + label + '@example.test';
  const independentPassword = 'Independent-' + randomBytes(12).toString('hex');
  succeeded(await createUser(independentEmail, independentPassword), 'cadastro de identidade existente');
  const independent = succeeded(await signIn(independentEmail, independentPassword), 'login de identidade existente');
  const secondCompany = succeeded(await rpc('xrmovi_freemium_register', independent.access_token,
    { company_name: 'Empresa independente' }), 'segunda empresa de homologação').company_id;
  assert.equal((await rpc('xrmovi_my_vehicles', independent.access_token, { cid: company })).value?.code, '42501');
  assert.equal((await rpc('xrmovi_access_status', ownerLogin.access_token, { cid: secondCompany })).value?.code, '42501');
  assert.equal((await rpc('xrmovi_account_add_member', ownerLogin.access_token, {
    cid: company, member_email: independentEmail, member_role: 'driver',
  })).value?.code, '42501');
  assert.equal((await rpc('xrmovi_my_vehicles', independent.access_token, { cid: company })).value?.code, '42501');
  const invitation = succeeded(await callEdge(ownerLogin.access_token, {
    action: 'enroll', company_id: company, email: independentEmail, full_name: 'Identidade independente',
    role: 'collaborator', status: 'active', permissions: [{ module: 'vehicles', operation: 'view' }],
  }), 'convite pendente da identidade existente');
  assert.equal(invitation.status, 'acceptance_required');
  assert.ok(!Object.hasOwn(invitation, 'temporary_password'));
  const pending = succeeded(await rpc('xrmovi_staff_my_invites', independent.access_token), 'lista privada de convites');
  assert.equal(pending.length, 1);
  succeeded(await rpc('xrmovi_staff_accept_invite', independent.access_token, { p_invite: pending[0].id }), 'aceite pelo titular');
  const sameIdentity = succeeded(await signIn(independentEmail, independentPassword), 'identidade continua usando a própria senha');
  const businesses = succeeded(await rpc('xrmovi_app_access_context', sameIdentity.access_token), 'vínculos independentes');
  assert.deepEqual(new Set(businesses.companies.map(entry => entry.id)), new Set([company, secondCompany]));
  console.log('OK: Auth real, primeiro acesso, sessões, convite, isolamento, permissões e presença via HTTP real.');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  await runStaffAuthIntegration({
    authUrl: process.env.XRMOVI_ISOLATED_AUTH_URL,
    restUrl: process.env.XRMOVI_ISOLATED_REST_URL,
    serviceToken: process.env.XRMOVI_ISOLATED_SERVICE_TOKEN,
    anonToken: process.env.XRMOVI_ISOLATED_ANON_TOKEN,
  });
}
