const views = {
  dashboard: ['overview'], assets: ['vehicles'], mileage: ['mileage', 'oil'],
  maintenance: ['maintenance', 'expenses'], drivers: ['drivers'], documents: ['documents'],
  fuel: ['fuel'], fines: ['fines'], alerts: ['alerts', 'expiry_alerts'],
  history: ['history'], financial: ['financial_reports'], staff: ['employees'],
};
const paid = {
  documents: ['Central de Documentos', 'Organize documentos e comprovantes privados por veículo e motorista.'],
  alerts: ['Alertas da frota', 'Acompanhe vencimentos, manutenção e lembretes operacionais.'],
  financial: ['Relatórios profissionais', 'Analise custos e exporte relatórios gerenciais em PDF e Excel.'],
  qr: ['Quilometragem por QR Code', 'Permita que motoristas enviem leituras pelo celular para conferência do gestor.'],
  vehicles: ['Limite de veículos do plano Free', 'O plano Free inclui até 3 veículos ativos. Escolha o Pro para ampliar a frota.'],
  drivers: ['Limite de motoristas do plano Free', 'O plano Free inclui até 3 motoristas ativos. Conheça o Pro para ampliar a equipe de motoristas.'],
};

export function entitled(context, module, operation = 'view') {
  return context == null || (context.status === 'active' && context.permissions?.some(
    item => item.module === module && item.operation === operation));
}

export function fleetViewAccess(context, name) {
  if (!context) return 'allowed';
  if (name === 'subscription') return context.role === 'owner' ? 'allowed' : 'hidden';
  if (context.tier === 'free' && context.role === 'owner' && ['documents','alerts','financial'].includes(name)) return 'pro';
  if (context.tier === 'free' && context.role === 'owner' && name === 'staff') return 'allowed';
  return views[name]?.some(module => entitled(context, module)) ? 'allowed' : 'hidden';
}

export function allowedFleetView(context, name) {
  if (fleetViewAccess(context, name) !== 'hidden') return name;
  return Object.keys(views).find(view => fleetViewAccess(context, view) === 'allowed') || 'access-empty';
}

export function showFeatureOffer(feature, upgrade) {
  const offer = document.getElementById('view-pro-offer');
  if (!offer || !paid[feature]) return;
  const [title, detail] = paid[feature];
  offer.querySelector('h2').textContent = title;
  offer.querySelector('p').textContent = detail;
  offer.querySelector('button').onclick = upgrade;
  for (const view of document.querySelectorAll('.fleet-view')) view.classList.add('hidden');
  offer.classList.remove('hidden');
  offer.querySelector('h2').focus({ preventScroll: true });
}

export function renderFleetAccess(context, view, upgrade) {
  const status = fleetViewAccess(context, view);
  for (const node of document.querySelectorAll('.fleet-main-nav [data-view], #fleet-mobile-view option')) {
    const name = node.dataset.view || node.value;
    if (!name) continue;
    const access = fleetViewAccess(context, name);
    const restricted = access === 'hidden' || (name === 'staff' && !context);
    node.hidden = restricted;
    node.classList.toggle('xrm-feature-pro', access === 'pro' || (name === 'staff' && context?.tier === 'free'));
  }
  if (status === 'pro') showFeatureOffer(view, upgrade);
}
