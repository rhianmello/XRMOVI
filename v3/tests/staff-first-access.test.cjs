const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');

const root = path.resolve(__dirname, '../..');
const origin = 'https://xrmovi.test';
const types = { '.js': 'text/javascript', '.json': 'application/json', '.css': 'text/css',
  '.html': 'text/html', '.svg': 'image/svg+xml' };
let browser;
before(async () => {
  browser = await chromium.launch({ headless: true,
    ...(process.env.CHROMIUM_EXECUTABLE ? { executablePath: process.env.CHROMIUM_EXECUTABLE } : {}) });
});
after(async () => browser?.close());

async function open({ expired = false, invitation = false, width = 390, dark = false } = {}) {
  const page = await browser.newPage({ viewport: { width, height: 840 }, serviceWorkers: 'block',
    colorScheme: dark ? 'dark' : 'light' });
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.addInitScript(({ expired, invitation }) => {
    const app = window.staffAccessTest = { requests: [], accepted: false, signOut: false };
    app.client = {
      auth: {
        getUser: async () => ({ data: { user: { email: 'staff@example.test',
          app_metadata: invitation ? {} : { xrmovi_staff_managed_company_id: 'company-a' } } } }),
        signOut: async () => { app.signOut = true; return {}; },
      },
      rpc: async (name, args) => {
        app.requests.push([name, args]);
        if (name === 'xrmovi_app_access_context') return { data: { credentials: {
          ready: invitation, password_change_required: !invitation, expired,
        }, companies: [] } };
        if (name === 'xrmovi_my_companies') return { data: [] };
        if (name === 'xrmovi_staff_my_invites') return { data: !app.accepted
          ? [{ id: 'invite-a', company_id: 'company-a', company_name: 'Frota Exemplo' }] : [] };
        if (name === 'xrmovi_staff_accept_invite') {
          app.accepted = true;
          return { data: { company_id: 'company-a' } };
        }
        return { data: null };
      },
      functions: { invoke: async (name, options) => {
        if (name === 'xrmovi-staff-access') {
          app.requests.push([name, options.body]);
          return { data: { status: 'reauthenticate' } };
        }
        return { data: null };
      } },
    };
  }, { expired, invitation });
  await page.route('**/*', route => {
    const url = new URL(route.request().url());
    if (url.hostname === 'esm.sh' && url.pathname.includes('supabase-js')) {
      return route.fulfill({ contentType: 'text/javascript',
        body: 'export function createClient(){return window.staffAccessTest.client;}' });
    }
    if (url.origin !== origin) return route.fulfill({ status: 404, body: '' });
    if (url.pathname === '/') return route.fulfill({ contentType: 'text/html', body: '<h1>Login XRMOVI</h1>' });
    const filename = path.resolve(root, url.pathname === '/v3/' ? 'v3/index.html' : url.pathname.slice(1));
    if (!filename.startsWith(root + path.sep)) return route.fulfill({ status: 404, body: '' });
    if (!fs.statSync(filename, { throwIfNoEntry: false })?.isFile()) return route.fulfill({ status: 404, body: '' });
    return route.fulfill({ contentType: types[path.extname(filename)] || 'application/octet-stream',
      body: fs.readFileSync(filename) });
  });
  await page.goto(origin + '/v3/');
  const consent = page.getByRole('button', { name: 'Recusar', exact: true });
  if (await consent.isVisible()) await consent.click();
  return { page, errors };
}

test('first access hides the fleet, checks confirmation and requires a new login', async () => {
  const { page, errors } = await open({ dark: true });
  try {
    const gate = page.getByRole('region', { name: 'Acesso ao XRMOVI' });
    await gate.getByRole('heading', { name: 'Boas-vindas ao XRMOVI' }).waitFor();
    assert.equal(await page.locator('.fleet-shell').evaluate(element => element.inert), true);
    assert.deepEqual(await page.evaluate(() => staffAccessTest.requests.map(call => call[0])),
      ['xrmovi_app_access_context']);
    await gate.getByLabel('Nova senha', { exact: true }).fill('FrotaTeste4099!');
    await gate.getByLabel('Confirme a nova senha').fill('Divergente555!');
    await gate.getByRole('button', { name: 'Mostrar senhas' }).click();
    assert.equal(await gate.getByLabel('Nova senha', { exact: true }).getAttribute('type'), 'text');
    await gate.getByRole('button', { name: 'Salvar e entrar novamente' }).click();
    await gate.getByText('As senhas precisam coincidir.').waitFor();
    assert.equal(await page.evaluate(() => staffAccessTest.requests.length), 1);
    const card = gate.locator('.xrm-staff-card');
    assert.ok(await card.evaluate(element => element.scrollWidth <= element.clientWidth + 1));
    assert.equal(await card.evaluate(element => getComputedStyle(element).backgroundColor), 'rgb(16, 35, 56)');
    await gate.getByLabel('Confirme a nova senha').fill('FrotaTeste4099!');
    await gate.getByRole('button', { name: 'Salvar e entrar novamente' }).click();
    await page.waitForURL(url => url.searchParams.get('staff_password') === 'changed');
    assert.deepEqual(errors, []);
  } finally {
    await page.close();
  }
});

test('expired first access cannot submit a password or load the fleet', async () => {
  const { page } = await open({ expired: true, width: 1240 });
  try {
    await page.getByRole('heading', { name: 'Sua senha temporária expirou' }).waitFor();
    assert.equal(await page.locator('.xrm-staff-gate form').count(), 0);
    assert.equal(await page.locator('.xrm-staff-card').evaluate(element => getComputedStyle(element).backgroundColor), 'rgb(255, 255, 255)');
    assert.deepEqual(await page.evaluate(() => staffAccessTest.requests.map(call => call[0])),
      ['xrmovi_app_access_context']);
  } finally {
    await page.close();
  }
});

test('an existing identity is offered its invitation before company onboarding', async () => {
  const { page } = await open({ invitation: true });
  try {
    const gate = page.getByRole('region', { name: 'Acesso ao XRMOVI' });
    await gate.getByRole('heading', { name: 'Convites para sua conta' }).waitFor();
    assert.equal(await gate.getByText('Frota Exemplo').isVisible(), true);
    await gate.getByRole('button', { name: 'Aceitar convite' }).click();
    await page.waitForFunction(() => staffAccessTest.accepted);
    assert.deepEqual(await page.evaluate(() => staffAccessTest.requests.find(call => call[0] === 'xrmovi_staff_accept_invite')[1]),
      { p_invite: 'invite-a' });
  } finally {
    await page.close();
  }
});
