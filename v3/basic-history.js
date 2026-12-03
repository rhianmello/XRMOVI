const labels = { fuel: 'Abastecimento', maintenance: 'Manutenção', expenses: 'Despesa',
  mileage: 'Quilometragem', oil: 'Troca de óleo', fines: 'Multa' };
const money = new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' });
const csvCell = value => {
  const text = String(value ?? '');
  const safe = typeof value === 'string' && /^[\s]*[=+@\-]|^[\t\r\n]/.test(text) ? "'" + text : text;
  return '"' + safe.replaceAll('"', '""') + '"';
};

export function setupBasicHistory({ rpc, getCompany, hasExport, notify }) {
  const form = document.getElementById('history-filters');
  const root = document.getElementById('history-content');
  const more = document.getElementById('xrm-basic-history-more');
  const download = document.getElementById('xrm-basic-history-export');
  const count = document.getElementById('history-count');
  const vehicle = form.elements.vehicle;
  let rows = [];
  let serial = 0;
  let cursor = null;
  let active = false;

  function args(exporting, next = null) {
    const kind = form.elements.kind.value;
    return {
      cid: getCompany()?.id, p_from: form.elements.from.value || null, p_to: form.elements.to.value || null,
      p_kind: kind === 'expense' ? 'expenses' : kind || null, p_vehicle: vehicle.value || null,
      p_before: next?.date || null, p_before_kind: next?.kind || null, p_before_id: next?.id || null,
      p_export: exporting,
    };
  }

  async function show(append = false) {
    if (!active) return;
    const version = ++serial;
    const query = args(false, append ? cursor : null);
    if (!append) rows = [];
    more.disabled = true;
    try {
      const page = await rpc('basic_history', query);
      if (version !== serial || query.cid !== getCompany()?.id) return;
      rows.push(...(page.records || []));
      cursor = page.next_cursor;
      root.replaceChildren(...rows.map(row => {
        const line = document.createElement('p');
        line.textContent = [row.event_date, row.plate, labels[row.kind], row.description,
          row.amount == null ? null : money.format(row.amount), row.meter == null ? null : row.meter + ' km']
          .filter(Boolean).join(' · ');
        return line;
      }));
      if (!rows.length) root.textContent = 'Nenhum registro no período e nos filtros selecionados.';
      count.textContent = String(rows.length);
      more.hidden = !cursor;
    } catch (error) {
      if (version === serial) notify('Não foi possível consultar o histórico. ' + error.message);
    } finally {
      if (version === serial) more.disabled = false;
    }
  }

  download.onclick = async () => {
    if (!active || !hasExport()) return;
    const query = args(true);
    const entries = [['Data', 'Veículo', 'Tipo', 'Descrição', 'Valor (R$)', 'Hodômetro', 'Quantidade', 'Observações']];
    download.disabled = true;
    try {
      let next;
      do {
        const page = await rpc('basic_history', query);
        if (!active || query.cid !== getCompany()?.id || !hasExport()) return;
        for (const row of page.records || []) entries.push([row.event_date, row.plate, labels[row.kind],
          row.description, row.amount, row.meter, row.units, row.notes]);
        next = page.next_cursor;
        if (next) Object.assign(query, { p_before: next.date, p_before_kind: next.kind, p_before_id: next.id });
      } while (next);
      const blob = new Blob(['\uFEFF', entries.map(row => row.map(csvCell).join(';')).join('\r\n')], { type: 'text/csv;charset=utf-8' });
      const url = URL.createObjectURL(blob);
      const anchor = document.createElement('a');
      anchor.href = url;
      anchor.download = 'xrmovi-historico.csv';
      document.body.append(anchor);
      anchor.click();
      anchor.remove();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    } catch (error) {
      notify('Não foi possível exportar. ' + error.message);
    } finally {
      download.disabled = false;
    }
  };
  more.onclick = () => void show(true);

  return {
    open(vehicles) {
      active = true;
      const previous = vehicle.value;
      vehicle.replaceChildren(new Option('Todos', ''), ...vehicles.map(record => new Option(record.plate, record.id)));
      vehicle.value = vehicles.some(record => record.id === previous) ? previous : '';
      download.hidden = !hasExport();
      more.hidden = true;
      void show();
    },
    close() { active = false; serial++; cursor = null; download.hidden = more.hidden = true; },
    refresh: show,
  };
}
