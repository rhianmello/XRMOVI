import { entitled } from './freemium-access.js?v=20261207-1';

export async function operationalCompanies(rpc, user) {
  const managed = Boolean(user.app_metadata?.xrmovi_staff_managed_company_id);
  let context;
  try {
    context = await rpc('app_access_context');
  } catch (error) {
    if (managed || error.code !== 'PGRST202') throw error;
    const companies = await rpc('my_companies') || [];
    return companies.map(company => ({ ...company, legacy: true }));
  }
  if (!context?.credentials || !Array.isArray(context.companies)) {
    throw new Error('O acesso da conta está indisponível.');
  }
  if (context.credentials.password_change_required || (managed && context.credentials.ready !== true)) {
    location.replace('./');
    return [];
  }
  return context.companies;
}

export function operationalGrant(company, module, operation = 'view') {
  if (!company) return false;
  if (company.legacy) return operation === 'view' || ['owner', 'manager'].includes(company.role);
  return Boolean(entitled(company, module, operation));
}

export function operationalDenial(node, company) {
  node.textContent = 'Sua conta não tem acesso a este módulo.';
  if (company?.role !== 'owner' || company.tier !== 'free' || company.status !== 'active') return;
  node.textContent = 'Este módulo está disponível no Pro. ';
  const link = document.createElement('a');
  link.href = './#subscription';
  link.textContent = 'Conhecer o Pro em Minha assinatura';
  node.append(link);
}
