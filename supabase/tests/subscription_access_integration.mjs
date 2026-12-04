import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';

export async function runSubscriptionAccessIntegration({ authUrl, restUrl, serviceToken, anonToken, db, browserRoles = false, legacyRoot }) {
  for (const url of [authUrl, restUrl]) {
    assert.equal(new URL(url).origin, url);
    assert.equal(new URL(url).hostname, '127.0.0.1');
  }
  async function post(url, route, token, body) {
    const headers = { 'content-type': 'application/json' };
    if (token) headers.authorization = 'Bearer ' + token;
    const response = await fetch(url + route, {
      method: 'POST', headers, body: JSON.stringify(body), signal: AbortSignal.timeout(10000),
    });
    return { status: response.status, data: await response.json() };
  }
  const rpc = (name, token, body) => post(restUrl, '/rpc/xrmovi_' + name, token, body);
  async function identity(kind) {
    const random = randomBytes(12).toString('hex');
    const email = kind + '-' + random + '@example.invalid';
    const password = 'Test-' + random + '#';
    const created = await post(authUrl,'/admin/users',serviceToken,{ email,password,email_confirm:true });
    assert.ok(created.status < 300);
    const login = await post(authUrl,'/token?grant_type=password',null,{ email,password });
    assert.equal(login.status,200);
    return { id: login.data.user.id, token: login.data.access_token };
  }
  if(legacyRoot){
    const holder=await identity('legacy-holder');
    await db.query("select set_config('xrmovi.test_owner',$1,false)",[holder.id]);
    await db.query(await readFile(new URL('./legacy_subscription_before.sql',import.meta.url),'utf8'));
    const {runBrowserLegacyCompatibility}=await import('./browser_commercial_roles.mjs');
    await runBrowserLegacyCompatibility({authUrl,restUrl,holder,legacyRoot});
    return;
  }
  const owner = await identity('owner');
  const employee = await identity('employee-admin');
  const differentOwner = await identity('owner-unrelated');
  const ceo = await identity('platform-admin');
  const registration = await rpc('freemium_register',owner.token,{ company_name:'Frota sintética' });
  assert.equal(registration.status,200);
  const other = await rpc('freemium_register',differentOwner.token,{ company_name:'Outra frota sintética' });
  assert.equal(other.status,200);
  const cid = registration.data.company_id;

  const overview = await rpc('account_overview',owner.token,{ cid });
  assert.equal(overview.status,200);
  assert.equal(overview.data.effective_access.tier,'free');
  const history = await rpc('subscription_history',owner.token,{ cid });
  assert.deepEqual(history,{status:200,data:{events:[],has_more:false}});

  const trial = await rpc('start_trial',owner.token,{ cid });
  assert.equal(trial.status,200);
  await db.query("insert into xrmovi.memberships(company_id,user_id,role) values ($1,$2,'administrator')",[cid,employee.id]);
  await db.query('insert into xrmovi.staff_members(company_id,user_id,full_name) values ($1,$2,$3)',[cid,employee.id,'Administrador da frota']);
  await db.query('insert into xrmovi.platform_admins(user_id) values ($1)',[ceo.id]);

  for (const name of ['account_overview','subscription_history']) {
    for (const actor of [employee,differentOwner,ceo]) {
      const rejected = await rpc(name,actor.token,{ cid });
      assert.equal(rejected.status,403,name);
      assert.equal(rejected.data.code,'42501',name);
    }
    const anonymous = await rpc(name,anonToken,{ cid });
    assert.ok([401,403,404].includes(anonymous.status),name);
  }
  assert.equal((await rpc('account_overview',owner.token,{ cid:other.data.company_id })).status,403);
  assert.equal((await rpc('subscription_history',owner.token,{ cid })).data.events[0].kind,'trial_started');
  console.log('OK: GoTrue e PostgREST autorizaram o titular Free e Pro e recusaram funcionário administrador, CEO, outro titular e visitante para as duas RPCs.');

  if (browserRoles) {
    const permission = await rpc('staff_set_access',owner.token,{
      cid,p_user:employee.id,p_role:'administrator',p_permissions:[{module:'overview',operation:'view'}],
    });
    assert.equal(permission.status,200);
    const collaborator = await identity('collaborator');
    await db.query("insert into xrmovi.memberships(company_id,user_id,role) values ($1,$2,'collaborator')",[cid,collaborator.id]);
    await db.query('insert into xrmovi.staff_members(company_id,user_id,full_name) values ($1,$2,$3)',[cid,collaborator.id,'Colaborador da frota']);
    const grant = await rpc('staff_set_access',owner.token,{
      cid,p_user:collaborator.id,p_role:'collaborator',p_permissions:[{module:'vehicles',operation:'view'}],
    });
    assert.equal(grant.status,200);
    const { runBrowserCommercialRoles } = await import('./browser_commercial_roles.mjs');
    await runBrowserCommercialRoles({ authUrl, restUrl, freeOwner:differentOwner, proOwner:owner, employee, collaborator, ceo });
  }
}
