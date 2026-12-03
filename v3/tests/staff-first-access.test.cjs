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

async function open({ expired = false, invitation = false, free = false, width = 390, dark = false } = {}) {
  const page = await browser.newPage({ viewport: { width, height: 840 }, serviceWorkers: 'block',
    colorScheme: dark ? 'dark' : 'light' });
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.addInitScript(({ expired, invitation, free }) => {
    const app = window.staffAccessTest = { requests: [], accepted: false, signOut: false };
    const company = { id: 'company-a', name: 'Frota Free de teste', role: 'owner', tier: 'free', status: 'active',
      permissions: ['overview','vehicles','drivers','fuel','maintenance','history','mileage','oil','expenses','fines']
        .map(module => ({ module, operation: 'view' })).concat([{ module: 'simple_export', operation: 'export' }]) };
    const effective = { allowed: true, tier: 'free', access_state: 'free', status: 'pending', trial_used: false,
      limits: { companies: 1, vehicles: 3, drivers: 3, employees: 0 },
      usage: { companies: 1, vehicles: 1, drivers: 0, employees: 0, stored_vehicles: 1 } };
    app.client = {
      auth: {
        getUser: async () => ({ data: { user: { email: 'staff@example.test',
          app_metadata: invitation || free ? {} : { xrmovi_staff_managed_company_id: 'company-a' } } } }),
        signOut: async () => { app.signOut = true; return {}; },
      },
      rpc: async (name, args) => {
        app.requests.push([name, args]);
        if (name === 'xrmovi_app_access_context') return { data: { credentials: {
          ready: invitation || free, password_change_required: !invitation && !free, expired,
        }, companies: free ? [company] : [] } };
        if (name === 'xrmovi_my_companies') return { data: free ? [company] : [] };
        if (name === 'xrmovi_access_status') return { data: effective };
        if (name === 'xrmovi_account_overview') return { data: { effective_access: effective, owner: true,
          plan: 'XRMOVI Pro', plan_code: 'freemium_pro_5', vehicle_limit: 5, status: 'pending', price_brl: 29.9,
          companies: [{ ...company, vehicles: 1, users: 1, contracts: 0 }] } };
        if (name === 'xrmovi_subscription_history') return { data: { events: [{ kind: args.p_offset ? 'trial_started' : 'pix_confirmed',
          occurred_at: '2026-12-01T12:00:00Z', amount_brl: args.p_offset ? null : 29.9 }], has_more: !args.p_offset } };
        if (name === 'xrmovi_basic_history') return { data: { records: [{ id: 'h1', kind: 'fuel',
          event_date: '2026-12-03', plate: 'TEST001', amount: 120, description: 'Abastecimento local' }], next_cursor: null } };
        if (name === 'xrmovi_my_vehicles') return { data: [{ id: 'v1', plate: 'TEST001', status: 'Ativo' }] };
        if (name === 'xrmovi_mileage_dashboard') return { data: { vehicles: [], pending: [] } };
        if (free && name === 'xrmovi_staff_my_invites') return { data: [] };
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
  }, { expired, invitation, free });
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

test('Free opens records and displays Pro benefits with accessible billing cards in both themes', async () => {
  for (const dark of [false, true]) {
    const { page } = await open({ free: true, dark });
    try {
      await page.waitForFunction(() => document.body.dataset.xrmTier === 'free', undefined, { timeout: 5000 }).catch(async error => {
        throw new Error(error.message + ' ' + JSON.stringify(await page.evaluate(() => ({
          requests: staffAccessTest.requests.map(call => call[0]), login: document.querySelector('#v3login')?.textContent,
        }))));
      });
      const menu = page.getByRole('button', { name: 'Abrir menu de ações e módulos' });
      await menu.click();
      await page.locator('.xrm-mobile-more-links [data-mobile-view="financial"]').click();
      await page.getByRole('heading', { name: 'Relatórios profissionais' }).waitFor();
      assert.equal(await page.locator('#view-financial').isVisible(), false);
      await page.getByRole('button', { name: 'Conhecer o Pro', exact: true }).click();
      await page.getByText('Gratuito permanente', { exact: true }).waitFor();
      await page.getByText('R$ 0', { exact: true }).waitFor();
      const colors = await page.locator('#xrm-bill-quotas .xrm-quota').first().evaluate(card =>
        [getComputedStyle(card).backgroundColor, getComputedStyle(card.querySelector('small')).color]);
      const luminance = color => color.match(/\d+/g).slice(0, 3).map(Number)
        .map(channel => channel / 255).map(value => value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4)
        .reduce((sum, value, i) => sum + value * [0.2126, 0.7152, 0.0722][i], 0);
      const [lo, hi] = colors.map(luminance).sort((a, b) => a - b);
      assert.ok((hi + 0.05) / (lo + 0.05) >= 4.5);
      await menu.click();
      await page.locator('.xrm-mobile-more-links [data-mobile-view="history"]').click();
      await page.getByText(/Abastecimento local/).waitFor();
      assert.equal(await page.getByRole('button', { name: 'Baixar CSV dos registros' }).isVisible(), true);
      const calls = await page.evaluate(() => staffAccessTest.requests.map(call => call[0]));
      for (const premium of ['xrmovi_cost_report', 'xrmovi_financial_intelligence', 'xrmovi_company_document_catalog']) {
        assert.ok(!calls.includes(premium), premium + ' was requested on Free');
      }
    } finally {
      await page.close();
    }
  }
});

test('subscription history loads on demand and changes pages on mobile', async () => {
  const { page, errors } = await open({ free: true, dark: true });
  try {
    await page.waitForFunction(() => document.body.dataset.xrmTier === 'free');
    await page.getByRole('button', { name: 'Abrir menu de ações e módulos' }).click();
    await page.locator('.xrm-mobile-more-links [data-mobile-view="subscription"]').click();
    await page.getByText('Gratuito permanente', { exact: true }).waitFor();
    assert.equal(await page.evaluate(() => staffAccessTest.requests.some(([name]) => name === 'xrmovi_subscription_history')), false);
    await page.getByText('Histórico da assinatura', { exact: true }).click();
    await page.getByText('Pagamento Pix confirmado', { exact: true }).waitFor();
    await page.getByRole('button', { name: 'Mais antigos' }).click();
    await page.getByText('Teste Pro iniciado', { exact: true }).waitFor();
    await page.getByRole('button', { name: 'Mais recentes' }).click();
    await page.getByText('Pagamento Pix confirmado', { exact: true }).waitFor();
    assert.deepEqual(await page.evaluate(() => staffAccessTest.requests
      .filter(([name]) => name === 'xrmovi_subscription_history').map(([, args]) => args.p_offset)), [0, 20, 0]);
    assert.deepEqual(errors, []);
  } finally {
    await page.close();
  }
});
