const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');

let browser;
before(async () => {
  browser = await chromium.launch({ headless: true, executablePath: process.env.CHROMIUM_EXECUTABLE });
});
after(async () => browser?.close());

async function open(tier = 'pro', width = 390) {
  const page = await browser.newPage({ viewport: { width, height: 850 } });
  await page.route('https://team.test/**', route => {
    const pathname = new URL(route.request().url()).pathname;
    if (pathname === '/') return route.fulfill({ contentType: 'text/html', body:
      '<meta name="viewport" content="width=device-width"><link rel="stylesheet" href="staff.css"><body class="fleet-page"><div id="xrm-staff-panel"></div></body>' });
    const files = { '/staff.css': 'text/css', '/staff-panel.js': 'text/javascript' };
    if (!files[pathname]) return route.fulfill({ status: 404 });
    return route.fulfill({ contentType: files[pathname], body: fs.readFileSync(path.join(__dirname, '..', pathname.slice(1))) });
  });
  await page.goto('https://team.test/');
  await page.evaluate(async tier => {
    const { createStaffPanel } = await import('/staff-panel.js');
    const worker = { user_id: 'staff', full_name: 'Ana da Silva', role: 'collaborator', status: 'active',
      email: 'ana@example.test', job_title: 'Operações', can_reissue: true };
    const data = window.team = { calls: [], rows: [worker], upgraded: false };
    const operations = ['view', 'create', 'edit', 'delete'].map(operation => ({ module: 'employees', operation }));
    const company = { id: 'company-a', name: 'Empresa A' };
    const context = { ...company, role: 'owner', tier, permissions: tier === 'free' ? [] : [
      ...operations, { module: 'vehicles', operation: 'view' }, { module: 'employee_presence', operation: 'view' },
      { module: 'activities', operation: 'view' },
    ] };
    const panel = createStaffPanel({
      client: { functions: { invoke: async (_name, { body }) => {
        data.calls.push([body.action, body]);
        return { data: { status: body.action === 'enroll' ? 'created' : 'reissued', temporary_password: 'temporary-test-only',
          expires_at: '2027-01-01T12:00:00Z' } };
      } } },
      rpc: async (name, args) => {
        data.calls.push([name, args]);
        if (name === 'staff_list') return data.rows;
        if (name === 'staff_presence_list') return [{ user_id: worker.user_id, online: true, last_seen_at: '2026-12-03T12:00:00Z' }];
        if (name === 'staff_history') return data.history || [];
        if (name === 'staff_update') worker.full_name = args.p_name;
        if (name === 'staff_set_status') worker.status = args.p_status;
        if (name === 'staff_remove') data.rows = [];
        return true;
      },
      getCompany: () => company, getCompanies: () => [company], getContext: () => context,
      getAccessState: () => ({ usage: { linked_employees: 2 } }), getUserId: () => 'owner',
      onUpgrade: () => { data.upgraded = true; },
    });
    panel.open();
  }, tier);
  return page;
}

test('team history labels operational changes and shows before and after', async () => {
  const page = await open();
  try {
    await page.evaluate(() => {
      team.history = [{ occurred_at: '2026-12-07T12:00:00Z', action: 'work_orders_update',
        before_data: { status: 'aberta' },
        after_data: { status: 'em_execucao', changed_fields: ['status', 'description'] } }];
    });
    await page.getByRole('button', { name: 'Histórico', exact: true }).click();
    const dialog = page.getByRole('dialog');
    await dialog.getByText(/Ordem de serviço atualizada/).click();
    await dialog.getByText('Situação: aberta').waitFor();
    await dialog.getByText(/Campos alterados: Situação, Descrição/).waitFor();
    assert.equal(await page.evaluate(() => team.calls.find(([name]) => name === 'staff_history')[1].p_user), 'staff');
  } finally {
    await page.close();
  }
});

test('mobile team panel filters presence and completes management actions', async () => {
  const page = await open();
  try {
    await page.getByText('Ana da Silva', { exact: true }).waitFor();
    await page.getByLabel('Presença', { exact: true }).selectOption('offline');
    await page.getByText('Nenhum funcionário corresponde à consulta.').waitFor();
    await page.getByLabel('Presença', { exact: true }).selectOption('online');
    await page.getByRole('button', { name: 'Editar', exact: true }).click();
    let modal = page.getByRole('dialog');
    await modal.getByLabel('Nome completo').fill('Ana Atualizada');
    await modal.getByRole('group', { name: 'Veículos', exact: true }).getByRole('checkbox').check();
    await modal.getByRole('button', { name: 'Salvar alterações' }).click();
    await page.getByText('Ana Atualizada', { exact: true }).waitFor();
    await page.getByRole('button', { name: 'Bloquear', exact: true }).click();
    modal = page.getByRole('dialog');
    await modal.getByLabel('Justificativa').fill('Mudança de escala');
    await modal.getByRole('button', { name: 'Bloquear acesso' }).click();
    await page.getByRole('button', { name: 'Desbloquear', exact: true }).waitFor();
    await page.getByRole('button', { name: 'Redefinir senha' }).click();
    await page.getByRole('dialog').getByRole('button', { name: 'Gerar nova senha temporária' }).click();
    await page.getByText('temporary-test-only').waitFor();
    await page.getByRole('dialog').getByRole('button', { name: 'Fechar' }).click();
    assert.equal(await page.getByText('temporary-test-only').count(), 0);
    await page.getByRole('button', { name: 'Remover vínculo' }).click();
    await page.getByRole('dialog').getByLabel('Justificativa').fill('Fim do vínculo');
    await page.getByRole('dialog').getByRole('button', { name: 'Remover vínculo' }).click();
    await page.getByText('Nenhum funcionário corresponde à consulta.').waitFor();
    const changes = await page.evaluate(() => team.calls.filter(([name]) =>
      ['staff_update', 'staff_set_status', 'reissue', 'staff_remove'].includes(name)));
    assert.deepEqual(changes.map(([name]) => name), ['staff_update', 'staff_set_status', 'reissue', 'staff_remove']);
    assert.deepEqual(changes[0][1].p_permissions, [{ module: 'vehicles', operation: 'view' }]);
    assert.ok(await page.locator('#xrm-staff-panel').evaluate(node => node.scrollWidth <= node.clientWidth + 1));
  } finally {
    await page.close();
  }
});

test('new employee password appears once and Free opens the plan offer without loading staff', async () => {
  const paid = await open('pro', 1280);
  const free = await open('free');
  try {
    await paid.getByRole('button', { name: 'Cadastrar funcionário' }).click();
    const form = paid.getByRole('dialog');
    await form.getByLabel('Nome completo').fill('Maria de Teste');
    await form.getByLabel('E-mail de acesso').fill('maria@example.test');
    await form.getByRole('button', { name: 'Cadastrar funcionário' }).click();
    await paid.getByText('temporary-test-only').waitFor();
    await paid.getByRole('dialog').getByRole('button', { name: 'Fechar' }).click();
    assert.equal(await paid.getByText('temporary-test-only').count(), 0);
    await free.getByText('2 vínculos suspensos pelo plano.').waitFor();
    await free.getByRole('button', { name: 'Conhecer o Pro' }).click();
    assert.equal(await free.evaluate(() => team.upgraded), true);
    assert.deepEqual(await free.evaluate(() => team.calls), []);
  } finally {
    await paid.close();
    await free.close();
  }
});
