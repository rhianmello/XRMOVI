const modules = {
  overview: 'Visão geral', management_dashboard: 'Dashboard gerencial', vehicles: 'Veículos',
  drivers: 'Motoristas', mileage: 'Quilometragem', oil: 'Troca de óleo', fuel: 'Abastecimentos',
  maintenance: 'Manutenção', work_orders: 'Ordens de serviço', expenses: 'Despesas', contracts: 'Contratos',
  fines: 'Multas', documents: 'Central de documentos', attachments: 'Anexos', alerts: 'Alertas de manutenção',
  expiry_alerts: 'Alertas de vencimento', notifications: 'Notificações', history: 'Histórico',
  activities: 'Auditoria de alterações', financial_reports: 'Relatórios financeiros', pdf_reports: 'Relatórios PDF',
  pdf_photos: 'PDF com fotos', excel_reports: 'Excel gerencial', simple_export: 'Exportação simples',
  qr: 'QR Code', approvals: 'Aprovações', driver_submissions: 'Envios de motoristas',
  employees: 'Usuários e permissões', employee_presence: 'Presença da equipe', advanced_filters: 'Filtros avançados',
  advanced_indicators: 'Indicadores avançados', vehicle_ranking: 'Ranking de veículos', cost_per_km: 'Custo por KM',
  bulk_operations: 'Operações em lote', company_branding: 'Identidade visual', fuel_quality: 'Qualidade dos abastecimentos',
  fleet_assistant: 'Assistente da frota', automations: 'Automações', company_settings: 'Dados da empresa',
  stock_management: 'Estoque', operations_checklist: 'Modelos de checklist', checklist_responses: 'Respostas de checklist',
  fleet_inspections: 'Inspeções', operations_registry: 'Cadastros operacionais',
};
const operations = { view: 'Consultar', create: 'Cadastrar', edit: 'Editar', delete: 'Remover', approve: 'Aprovar e rejeitar', export: 'Exportar' };
const roles = { administrator: 'Administrador', collaborator: 'Colaborador' };
const states = { active: 'Ativo', blocked: 'Bloqueado', first: 'Primeiro acesso', expired: 'Senha expirada' };
const actions = {
  staff_access_changed: 'Permissões alteradas', staff_profile_changed: 'Cadastro atualizado',
  staff_removed: 'Vínculo removido', staff_status_changed: 'Situação alterada',
  staff_invited: 'Convite criado', staff_enrolled: 'Funcionário vinculado',
  staff_password_reissued: 'Senha temporária redefinida',
  staff_password_changed: 'Primeiro acesso concluído',
  work_orders_insert: 'Ordem de serviço cadastrada', work_orders_update: 'Ordem de serviço atualizada',
  operations_records_insert: 'Registro operacional cadastrado', operations_records_update: 'Registro operacional atualizado',
  stock_movements_insert: 'Movimentação de estoque registrada',
  checklist_items_insert: 'Item de checklist cadastrado', checklist_answers_insert: 'Resposta de checklist registrada',
};
const showDate = value => value ? new Intl.DateTimeFormat('pt-BR', {
  dateStyle: 'short', timeStyle: 'short',
}).format(new Date(value)) : 'Sem registro';
const key = ({ module, operation }) => module + ':' + operation;
const has = (context, module, operation) => context?.permissions?.some(item => item.module === module && item.operation === operation);
const statusOf = row => row.status === 'blocked' ? 'blocked' : row.temporary_expired ? 'expired'
  : row.password_change_required ? 'first' : 'active';
const fold = value => String(value || '').normalize('NFD').replace(/\p{Diacritic}/gu, '').toLowerCase();

function element(tag, text, className) {
  const node = document.createElement(tag);
  if (text != null) node.textContent = text;
  if (className) node.className = className;
  return node;
}
function button(text, handler, primary = false) {
  const node = element('button', text, 'fleet-button' + (primary ? ' primary' : ''));
  node.type = 'button';
  node.onclick = handler;
  return node;
}
function setOptions(select, values) {
  select.replaceChildren(...values.map(([value, label]) => {
    const option = element('option', label);
    option.value = value;
    return option;
  }));
}

export function createStaffPanel({ client, rpc, getCompany, getContext, getCompanies, getAccessState, getUserId, onUpgrade }) {
  const root = document.getElementById('xrm-staff-panel');
  let panelCompany;
  let lastActive;
  let rows = [];
  let presence = new Map();
  let request = 0;
  let drawer;
  let notices;
  let tables;
  let filters;

  async function invoke(body) {
    const { data, error } = await client.functions.invoke('xrmovi-staff-access', { body });
    if (!error) return data;
    const details = error.context instanceof Response ? await error.context.clone().json().catch(() => null) : null;
    throw new Error(details?.error || 'A operação de equipe ficou indisponível.');
  }

  function dialog(title) {
    drawer?.close();
    const modal = element('dialog', null, 'xrm-staff-dialog');
    modal.setAttribute('aria-label', title);
    const header = element('header', null, 'xrm-staff-dialog-header');
    const clearSecret = () => modal.querySelector('.xrm-staff-secret')?.replaceChildren();
    header.append(element('h2', title), button('Fechar', () => {
      clearSecret();
      modal.close();
    }));
    modal.addEventListener('cancel', clearSecret);
    modal.append(header);
    document.body.append(modal);
    drawer = modal;
    modal.addEventListener('close', () => {
      if (drawer === modal) drawer = null;
      modal.replaceChildren();
      modal.remove();
    }, { once: true });
    modal.showModal();
    return modal;
  }

  function shareCredential(result, email) {
    const modal = dialog('Senha temporária');
    modal.append(element('p', 'Envie ao funcionário por um canal seguro. A senha será exibida apenas nesta janela.'),
      element('p', email, 'xrm-staff-email'), element('p', 'Válida até ' + showDate(result.expires_at) + '.'));
    const secret = element('code', result.temporary_password, 'xrm-staff-secret');
    const status = element('p', '', 'xrm-staff-message');
    status.setAttribute('role', 'status');
    modal.append(secret, button('Copiar senha temporária', async () => {
      try {
        await navigator.clipboard.writeText(secret.textContent);
        status.textContent = 'Senha copiada.';
      } catch {
        status.textContent = 'Selecione a senha para copiar manualmente.';
      }
    }, true), status);
  }

  function attachPermissions(form, role, context, initial) {
    const field = element('fieldset', null, 'xrm-staff-permissions');
    field.append(element('legend', 'Permissões por módulo'));
    const selected = new Set(initial.map(key));
    const list = element('div', null, 'xrm-staff-permission-list');
    const summary = element('p');
    const available = () => (context?.permissions || []).filter(entry => role.value !== 'collaborator' || entry.module !== 'employees');
    function updateSummary() {
      const enabled = available().filter(entry => selected.has(key(entry)));
      summary.textContent = enabled.length + ' permissões em ' + new Set(enabled.map(entry => entry.module)).size + ' módulos.';
    }
    function render() {
      const groups = new Map();
      for (const entry of available()) {
        if (!groups.has(entry.module)) groups.set(entry.module, []);
        groups.get(entry.module).push(entry);
      }
      list.replaceChildren();
      for (const [module, permissions] of groups) {
        const group = element('fieldset', null, 'xrm-staff-permission-group');
        group.append(element('legend', modules[module] || module));
        for (const entry of permissions) {
          const label = element('label');
          const input = element('input');
          input.type = 'checkbox';
          input.checked = selected.has(key(entry));
          input.onchange = () => {
            if (input.checked) selected.add(key(entry)); else selected.delete(key(entry));
            updateSummary();
          };
          label.append(input, element('span', operations[entry.operation] || entry.operation));
          group.append(label);
        }
        list.append(group);
      }
      updateSummary();
    }
    const controls = element('div', null, 'xrm-staff-row');
    controls.append(button('Selecionar todas', () => {
      for (const entry of available()) selected.add(key(entry));
      render();
    }), button('Limpar permissões', () => { selected.clear(); render(); }));
    field.append(controls, summary, list);
    form.append(field);
    role.addEventListener('change', render);
    render();
    return () => available().filter(entry => selected.has(key(entry)));
  }

  async function refresh() {
    const cid = panelCompany;
    const context = getContext(cid);
    const serial = ++request;
    if (!cid || !has(context, 'employees', 'view') || !tables) return;
    notices.textContent = 'Consultando a equipe…';
    try {
      const [team, observed] = await Promise.all([
        rpc('staff_list', { cid }),
        has(context, 'employee_presence', 'view')
          ? rpc('staff_presence_list', { p_company: cid }).catch(() => null) : null,
      ]);
      if (serial !== request || panelCompany !== cid) return;
      rows = Array.isArray(team) ? team : [];
      presence = new Map((observed || []).map(item => [item.user_id, item]));
      notices.textContent = observed === null && has(context, 'employee_presence', 'view')
        ? 'Não foi possível atualizar a presença.' : '';
      renderTable();
    } catch (error) {
      if (serial !== request) return;
      rows = [];
      presence.clear();
      notices.textContent = error.message || 'Não foi possível carregar a equipe.';
      renderTable();
    }
  }

  function editor(row) {
    const cid = panelCompany;
    const context = getContext(cid);
    const modal = dialog(row ? 'Editar funcionário' : 'Cadastrar funcionário');
    const form = element('form', null, 'xrm-staff-form');
    form.innerHTML = `<p class="xrm-staff-company"></p>
      <label>Nome completo <input name="full_name" required minlength="2" maxlength="160"></label>
      <label>E-mail de acesso <input name="email" type="email" required maxlength="254" autocomplete="off"></label>
      <label>Cargo ou função <input name="job_title" maxlength="120"></label>
      <label>Perfil de acesso <select name="role"></select></label>
      <label class="xrm-staff-status-edit">Situação <select name="status"><option value="active">Ativo</option><option value="blocked">Bloqueado</option></select></label>`;
    form.querySelector('.xrm-staff-company').textContent = getCompanies().find(company => company.id === cid)?.name || '';
    const { full_name: fullName, email, job_title: jobTitle, role, status } = form.elements;
    setOptions(role, Object.entries(roles).filter(([value]) => context.role === 'owner' || value !== 'administrator'));
    role.value = row?.role || 'collaborator';
    if (row) {
      fullName.value = row.full_name;
      email.value = row.email;
      email.readOnly = true;
      jobTitle.value = row.job_title || '';
      status.closest('label').hidden = true;
    }
    const permissions = attachPermissions(form, role, context, row?.permissions || []);
    const message = element('p', '', 'xrm-staff-message');
    message.setAttribute('role', 'status');
    const save = element('button', row ? 'Salvar alterações' : 'Cadastrar funcionário', 'fleet-button primary');
    save.type = 'submit';
    form.append(message, save);
    modal.append(form);
    form.onsubmit = async event => {
      event.preventDefault();
      save.disabled = true;
      const address = email.value.trim();
      try {
        const profile = {
          full_name: fullName.value.trim(), job_title: jobTitle.value.trim() || null,
          role: role.value, permissions: permissions(),
        };
        if (row) {
          await rpc('staff_update', { cid, p_user: row.user_id, p_name: profile.full_name,
            p_job_title: profile.job_title, p_role: profile.role, p_permissions: profile.permissions });
          modal.close();
          await refresh();
        } else {
          const result = await invoke({ action: 'enroll', company_id: cid, email: address,
            status: status.value, ...profile });
          modal.close();
          if (result?.status === 'created' && result.temporary_password) shareCredential(result, address);
          await refresh();
          if (result?.status === 'acceptance_required') notices.textContent =
            'Convite pendente. O titular pode aceitá-lo ao entrar com o e-mail informado.';
        }
      } catch (error) {
        message.textContent = error.message;
      } finally {
        save.disabled = false;
      }
    };
  }

  function changeStatus(row, action) {
    const cid = panelCompany;
    const labels = { block: 'Bloquear acesso', unblock: 'Desbloquear acesso', remove: 'Remover vínculo', reissue: 'Gerar nova senha temporária' };
    const modal = dialog(labels[action]);
    modal.append(element('p', row.full_name + ' · ' + row.email));
    const form = element('form', null, 'xrm-staff-form');
    const message = element('p', '', 'xrm-staff-message');
    message.setAttribute('role', 'status');
    if (action !== 'reissue') {
      const label = element('label', 'Justificativa');
      const input = element('textarea');
      input.name = 'reason';
      input.minLength = 4;
      input.maxLength = 500;
      input.required = true;
      label.append(input);
      form.append(label);
    } else {
      form.append(element('p', 'As sessões anteriores serão encerradas e o funcionário precisará definir outra senha.'));
    }
    const submit = element('button', labels[action], 'fleet-button primary');
    submit.type = 'submit';
    form.append(message, submit);
    modal.append(form);
    form.onsubmit = async event => {
      event.preventDefault();
      submit.disabled = true;
      try {
        const target = { cid, p_user: row.user_id };
        if (action === 'reissue') {
          const result = await invoke({ action: 'reissue', company_id: cid, user_id: row.user_id });
          modal.close();
          if (!result?.temporary_password) throw new Error('A redefinição não retornou a credencial temporária.');
          shareCredential(result, row.email);
        } else {
          const reason = form.elements.reason.value.trim();
          if (action === 'remove') await rpc('staff_remove', { ...target, p_reason: reason });
          else await rpc('staff_set_status', { ...target, p_status: action === 'block' ? 'blocked' : 'active', p_reason: reason });
          modal.close();
        }
        await refresh();
      } catch (error) {
        message.textContent = error.message;
      } finally {
        submit.disabled = false;
      }
    };
  }

  async function history(row) {
    const modal = dialog('Histórico de alterações');
    const detail = element('div', 'Consultando histórico…');
    modal.append(detail);
    try {
      const entries = await rpc('staff_history', { cid: panelCompany, p_user: row?.user_id || null });
      detail.replaceChildren();
      for (const record of entries || []) {
        const item = element('details', null, 'xrm-staff-event');
        item.append(element('summary', showDate(record.occurred_at) + ' · ' + (actions[record.action] || 'Alteração de equipe')));
        if (record.reason) item.append(element('p', record.reason));
        for (const [label, data] of [['Antes', record.before_data], ['Depois', record.after_data]]) {
          if (!data) continue;
          const formatted = Object.entries(data).map(([field, value]) => {
            if (field === 'permissions') return 'Permissões: ' + (value || []).map(entry =>
              (modules[entry.module] || entry.module) + ' · ' + (operations[entry.operation] || entry.operation)).join(', ');
            const names = {
              full_name: 'Nome', job_title: 'Cargo', role: 'Perfil', status: 'Situação', id: 'Registro',
              module: 'Módulo', category: 'Categoria', priority: 'Prioridade', quantity: 'Quantidade',
              min_quantity: 'Quantidade mínima', unit: 'Unidade', kind: 'Tipo', result: 'Resultado',
              due_date: 'Prazo', completed_at: 'Conclusão', estimated_cost: 'Custo previsto',
              actual_cost: 'Custo realizado', cost: 'Custo', changed_fields: 'Campos alterados',
              title: 'Título', description: 'Descrição', location: 'Local', assigned_to: 'Responsável',
              vehicle_id: 'Veículo', linked_order_id: 'Ordem vinculada', code: 'Código',
            };
            const formatted = field==='changed_fields' ? value.map(name=>names[name]||name).join(', ') : value;
            return (names[field] || field) + ': ' + (roles[value] || states[value] || (formatted ?? '—'));
          });
          item.append(element('strong', label), element('p', formatted.join(' | ')));
        }
        detail.append(item);
      }
      if (!detail.children.length) detail.textContent = 'Nenhuma alteração registrada.';
    } catch (error) {
      detail.textContent = error.message || 'Histórico indisponível.';
    }
  }

  function renderTable() {
    if (!tables) return;
    const context = getContext(panelCompany);
    const tracksPresence = has(context, 'employee_presence', 'view');
    const companyName = getCompanies().find(company => company.id === panelCompany)?.name || 'Empresa';
    const set = new Set((context?.permissions || []).map(key));
    const filtersState = Object.fromEntries(new FormData(filters));
    const metrics = [['Total', rows.length], ['Ativos', rows.filter(row => row.status === 'active').length],
      ['Bloqueados', rows.filter(row => row.status === 'blocked').length],
      ['Primeiro acesso', rows.filter(row => row.password_change_required).length], ['Suspensos pelo plano', 0]];
    if (tracksPresence) {
      const online = rows.filter(row => presence.get(row.user_id)?.online).length;
      metrics.splice(1, 0, ['Online', presence.size ? online : '—'], ['Offline', presence.size ? rows.length - online : '—']);
    }
    const stats = element('div', null, 'xrm-staff-stats');
    for (const [label, value] of metrics) {
      const item = element('div');
      item.append(element('span', label), element('strong', value));
      stats.append(item);
    }
    const table = element('table', null, 'xrm-staff-table');
    const headings = ['Funcionário', 'Cargo', 'Empresa', 'Perfil', 'Situação', 'Presença', 'Cadastro', 'Último acesso', 'Ações'];
    const head = table.createTHead().insertRow();
    for (const label of headings) {
      const title = element('th', label);
      title.scope = 'col';
      head.append(title);
    }
    const body = table.createTBody();
    for (const row of rows) {
      const status = statusOf(row);
      const observed = presence.get(row.user_id);
      const online = observed ? (observed.online ? 'online' : 'offline') : '';
      if (!fold([row.full_name, row.email, row.job_title].join(' ')).includes(fold(filtersState.q))
        || (filtersState.status && filtersState.status !== status)
        || (filtersState.role && filtersState.role !== row.role)
        || (filtersState.presence && filtersState.presence !== online)) continue;
      const tr = body.insertRow();
      const cells = headings.map(label => {
        const cell = tr.insertCell();
        cell.dataset.label = label;
        return cell;
      });
      cells[0].append(element('strong', row.full_name), element('small', row.email));
      for (const [index, value] of [[1, row.job_title || '—'], [2, companyName], [3, roles[row.role]], [6, showDate(row.created_at)], [7, showDate(observed?.last_seen_at)]]) {
        cells[index].textContent = value;
      }
      cells[4].append(element('span', states[status], 'xrm-staff-badge ' + status));
      cells[5].append(element('span', online === 'online' ? 'Online' : online === 'offline' ? 'Offline' : '—', 'xrm-staff-badge ' + online));
      const manageable = row.user_id !== getUserId() && (context.role === 'owner'
        || (row.role !== 'administrator' && (row.permissions || []).every(entry => set.has(key(entry)))));
      if (manageable && has(context, 'employees', 'edit')) {
        cells[8].append(button('Editar', () => editor(row)),
          button(row.status === 'blocked' ? 'Desbloquear' : 'Bloquear', () => changeStatus(row, row.status === 'blocked' ? 'unblock' : 'block')));
        if (row.can_reissue) cells[8].append(button('Redefinir senha', () => changeStatus(row, 'reissue')));
      }
      if (manageable && has(context, 'employees', 'delete')) cells[8].append(button('Remover vínculo', () => changeStatus(row, 'remove')));
      if (has(context, 'activities', 'view')) cells[8].append(button('Histórico', () => void history(row)));
      if (!cells[8].children.length) cells[8].textContent = '—';
    }
    const wrapper = element('div', null, 'xrm-staff-table-wrap');
    wrapper.append(table);
    tables.replaceChildren(stats, body.rows.length ? wrapper : element('p', 'Nenhum funcionário corresponde à consulta.'));
  }

  function open() {
    if (!root) return;
    drawer?.close();
    const active = getCompany();
    if (!active) return;
    const context = getContext(active.id);
    request++;
    root.replaceChildren();
    if (!has(context, 'employees', 'view')) {
      panelCompany = null;
      tables = null;
      root.append(element('p', context?.tier === 'free' ? 'Gerencie os acessos da equipe e acompanhe a presença no plano Pro.'
        : 'Este vínculo não tem permissão para consultar a equipe.'));
      if (context?.tier === 'free' && context.role === 'owner') {
        const suspended = getAccessState()?.usage?.linked_employees || 0;
        if (suspended) root.append(element('p', suspended + ' vínculos suspensos pelo plano.'));
        root.append(button('Conhecer o Pro', onUpgrade, true));
      }
      return;
    }
    const permittedCompanies = getCompanies().filter(company => has(getContext(company.id), 'employees', 'view'));
    if (lastActive !== active.id || !permittedCompanies.some(company => company.id === panelCompany)) panelCompany = active.id;
    lastActive = active.id;
    rows = [];
    presence = new Map();
    const scope = element('div', null, 'xrm-staff-row');
    const scopeLabel = element('label', 'Empresa');
    const select = element('select');
    setOptions(select, permittedCompanies.map(company => [company.id, company.name]));
    select.value = panelCompany;
    select.onchange = () => { panelCompany = select.value; open(); };
    scopeLabel.append(select);
    scope.append(scopeLabel);
    const selected = getContext(panelCompany);
    if (has(selected, 'employees', 'create')) scope.append(button('Cadastrar funcionário', () => editor(null), true));
    if (has(selected, 'activities', 'view')) scope.append(button('Histórico da equipe', () => void history()));
    scope.append(button('Atualizar', () => void refresh()));
    filters = element('form', null, 'xrm-staff-row xrm-staff-filters');
    filters.onsubmit = event => event.preventDefault();
    filters.innerHTML = `<label>Buscar funcionário <input type="search" name="q" placeholder="Nome, e-mail ou cargo"></label>
      <label>Situação <select name="status" aria-label="Situação"></select></label>
      <label>Perfil <select name="role" aria-label="Perfil"></select></label>
      <label>Presença <select name="presence" aria-label="Presença"></select></label>`;
    setOptions(filters.elements.status, [['', 'Todas'], ...Object.entries(states)]);
    setOptions(filters.elements.role, [['', 'Todos'], ...Object.entries(roles)]);
    setOptions(filters.elements.presence, [['', 'Todas'], ['online', 'Online'], ['offline', 'Offline']]);
    filters.elements.presence.disabled = !has(selected, 'employee_presence', 'view');
    filters.addEventListener('input', renderTable);
    notices = element('p', '', 'xrm-staff-message');
    notices.setAttribute('role', 'status');
    tables = element('div');
    root.append(scope, filters, notices, tables);
    if (has(selected, 'employee_presence', 'view')) root.append(element('p',
      'A presença é estimada pela atividade no painel nos últimos cinco minutos.', 'xrm-staff-intro'));
    void refresh();
  }

  return { open, refresh, close: () => {
    request++;
    drawer?.close();
    tables = null;
    root?.replaceChildren();
  } };
}
