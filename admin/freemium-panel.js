const filterOptions = {
  days: [['30','30 dias'],['7','7 dias'],['90','90 dias']],
  tier: [['','Todos os planos'],['free','Free'],['pro','Pro']],
  state: [['','Todas as situações'],['free','Free'],['trial','Em teste'],['paid','Pago'],
    ['exempt','Isento'],['canceled','Cancelado'],['delinquent','Inadimplente'],['blocked','Bloqueado']],
  classification: [['','Todos os tipos'],['external','Cliente externo'],['internal','Interno'],
    ['homologation','Homologação'],['unclassified','A classificar']],
  recent: [['','Qualquer atividade'],['1','Hoje'],['7','Últimos 7 dias'],['30','Últimos 30 dias']],
};
const featureNames = {
  financial:'Relatórios profissionais',alerts:'Alertas',documents:'Documentos',staff:'Usuários e Permissões',
  qr:'Quilometragem por QR Code',vehicles:'Limite de veículos',drivers:'Limite de motoristas',
};
const metrics = {
  registered_people:'Cadastros no período',accounts:'Contas',free:'Contas Free',pro:'Contas Pro',
  trials:'Testes ativos',ended_trials:'Testes encerrados no período',customers:'Clientes pagantes externos',
  canceled:'Contas canceladas',delinquent:'Contas inadimplentes',blocked:'Contas bloqueadas',
  active_companies:'Empresas ativas',active_daily:'Usuários ativos hoje',active_weekly:'Usuários ativos em 7 dias',
  active_monthly:'Usuários ativos em 30 dias',mrr:'Receita recorrente mensal externa',
  average_revenue:'Receita média por cliente pagante no período',conversion_rate:'Conversão Free para Pro no período',
  cancellations_in_period:'Cancelamentos externos no período',cancellation_rate:'Cancelamentos entre pagantes do período',
  linked_employees:'Funcionários vinculados',
};
const funnelStages = {
  free_created:'Contas que começaram no Free',
  no_checkout:'Sem checkout registrado',
  checkout_started:'Contas com checkout',
  awaiting_payment:'Aguardando pagamento',
  closed_without_payment:'Tentativas encerradas sem confirmação',
  confirmed_payment:'Contas com pagamento confirmado',
};

function make(tag,text='',className='') {
  const element=document.createElement(tag);
  element.textContent=text;
  element.className=className;
  return element;
}

function format(key,value) {
  if(value==null) return '—';
  if(key==='mrr'||key==='average_revenue'){
    return Number(value).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
  }
  return Number(value).toLocaleString('pt-BR')+(key.endsWith('_rate')?'%':'');
}

function renderMetrics(container, labels, data) {
  for(const [key,title] of Object.entries(labels)){
    const item=make('div','','conversion-metric');
    item.append(make('span',title),make('strong',format(key,data?.[key])));
    container.append(item);
  }
}

export function setupFreemiumPanel(root,{load,companies}) {
  const form=make('form','','xrm-ceo-freemium-filters');
  const addFilter=(name,label,options)=>{
    const field=make('div');
    const caption=make('label',label);
    const select=make('select');
    select.id='xrm-ceo-filter-'+name;
    caption.htmlFor=select.id;
    select.name=name;
    for(const [value,title] of options)select.append(new Option(title,value));
    field.append(caption,select);
    form.append(field);
  };
  addFilter('days','Período',filterOptions.days);
  addFilter('tier','Plano',filterOptions.tier);
  addFilter('state','Situação',filterOptions.state);
  addFilter('classification','Tipo de cliente',filterOptions.classification);
  addFilter('company','Empresa',[['','Todas as empresas'],...companies]);
  addFilter('recent','Atividade recente',filterOptions.recent);
  const submit=make('button','Aplicar filtros','btn');
  submit.type='submit';
  form.append(submit);
  const status=make('p','','conversion-note');
  status.setAttribute('role','status');
  const results=make('div','','conversion-metrics');
  const funnel=make('div','','conversion-metrics');
  const demand=make('ul','','xrm-ceo-freemium-demand');
  root.replaceChildren(make('h3','Indicadores Freemium'),form,status,results,
    make('h4','Funil de conversão'),funnel,
    make('p','Contas iniciadas no Free dentro do período selecionado. Cada conta aparece uma vez em cada etapa aplicável. A visão geral exclui contas internas e de homologação.','conversion-note'),
    make('h4','Recursos Pro procurados por empresas Free'),demand,
    make('p','Os totais de plano refletem o estado atual. O período se aplica a cadastros, testes encerrados, conversão, cancelamentos e procura. A receita recorrente inclui cartões ativos de clientes externos classificados.','conversion-note'));

  async function refresh(){
    const filters=new FormData(form);
    const args=Object.fromEntries([...filters].map(([name,value])=>['p_'+name,value||null]));
    args.p_days=Number(args.p_days);
    if(args.p_recent)args.p_recent=Number(args.p_recent);
    status.textContent='Atualizando indicadores…';
    submit.disabled=true;
    results.replaceChildren();
    funnel.replaceChildren();
    demand.replaceChildren();
    try {
      const data=await load(args);
      renderMetrics(results,metrics,data);
      renderMetrics(funnel,funnelStages,data.funnel);
      for(const entry of data.demand||[]){
        if(featureNames[entry.feature])demand.append(make('li',featureNames[entry.feature]+' · '+format('',entry.companies)));
      }
      if(!demand.childElementCount)demand.append(make('li','Sem procura registrada no período.'));
      status.textContent='Indicadores atualizados.';
    } catch {
      status.textContent='Não foi possível consultar os indicadores Freemium.';
    } finally {
      submit.disabled=false;
    }
  }
  form.addEventListener('submit',event=>{event.preventDefault();void refresh();});
  void refresh();
}
