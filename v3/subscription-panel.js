import {wireFleetCalculator,quoteFleet,quotePro} from '../pricing/fleet-pricing.js?v=20261203-freemium';
import {openPixCheckout} from './pix-checkout.js?v=20261105-confirmed-pix-1';
import {createPaymentEmailNotice} from './payment-email-notice.js?v=20261105-plain-text-2';
import {renewalNotice} from './renewal-reminder.js?v=20261103-reminders-2';
// XRMOVI | Central de assinatura — todas as gravações passam por RPCs autenticadas.
// Nunca decide cotas pelo navegador: o banco aplica regras nas inserções.
export function setupSubscriptionPanel({client,getCompany,onCompanyCreated,onDataChanged,onOpenTeam,getUpgradeFeature}){
 const root=document.getElementById('xrm-subscription-content');
 const nav=document.getElementById('xrm-subscriptions-nav');
 if(!root)return {refresh:async()=>{}};
 let current=null,loading=false,request=0;
 let availablePlans=[];
 const money=v=>Number(v).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
 const trackCheckout=(name,checkout)=>window.XrmoviAnalytics?.track(name,{
  location:'subscription',plan:'pro',feature:getUpgradeFeature?.(),checkout
 });
 const formatDate=v=>v?new Date(v).toLocaleDateString('pt-BR'):'—';
 const text=(id,value)=>{const target=root.querySelector('#'+id);if(target)target.textContent=String(value);};
 const css=document.createElement('style');
 css.textContent=`
 .xrm-billing{display:grid;gap:18px;color:#dcedf5}.xrm-billing h2{margin:5px 0;font-size:clamp(25px,3vw,34px)}.xrm-billing p{color:#aac8da;margin:5px 0}
 .xrm-billing .xrm-billing-lead{max-width:760px;font-size:13px;line-height:1.7}
 .xrm-billing .xrm-plan-hero{padding:24px;border:1px solid #356e75;border-radius:18px;background:linear-gradient(115deg,#123b50,#102940)}
 .xrm-billing .xrm-plan-hero-head{display:flex;justify-content:space-between;gap:12px;flex-wrap:wrap;align-items:center}
 .xrm-billing .xrm-plan-pill{font-size:11px;letter-spacing:.2px;color:#60e5bf;border:1px solid #367e79;border-radius:99px;padding:6px 12px}
 .xrm-billing .xrm-plan-hero strong{font-size:26px;color:#f2fbff}
 .xrm-billing .xrm-plan-details{font-size:12px;color:#b8d2df;margin-top:12px}
 .xrm-bill-history summary{cursor:pointer;font-weight:700}
 .xrm-bill-history ul{display:grid;gap:8px;padding:0;list-style:none}
 .xrm-bill-history li{display:flex;justify-content:space-between;flex-wrap:wrap;gap:4px 16px;padding-block:8px;border-bottom:1px solid currentColor}
 .xrm-bill-history-actions{display:flex;gap:8px;flex-wrap:wrap}
 .xrm-billing .xrm-quotas{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:11px}
 .xrm-billing .xrm-plan-selection{grid-column:1/-1}
 .xrm-billing .xrm-plan-compare-layout{display:grid;grid-template-columns:minmax(0,1fr) minmax(270px,.85fr);gap:16px;align-items:start}
 .xrm-billing .xrm-plan-preview{background:linear-gradient(150deg,#123d49,#122f40);border:1px solid #397e79;border-radius:13px;padding:18px;display:grid;gap:14px}
 .xrm-billing .xrm-plan-preview .preview-head{display:flex;align-items:baseline;justify-content:space-between;gap:12px;flex-wrap:wrap}
 .xrm-billing .xrm-plan-preview .preview-head strong{font-size:20px;color:#74e9c7}
 .xrm-billing .xrm-plan-preview .preview-head b{color:#f0fbff;font-size:23px}
 .xrm-billing .xrm-plan-preview .preview-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}
 .xrm-billing .xrm-plan-preview .preview-item{border:1px solid #346772;background:#0c2939;border-radius:10px;padding:12px}
 .xrm-billing .xrm-plan-preview .preview-item strong{display:block;font-size:26px;line-height:1.25;color:white}
 .xrm-billing .xrm-plan-preview .preview-item span{color:#add1db;font-size:11px}
 .xrm-billing .xrm-plan-preview .preview-note{font-size:11px;color:#b1cbd4;line-height:1.55;margin:0}
 @media(max-width:790px){.xrm-billing .xrm-plan-compare-layout{grid-template-columns:1fr}}

 .xrm-billing .xrm-quota{padding:16px;background:#102c41;border:1px solid #32516b;border-radius:13px;display:grid;gap:8px}
 .xrm-billing .xrm-quota small{font-size:11px;color:#b5cfe0}
 .xrm-billing .xrm-quota b{font-size:25px;color:#f7fdff}
 .xrm-billing .xrm-quota b em{font-size:13px;font-style:normal;color:#91afbf}
 .xrm-billing .xrm-bar{height:8px;overflow:hidden;background:#1b4557;border-radius:10px}
 .xrm-billing .xrm-bar span{display:block;background:#55ddb4;height:100%;max-width:100%;border-radius:10px}
 .xrm-billing .xrm-bar.critical span{background:#f7bb71}
 .xrm-billing .xrm-group{background:#0b273b;border:1px solid #32546a;border-radius:16px;padding:20px}
 .xrm-billing .xrm-group h3{margin:0 0 13px;font-size:17px;color:#f0fbff}
 .xrm-billing .xrm-company-cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:10px}
 .xrm-billing .xrm-company-card{background:#13364b;border:1px solid #365a6d;padding:14px;border-radius:11px}
 .xrm-billing .xrm-company-card b{display:block;margin-bottom:9px;font-size:13px}
 .xrm-billing .xrm-company-card small{color:#aac8d8;font-size:11px;line-height:1.6}
 .xrm-billing .xrm-actions-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:14px}
 .xrm-billing form{display:grid;gap:11px;align-content:start}
 .xrm-billing label{display:grid;gap:6px;font-size:12px;font-weight:650;color:#cce4ee}
 .xrm-billing input,.xrm-billing select{width:100%;background:#0b2032;border:1px solid #45677d;border-radius:9px;color:white;padding:11px;font:13px system-ui;min-width:0}
 .xrm-billing button{cursor:pointer;border-radius:9px;border:1px solid #3d7885;padding:11px 14px;font-weight:700;background:#55ddae;color:#092633}
 .xrm-billing button.secondary{color:#daebf1;background:#174257}
 .xrm-billing button:disabled{opacity:.55;cursor:not-allowed}
 .xrm-billing .xrm-feedback{font-size:12px;line-height:1.6;min-height:18px;color:#8ddfc7}
 .xrm-billing .xrm-info{font-size:12px;line-height:1.65;color:#a9c7d7}
 .xrm-billing .xrm-error{color:#ffb7b7}
 .xrm-billing .xrm-billing-foot{font-size:12px;color:#aac7d7}
  .xrm-billing .xrm-cancel-section{border:1px solid #3c5c6c;border-radius:13px;padding:17px;background:#102d3c;display:grid;gap:9px}
  .xrm-billing .xrm-cancel-section h3{font-size:15px;color:#e6f4f7;margin:0}
  .xrm-billing .xrm-cancel-section p{font-size:12px;color:#abcbd8;line-height:1.6;margin:0}
  .xrm-billing .xrm-cancel-section button{width:max-content;max-width:100%;background:transparent;color:#ffcbcb;border:1px solid #ae6972}
  .xrm-billing .xrm-cancel-section button:disabled{opacity:.5}
  .xrm-billing .xrm-cancel-section[hidden]{display:none!important}
 @media(max-width:920px){.xrm-billing .xrm-quotas{grid-template-columns:repeat(2,minmax(0,1fr))}}
 @media(max-width:670px){.xrm-billing .xrm-actions-grid,.xrm-billing .xrm-quotas{grid-template-columns:1fr}}
 `;
 css.textContent+=`
 .xrm-billing .xrm-bill-counter{display:grid;grid-template-columns:40px minmax(0,1fr) 40px;gap:8px}
 .xrm-billing .xrm-bill-counter button{padding:6px;font-size:21px;min-width:0}
 .xrm-billing .xrm-bill-counter input{width:100%;text-align:center;font-size:20px;font-weight:800;min-width:0}
 .xrm-billing .xrm-bill-fleet-calc{display:grid;gap:12px}
 .xrm-billing .xrm-bill-fleet-calc input[type=range]{width:100%;accent-color:#54e0ad}
 .xrm-billing .xrm-bill-fleet-calc p{color:#b9d4de;font-size:12px;margin:0}

 .xrm-billing header h2{color:inherit!important}
 .xrm-billing :is(.xrm-group,.xrm-plan-hero,.xrm-quota,.xrm-company-card,.xrm-plan-preview,.xrm-cancel-section){color:#f4faff!important;color-scheme:dark}
 .xrm-billing :is(.xrm-group,.xrm-plan-hero,.xrm-quota,.xrm-company-card,.xrm-plan-preview,.xrm-cancel-section) :is(h2,h3,h4,b,strong,label){color:#f4faff!important}
 .xrm-billing :is(.xrm-group,.xrm-plan-hero,.xrm-quota,.xrm-company-card,.xrm-plan-preview,.xrm-cancel-section) :is(p,small,.preview-item span,.xrm-plan-details){color:#d0e4ef!important}
 .xrm-billing .xrm-group{background:#0b273b!important}.xrm-billing .xrm-company-card{background:#13364b!important}.xrm-billing .xrm-quota{background:#102c41!important}.xrm-billing .xrm-plan-preview{background:#123d49!important}.xrm-billing .xrm-plan-hero{background:#12354a!important}.xrm-billing .xrm-cancel-section{background:#102d3c!important}
 .xrm-billing :is(input,select){background:#0b2032!important;color:#fff!important}.xrm-billing input::placeholder{color:#a9c7d7!important}
 .xrm-billing header{color:var(--text-color,inherit)}
 `;
 css.textContent+=`
 .fleet-page .xrm-billing {--bill-bg:#f3f7fb;--bill-card:#fff;--bill-line:#bdcfe0;--bill-text:#142b42;--bill-muted:#42566d;--bill-accent:#075959;color:var(--bill-text);color-scheme:light}
 .fleet-page .xrm-billing :is(.xrm-group,.xrm-plan-hero,.xrm-quota,.xrm-company-card,.xrm-plan-preview,.preview-item,.xrm-cancel-section) {
  color:var(--bill-text)!important;background:var(--bill-card)!important;border-color:var(--bill-line)!important;color-scheme:inherit
 }
 .fleet-page .xrm-billing :is(.xrm-group,.xrm-plan-hero,.xrm-quota,.xrm-company-card,.xrm-plan-preview,.preview-item,.xrm-cancel-section) :is(h2,h3,h4,b,strong,label,em) {color:var(--bill-text)!important}
 .fleet-page .xrm-billing :is(p,small,.preview-item span,.xrm-plan-details,.xrm-feedback) {color:var(--bill-muted)!important}
 .fleet-page .xrm-billing :is(input,select) {background:var(--bill-bg)!important;color:var(--bill-text)!important;border-color:var(--bill-line)!important}
 .fleet-page .xrm-billing input::placeholder {color:var(--bill-muted)!important}
 .fleet-page .xrm-billing .xrm-plan-pill {color:var(--bill-accent);border-color:var(--bill-accent)}
 .fleet-page .xrm-billing .xrm-bar {background:#cddbea}
 .fleet-page .xrm-billing .xrm-bar span {background:#087666}
 .fleet-page .xrm-billing .xrm-bar.critical span {background:#ac5708}
 .fleet-page .xrm-billing [hidden] {display:none!important}
 .fleet-page .xrm-billing .xrm-compare {display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:14px}
 .fleet-page .xrm-billing .xrm-cancel-section button {color:#8c2733}
 @media (prefers-color-scheme:dark) {
  .fleet-page .xrm-billing {--bill-bg:#081725;--bill-card:#112c41;--bill-line:#496780;--bill-text:#f1f8ff;--bill-muted:#bdd5e6;--bill-accent:#73e5cc;color-scheme:dark}
  .fleet-page .xrm-billing .xrm-bar {background:#29495f}
  .fleet-page .xrm-billing .xrm-bar span {background:#72e5c6}
  .fleet-page .xrm-billing .xrm-bar.critical span {background:#f7bb71}
  .fleet-page .xrm-billing .xrm-cancel-section button {color:#ffcbcb}
 }
 @media (max-width:640px){.fleet-page .xrm-billing .xrm-compare{grid-template-columns:1fr}}
 `;document.head.append(css);
 root.innerHTML=`
 <div class="xrm-billing">
  <header><p class="eyebrow">GESTÃO COMERCIAL</p><h2 tabindex="-1">Minha assinatura</h2><p class="xrm-billing-lead">Controle a capacidade contratada, distribua suas empresas e acompanhe os pedidos de alteração de plano.</p></header>
  <div id="xrm-bill-feedback" class="xrm-feedback" role="status" aria-live="polite">Consultando sua assinatura...</div>
  <section class="xrm-plan-hero"><div class="xrm-plan-hero-head"><div><span class="xrm-plan-pill" id="xrm-bill-status">Consultando</span><div><strong id="xrm-bill-plan">—</strong></div></div><b id="xrm-bill-price">—</b></div><div id="xrm-bill-details" class="xrm-plan-details"></div></section>
  <section id="xrm-bill-renewal" aria-live="polite" hidden><strong id="xrm-bill-renewal-title"></strong><p id="xrm-bill-renewal-detail"></p></section>
  <div id="xrm-bill-quotas" class="xrm-quotas" aria-label="Capacidade do plano"></div>
  <section class="xrm-group" id="xrm-bill-free-selection" hidden></section>
  <section class="xrm-group" id="xrm-bill-comparison" hidden>
    <h3>Compare os planos</h3>
    <div class="xrm-compare">
      <div><strong>Free · R$ 0</strong><p>Uma empresa, até três veículos e três motoristas ativos. Registros manuais, histórico e exportação simples.</p></div>
      <div><strong>Pro · a partir de R$ 29,90/mês</strong><p>Equipe com permissões, QR Code, alertas, documentos e relatórios profissionais. Preço pela frota contratada.</p></div>
    </div>
    <button id="xrm-bill-start-trial" type="button" class="secondary" hidden>Experimentar o Pro por 7 dias</button>
  </section>
  <section class="xrm-group"><h3>Empresas vinculadas à assinatura</h3><div class="xrm-company-cards" id="xrm-bill-companies"></div><p class="xrm-info">Veículos e contratos são compartilhados no total da assinatura, mesmo quando há várias empresas.</p></section>
  <div class="xrm-actions-grid">
   <section class="xrm-group"><h3>Adicionar empresa</h3><form id="xrm-bill-company-form"><label>Nome da nova empresa<input name="company" required minlength="2" maxlength="160" placeholder="Ex.: Empresa de Transportes"></label><button type="submit">Cadastrar empresa</button></form><div class="xrm-feedback" id="xrm-bill-company-feedback" role="status"></div></section>
   <section class="xrm-group"><h3>Criar contrato</h3><form id="xrm-bill-contract-form"><label>Empresa<select name="company" required id="xrm-bill-contract-company"></select></label><label>Contrato<input name="name" required minlength="2" maxlength="160" placeholder="Ex.: Contrato Obra 02"></label><label>Cliente (opcional)<input name="client" maxlength="160"></label><label>Código (opcional)<input name="code" maxlength="60"></label><button type="submit" class="secondary">Adicionar contrato</button></form><div class="xrm-feedback" id="xrm-bill-contract-feedback" role="status"></div></section>
   <section class="xrm-group"><h3>Equipe</h3><p class="xrm-info">Gerencie funcionários, permissões e presença no painel de equipe.</p><button id="xrm-bill-open-team" type="button" class="secondary">Abrir Usuários e Permissões</button></section>
   <section class="xrm-group xrm-plan-selection"><h3>Capacidade da frota · valor por veículo</h3><div class="xrm-plan-compare-layout"><form id="xrm-bill-plan-form"><div data-fleet-calculator class="xrm-bill-fleet-calc"><label>Veículos contratados</label><div class="xrm-bill-counter"><button type="button" data-fleet-minus aria-label="Reduzir veículos">−</button><input name="vehicles" type="number" data-fleet-count value="5" min="1" max="100" inputmode="numeric"><button type="button" data-fleet-plus aria-label="Adicionar veículos">+</button></div><input type="range" min="5" max="100" data-fleet-slider value="5" aria-label="Selecionar quantidade de veículos"><p>Base até 5 veículos: R$ 19,90 + <strong data-fleet-extra>0</strong> adicionais = <strong data-fleet-price>R$ 19,90</strong>/mês. <small data-fleet-tier-detail>Até 5 veículos: R$ 19,90/mês</small></p><input name="plan" type="hidden" value="fleet_5"></div><button type="submit" id="xrm-plan-change-request">Solicitar mudança de plano</button><button type="button" class="secondary" id="xrm-bill-checkout">Pagar com Mercado Pago</button></form><aside class="xrm-plan-preview" aria-label="Capacidade do plano escolhido" aria-live="polite"><div class="preview-head"><strong id="xrm-plan-preview-title">Carregando plano…</strong><b id="xrm-plan-preview-price">—</b></div><div class="preview-grid" id="xrm-plan-preview-limits"></div><p class="preview-note">A quantidade contratada é compartilhada entre empresas; contratos são opcionais.</p></aside></div><div class="xrm-feedback" id="xrm-bill-plan-feedback" role="status"></div><p class="xrm-info">O preço depende dos veículos contratados; mudanças em assinaturas pagas exigem confirmação antes de novas cobranças.</p></section>
  </div>
  <details id="xrm-bill-history" class="xrm-group xrm-bill-history">
    <summary>Histórico da assinatura</summary>
    <p id="xrm-bill-history-status" role="status"></p>
    <ul aria-label="Eventos da assinatura"></ul>
    <div class="xrm-bill-history-actions">
      <button type="button" class="secondary" data-history-step="-20" hidden>Mais recentes</button>
      <button type="button" class="secondary" data-history-step="20" hidden>Mais antigos</button>
      <button type="button" class="secondary" data-history-retry hidden>Tentar novamente</button>
    </div>
  </details>
  <section id="xrm-bill-cancel-section" class="xrm-cancel-section" hidden>
    <h3>Renovação da assinatura</h3>
    <p id="xrm-bill-cancel-summary"></p>
    <button type="button" id="xrm-bill-cancel-button">Cancelar renovação automática</button>
    <p>Cancelar interrompe cobranças futuras do cartão no Mercado Pago. Não gera estorno. O período já pago continua disponível até o vencimento.</p>
    <div id="xrm-bill-cancel-feedback" class="xrm-feedback" role="status" aria-live="polite"></div>
   </section>
   <p class="xrm-billing-foot">Apenas o titular da assinatura pode gerenciar empresas, usuários e planos. Todas as alterações são validadas pelo servidor.</p>
 </div>`;
 const formForPreview=root.querySelector('#xrm-bill-plan-form');
 const hiddenPlan=formForPreview.elements.namedItem('plan');
 const setPreview=(quote)=>{
  hiddenPlan.value=quote.code;
  text('xrm-plan-preview-title','XRMOVI · '+quote.count+' veículos');
  text('xrm-plan-preview-price',money(quote.monthlyCents/100)+'/mês');
  const host=root.querySelector('#xrm-plan-preview-limits');host.replaceChildren();
  for(const [label,amount] of [['Veículos',quote.count],['Incluídos',5],['Adicionais',quote.extra]]){
   const cell=document.createElement('div');cell.className='preview-item';
   const big=document.createElement('strong');big.textContent=String(amount);
   const small=document.createElement('span');small.textContent=label;
   cell.append(big,small);host.append(cell);
  }
 };
 const fleetCalculator=wireFleetCalculator(formForPreview.querySelector('[data-fleet-calculator]'),{
  initial:5,onChange:setPreview,pricing:value=>current?.effective_access?quotePro(value):quoteFleet(value)
 });
 fleetCalculator?.setCount(5);
 const feedback=(id,message,error=false)=>{const node=root.querySelector('#'+id);if(node){node.textContent=message;node.classList.toggle('xrm-error',error)}};
 const history=root.querySelector('#xrm-bill-history');
 const historyList=history.querySelector('ul');
 const previousHistory=history.querySelector('[data-history-step="-20"]');
 const nextHistory=history.querySelector('[data-history-step="20"]');
 const retryHistory=history.querySelector('[data-history-retry]');
 const historyLabels={
  card_confirmed:'Pagamento com cartão confirmado',pix_confirmed:'Pagamento Pix confirmado',
  pix_refunded:'Pix estornado',pix_charged_back:'Pix contestado',
  trial_started:'Teste Pro iniciado',trial_ended:'Período de teste encerrado',
  recurring_canceled:'Renovação automática cancelada'
 };
 let historyRequest=0,historyOffset=0;
 async function loadHistory(offset=0){
  const company=getCompany();
  if(company?.role!=='owner'||!history.open)return;
  const version=++historyRequest;
  historyOffset=offset;
  historyList.replaceChildren();
  previousHistory.hidden=nextHistory.hidden=retryHistory.hidden=true;
  feedback('xrm-bill-history-status','Carregando histórico…');
  try{
   const {data,error}=await client.rpc('xrmovi_subscription_history',{cid:company.id,p_offset:offset});
   if(version!==historyRequest||company.id!==getCompany()?.id)return;
   if(error||!Array.isArray(data?.events))throw error||Error('Resposta indisponível');
   for(const event of data.events){
    const row=document.createElement('li');
    const label=document.createElement('strong');
    const details=document.createElement('span');
    label.textContent=historyLabels[event.kind]||'Evento da assinatura';
    details.textContent=event.amount_brl==null?formatDate(event.occurred_at):
      formatDate(event.occurred_at)+' · '+money(event.amount_brl);
    row.append(label,details);
    historyList.append(row);
   }
   previousHistory.hidden=offset===0;
   nextHistory.hidden=!data.has_more;
   feedback('xrm-bill-history-status',data.events.length?'Página '+(offset/20+1):'Nenhum evento disponível.');
  }catch{
   if(version!==historyRequest||company.id!==getCompany()?.id)return;
   feedback('xrm-bill-history-status','Não foi possível consultar o histórico.',true);
   previousHistory.hidden=offset===0;
   retryHistory.hidden=false;
  }
 }
 history.addEventListener('toggle',()=>{
  if(history.open)void loadHistory();
  else {historyRequest++;historyList.replaceChildren();}
 });
 previousHistory.onclick=()=>void loadHistory(historyOffset-20);
 nextHistory.onclick=()=>void loadHistory(historyOffset+20);
 retryHistory.onclick=()=>void loadHistory(historyOffset);
 const trialButton=root.querySelector('#xrm-bill-start-trial');
 trialButton.onclick=async()=>{
  const base=getCompany();
  if(!base||trialButton.disabled)return;
  trialButton.disabled=true;
  try{
   const {data,error}=await client.rpc('xrmovi_start_trial',{cid:base.id});
   if(error||data?.status!=='trial')throw error||Error('Teste indisponível.');
   window.XrmoviAnalytics?.track('xrmovi_trial_started',{location:'subscription'});
   await refresh();
   await onDataChanged?.();
  }catch(error){feedback('xrm-bill-feedback',error.message||'Não foi possível iniciar o teste.',true)}
  finally{trialButton.disabled=false}
 };
 async function renderFreeSelection(info){
  const host=root.querySelector('#xrm-bill-free-selection');
  host.hidden=info.effective_access?.tier!=='free'||!(info.effective_access.selection_required||info.effective_access.free_selection);
  host.replaceChildren();
  if(host.hidden)return;
  const heading=document.createElement('h3');
  heading.textContent='Registros ativos no Free';
  const note=document.createElement('p');
  note.textContent='Selecione a empresa e até três veículos e três motoristas ativos. Os demais registros ficam disponíveis para consulta.';
  const form=document.createElement('form');
  form.innerHTML='<label>Empresa que permanece ativa <select name="company"></select></label><fieldset><legend>Veículos</legend><div data-selection="vehicles"></div></fieldset><fieldset><legend>Motoristas</legend><div data-selection="drivers"></div></fieldset><button type="submit">Salvar seleção</button><p role="status"></p>';
  host.append(heading,note,form);
  const picker=form.elements.company, status=form.querySelector('[role=status]'), submit=form.querySelector('button');
  for(const business of info.companies || [])picker.append(new Option(business.name,business.id));
  const saved=info.effective_access.free_selection;
  picker.value=saved?.company_id||getCompany()?.id||'';
  let sequence=0;
  async function populate(){
   const cid=picker.value, id=++sequence;
   submit.disabled=true;
   try{
    const kinds=[['vehicles','xrmovi_my_vehicles','vehicle_ids',record=>record.status!=='Inativo',record=>record.plate],
     ['drivers','xrmovi_drivers_list','driver_ids',record=>record.active,record=>record.name]];
    const replies=await Promise.all(kinds.map(([,method])=>client.rpc(method,{cid})));
    if(id!==sequence||!form.isConnected)return;
    for(const [index,[kind,,savedKey,active,label]] of kinds.entries()){
     if(replies[index].error)throw replies[index].error;
     const records=form.querySelector('[data-selection='+kind+']');
     records.replaceChildren();
     for(const item of (replies[index].data||[]).filter(active)){
      const row=document.createElement('label'),box=document.createElement('input');
      box.type='checkbox';
      box.name=kind;
      box.value=item.id;
      box.checked=saved?.company_id===cid&&saved[savedKey]?.includes(item.id);
      row.append(box,document.createTextNode(label(item)));
      records.append(row);
     }
    }
    status.textContent='';
    submit.disabled=false;
   }catch(error){if(id===sequence)status.textContent=error.message;}
  }
  picker.onchange=()=>void populate();
  form.onsubmit=async event=>{
   event.preventDefault();
   const selected=new FormData(form),vehicles=selected.getAll('vehicles'),drivers=selected.getAll('drivers');
   if(vehicles.length>3||drivers.length>3){status.textContent='Selecione no máximo três veículos e três motoristas.';return}
   submit.disabled=true;
   try{
    const {error}=await client.rpc('xrmovi_free_capacity_select',{
     p_company:picker.value,p_vehicle_ids:vehicles,p_driver_ids:drivers
    });
    if(error)throw error;
    await onDataChanged?.();
    await refresh();
   }catch(error){status.textContent=error.message;submit.disabled=false;}
  };
  await populate();
 }
  const cancelSection=root.querySelector('#xrm-bill-cancel-section');
  const cancelButton=root.querySelector('#xrm-bill-cancel-button');
  cancelButton.addEventListener('click',async()=>{
   const info=current,base=getCompany();
   if(!base||!info||info.status!=='active'||info.provider!=='mercadopago'||!info.owner)return;
   const accessDate=info.paid_through?formatDate(info.paid_through):'a data registrada na sua assinatura';
   if(!window.confirm('Cancelar a RENOVAÇÃO AUTOMÁTICA do plano '+info.plan+'?\n\nO Mercado Pago deixará de cobrar mensalidades futuras. O pagamento já realizado não será estornado e o acesso continuará até '+accessDate+'.\n\nDeseja confirmar?'))return;
   cancelButton.disabled=true;
   feedback('xrm-bill-cancel-feedback','Consultando e cancelando a renovação no Mercado Pago...');
   try{
    const {data,error}=await client.functions.invoke('xrmovi-cancel-subscription',{body:{company_id:base.id}});
    if(error){
     let explanation=error.message||'Não foi possível cancelar a renovação.';
     try{const detail=await error.context?.json?.();if(detail?.error)explanation=String(detail.error)}catch{}
     throw new Error(explanation);
    }
    if(data?.status!=='canceled'||data.provider_confirmed!==true)throw new Error('O provedor não confirmou o cancelamento.');
    trackCheckout('xrmovi_subscription_canceled','card');
    await refresh();await onDataChanged?.();
    feedback('xrm-bill-cancel-feedback','Renovação cancelada no Mercado Pago. Nenhuma nova mensalidade será cobrada nesta assinatura.');
   }catch(err){feedback('xrm-bill-cancel-feedback',err?.message||'Não foi possível concluir o cancelamento.',true)}
   finally{cancelButton.disabled=false;}
  });
 const run=async(form,action,callback)=>{
  const button=form.querySelector('button[type="submit"]');button.disabled=true;
  try{await action(new FormData(form));await refresh();if(callback)await callback()}catch(err){feedback(form.id.replace('-form','-feedback'),err?.message||'Não foi possível concluir a operação.',true)}
  finally{button.disabled=false}
 };
 root.querySelector('#xrm-bill-company-form').addEventListener('submit',async e=>{
  e.preventDefault();const form=e.currentTarget;await run(form,async data=>{
   const base=getCompany();if(!base)throw Error('Selecione uma empresa.');
   const {data:id,error}=await client.rpc('xrmovi_account_add_company',{cid:base.id,company_name:String(data.get('company')||'').trim()});
   if(error)throw error;
   feedback('xrm-bill-company-feedback','Empresa criada dentro da assinatura.');
   form.reset();await onCompanyCreated?.(id);
  });
 });
 root.querySelector('#xrm-bill-contract-form').addEventListener('submit',async e=>{
  e.preventDefault();const form=e.currentTarget;
  await run(form,async data=>{
   const {error}=await client.rpc('xrmovi_contract_create',{cid:String(data.get('company')),contract_name:String(data.get('name')),client:String(data.get('client')||''),code:String(data.get('code')||'')});
   if(error)throw error;feedback('xrm-bill-contract-feedback','Contrato criado. Agora vincule seus veículos.');
   form.elements.name.value='';form.elements.client.value='';form.elements.code.value='';
   await onDataChanged?.();
  });
 });
 root.querySelector('#xrm-bill-open-team').onclick=()=>onOpenTeam?.();
 root.querySelector('#xrm-bill-plan-form').addEventListener('submit',async e=>{
  e.preventDefault();const form=e.currentTarget;
  await run(form,async data=>{
   const base=getCompany();if(!base)throw Error('Selecione uma empresa.');
   const method=current?.effective_access?'xrmovi_freemium_checkout_offer':'xrmovi_vehicle_quote';
   const {data:quote,error:quoteError}=await client.rpc(method,
    {p_count:fleetCalculator.quote.count,...(current?.effective_access?{cid:base.id}:{})});
   if(quoteError||!quote?.code)throw Error(quoteError?.message||'Preço indisponível.');
   const {error}=await client.rpc('xrmovi_account_request_plan',{cid:base.id,chosen_plan:quote.code});
   if(error)throw error;feedback('xrm-bill-plan-feedback','Solicitação registrada. Ainda não houve cobrança e o plano não foi alterado.');
  });
 });

 // Server-side quote and capacity update, without changing an existing paid subscription.
 const pendingCheckoutPlans=new Map();
 async function ensureCheckoutCapacity(){
  const selected=getCompany();
  if(!selected)throw Error('Selecione sua empresa.');
  if(!current||(!['pending','trial'].includes(current.status)&&current.effective_access?.tier!=='free'))
   throw Error('A assinatura atual não pode ser alterada por um novo pagamento.');
  const pendingPlan=pendingCheckoutPlans.get(selected.id);
  if(pendingPlan)return {code:pendingPlan};
  const count=fleetCalculator.quote.count;
  const freemium=Boolean(current.effective_access);
  const {data,error}=await client.rpc(freemium?'xrmovi_freemium_checkout_offer':'xrmovi_set_checkout_capacity',{cid:selected.id,p_count:count});
  if(error||!data?.code)throw Error(error?.message||'Não foi possível confirmar a capacidade.');
  if(data.code!==fleetCalculator.quote.code)throw Error('O preço no servidor diverge da seleção.');
  if(freemium&&Number(data.monthly_cents)!==fleetCalculator.quote.monthlyCents)throw Error('O valor cotado mudou. Atualize o painel.');
  hiddenPlan.value=data.code;
  return data;
 }
 const checkoutButton=root.querySelector('#xrm-bill-checkout');
 let billingReady=false;
 const billingNotice=document.createElement('p');
 billingNotice.className='xrm-info';
 billingNotice.id='xrm-billing-readiness-message';
 checkoutButton.insertAdjacentElement('afterend',billingNotice);
 const payerNoticeSlot=document.createElement('div');
 payerNoticeSlot.id='xrm-bill-payer-email';
 billingNotice.insertAdjacentElement('afterend',payerNoticeSlot);
 void createPaymentEmailNotice(client).then(note=>payerNoticeSlot.replaceChildren(note))
  .catch(()=>{payerNoticeSlot.textContent='Confira o e-mail do login XRMOVI ao pagar no Mercado Pago.';});

 const pixButton=document.createElement('button');
 pixButton.type='button';pixButton.id='xrm-bill-pix';pixButton.className='secondary';
 pixButton.textContent='Pagar por Pix · mensal';
 pixButton.title='Pix Copia e Cola ou QR Code bancário. Renovação mensal manual.';
 checkoutButton.insertAdjacentElement('afterend',pixButton);
 pixButton.addEventListener('click',async()=>{
  if(!billingReady)return;
  const current=getCompany();
  if(!current){feedback('xrm-bill-plan-feedback','Selecione a empresa.',true);return;}
  trackCheckout('xrmovi_contract_click','pix');
  try{
   await ensureCheckoutCapacity();
   trackCheckout('xrmovi_checkout_started','pix');
   openPixCheckout({client,companyId:current.id,onPaid:async()=>{
    await refresh();await onDataChanged?.();
    feedback('xrm-bill-plan-feedback','Pix confirmado. Sua assinatura foi liberada.');
   }});
  }catch(e){feedback('xrm-bill-plan-feedback',e.message||'Erro ao preparar Pix.',true)}
 });

 const retryButton=document.createElement('button');
 retryButton.type='button';retryButton.id='xrm-bill-retry-readiness';
 retryButton.className='secondary';retryButton.textContent='Verificar disponibilidade do pagamento';
 retryButton.hidden=true;retryButton.style.marginTop='8px';
 billingNotice.insertAdjacentElement('afterend',retryButton);
 retryButton.addEventListener('click',()=>void checkBillingReadiness());

 const checkoutState=(ready,message)=>{
  billingReady=Boolean(ready);
  const free=current?.effective_access?.tier==='free';
  const allowCheckout=billingReady&&current?.effective_access?.allowed!==false
   &&(free||!['active','canceled'].includes(current?.status));
  checkoutButton.disabled=!allowCheckout;
  pixButton.disabled=!allowCheckout;
  checkoutButton.title=billingReady?'Abrir checkout seguro do Mercado Pago':'Cobrança ainda não habilitada';
  checkoutButton.textContent=current?.status==='canceled'?'Renovação cancelada':current?.status==='active'?'Assinatura ativa':billingReady?'Assinar e pagar com Mercado Pago':'Pagamento aguardando configuração';
  billingNotice.textContent=message;
  retryButton.hidden=billingReady;
 };
 checkoutState(false,'Consultando a disponibilidade do Mercado Pago...');
 async function checkBillingReadiness(){
  try{
   checkoutState(false,'Verificando o Mercado Pago...');
   const {data,error}=await client.functions.invoke('xrmovi-billing-readiness',{method:'GET'});
   if(error)throw error;
   const notReady=data?.reason==='pilot_only'
    ?'O Mercado Pago está em homologação. Esta conta ainda não está autorizada para contratar. Nenhuma cobrança foi criada.'
    :'O checkout por cartão e Pix está temporariamente indisponível. Nenhuma cobrança foi criada. Aguarde a liberação segura do Mercado Pago.';
   checkoutState(data?.enabled===true,
    data?.enabled===true?(data.mode==='pilot'?'Homologação autorizada para esta conta. Cartão: cobrança recorrente mensal. Pix: renovação manual. Confirme o valor antes de pagar; o plano depende de pagamento aprovado.':'Pagamento disponível por cartão recorrente ou Pix com renovação mensal manual. O plano depende de confirmação efetiva do Mercado Pago.'):notReady);
   if(data?.enabled===true){
    const base=getCompany();
    if(base){
     try{
      const {data:attempt,error:lookupError}=await client.rpc('xrmovi_checkout_reconcile_lookup',{cid:base.id});
      if(getCompany()?.id!==base.id)return;
      if(!lookupError&&attempt?.intent_id&&['created','pending'].includes(attempt.intent_status)){
       const original=String(attempt.requested_plan||'');
       const choices=root.querySelector('#xrm-bill-plan-form input[name="plan"]');
       if(original){
        pendingCheckoutPlans.set(base.id,original);
        const capacity=/^(?:fleet_|freemium_pro_)(\d+)$/.exec(original);
        if(capacity)fleetCalculator?.setCount(Number(capacity[1]));
        choices.value=original;
        root.querySelectorAll('#xrm-bill-plan-form [data-fleet-count],#xrm-bill-plan-form [data-fleet-slider],#xrm-bill-plan-form [data-fleet-minus],#xrm-bill-plan-form [data-fleet-plus]').forEach(node=>node.disabled=true);
       }
       checkoutButton.textContent='Retomar pagamento pendente';
       billingNotice.textContent='Identificamos uma tentativa anterior de '+(original||'assinatura')+'. O sistema reutilizará a mesma referência no Mercado Pago; não será criada outra assinatura independente.';
      }else if(!lookupError)pendingCheckoutPlans.delete(base.id);
     }catch{} // The payment service still enforces recovery and duplicate prevention.
    }
   }
  }catch(err){
   checkoutState(false,'Serviço de cobrança indisponível neste momento. Tente atualizar a página.');
  }
 }
 void checkBillingReadiness();
 const verifyPaymentButton=document.createElement('button');
 verifyPaymentButton.type='button';
 verifyPaymentButton.className='secondary';
 verifyPaymentButton.textContent='Verificar pagamento';
 verifyPaymentButton.title='Consultar uma cobrança já realizada no Mercado Pago, sem criar outra cobrança.';
 checkoutButton.insertAdjacentElement('afterend',verifyPaymentButton);
 verifyPaymentButton.addEventListener('click',async()=>{
  const base=getCompany();if(!base){feedback('xrm-bill-plan-feedback','Selecione sua empresa.',true);return}
  verifyPaymentButton.disabled=true;
  feedback('xrm-bill-plan-feedback','Consultando o Mercado Pago. Isso não cria outra cobrança.');
  try{
   const {data,error}=await client.functions.invoke('xrmovi-reconcile-subscription',{body:{company_id:base.id}});
   if(error){
    let message=error.message||'Falha na verificação.';
    try{const extra=await error.context?.json?.();if(extra?.error)message=String(extra.error)}catch{}
    throw new Error(message);
   }
   const success=data?.status==='active';
   feedback('xrm-bill-plan-feedback',data?.message||(success?'Assinatura ativa.':'Pagamento ainda não confirmado.'),false);
   if(success){await refresh();await onDataChanged?.();}
  }catch(error){feedback('xrm-bill-plan-feedback',error.message||'Falha ao verificar pagamento.',true)}
  finally{verifyPaymentButton.disabled=false;}
 });
 checkoutButton.addEventListener('click',async()=>{
  if(!billingReady)return;
  const base=getCompany();if(!base)return;
  trackCheckout('xrmovi_contract_click','card');
  checkoutButton.disabled=true;feedback('xrm-bill-plan-feedback','Verificando a assinatura existente e preparando o checkout. Não será criada uma cobrança duplicada...');
  try{
   const verifiedQuote=await ensureCheckoutCapacity();
   const chosen=verifiedQuote.code;
   trackCheckout('xrmovi_checkout_started','card');
   const {data,error}=await client.functions.invoke('xrmovi-create-subscription',{
    body:{company_id:base.id,plan:chosen}
   });
   if(error){
    let description='Não foi possível iniciar o pagamento. A cobrança não foi confirmada.';
    if(error.name==='FunctionsFetchError'){
     description='Falha de comunicação com o Supabase. Verifique sua conexão e atualize a página antes de tentar novamente.';
    }else if(error.name==='FunctionsRelayError'){
     description='O serviço de pagamento está temporariamente indisponível. Tente novamente.';
    }else{
     description=error.message||description;
     try{
      const detail=await error.context?.json?.();
      if(typeof detail?.error==='string')description=detail.error;
      else if(typeof detail?.message==='string')description=detail.message;
     }catch{}
    }
    throw new Error(description);
   }
   const url=new URL(String(data?.checkout_url||''));
   if(url.protocol!=='https:'||!(url.hostname==='mercadopago.com.br'||url.hostname.endsWith('.mercadopago.com.br')||url.hostname==='mercadopago.com'||url.hostname.endsWith('.mercadopago.com')))
    throw new Error('O provedor retornou um endereço de pagamento inválido.');
   window.location.assign(url.href);
  }catch(err){
   feedback('xrm-bill-plan-feedback',err?.message||'Checkout indisponível.',true);
   checkoutButton.disabled=false;
  }
 });
 const selectCompanies=(id,companies,active)=>{
  const node=root.querySelector('#'+id);node.replaceChildren();
  companies.forEach(c=>{const opt=document.createElement('option');opt.value=c.id;opt.textContent=c.name;node.append(opt)});
  if(companies.some(c=>c.id===active))node.value=active;
 };
 function renderQuota(label,used,limit){
  const card=document.createElement('div');card.className='xrm-quota';
  const cap=limit==null?'Personalizado':String(limit);
  const pct=limit==null?0:Math.min(100,Math.round(used/Math.max(1,limit)*100));
  const title=document.createElement('small');title.textContent=label;
  const val=document.createElement('b');val.textContent=used+' / '+cap;
  const track=document.createElement('div');track.className='xrm-bar'+(pct>=90?' critical':'');
  const fill=document.createElement('span');fill.style.width=pct+'%';track.append(fill);
  card.append(title,val,track);return card;
 }
 function render(info){
  current=info;
  const effective=info.effective_access;
  const free=effective?.tier==='free';
  const comparison=root.querySelector('#xrm-bill-comparison');
  comparison.hidden=!effective;
  trialButton.hidden=!free||effective.trial_used||info.status!=='pending';
  root.querySelector('#xrm-bill-contract-form').closest('section').hidden=free;
  root.querySelector('#xrm-bill-company-form').closest('section').hidden=free;
  const baseMessage=root.querySelector('[data-fleet-calculator] p');
  if(effective&&baseMessage.firstChild?.nodeType===Node.TEXT_NODE)baseMessage.firstChild.textContent='Base Pro até 5 veículos, R$ 29,90 + ';
  text('xrm-bill-plan',info.plan+' · '+(info.vehicle_limit??'sob medida')+' veículos');
  text('xrm-bill-price',info.price_brl==null?'Sob consulta':money(info.price_brl)+'/mês');
  const expired=info.status==='trial'&&info.trial_end&&new Date(info.trial_end)<new Date();
  text('xrm-bill-status',expired?'Teste expirado':info.status==='trial'?'Teste gratuito ativo':info.status==='pending'?'Aguardando pagamento':info.status==='active'?'Ativa':info.status==='canceled'?'Renovação cancelada':info.status);
  const renewal=info.status==='canceled'?null:renewalNotice(info);
  const reminder=root.querySelector('#xrm-bill-renewal');
  if(reminder){
   reminder.hidden=!renewal;
   if(renewal){
    reminder.dataset.tone=renewal.tone;
    text('xrm-bill-renewal-title',renewal.title+' · '+renewal.date);
    text('xrm-bill-renewal-detail',renewal.detail);
   }
  }

  text('xrm-bill-details',info.status==='canceled'?'Renovação cancelada; acesso até '+formatDate(info.paid_through)+'.':info.status==='trial'&&!expired?'Teste de 7 dias ativo, até 5 veículos.':info.status==='trial'&&expired?'Teste encerrado. Contrate com Pix ou cartão.':info.status==='pending'?'Escolha Pix ou cartão para liberar sua frota.':'Veículos compartilhados entre suas empresas.');
   const recurring=info.provider==='mercadopago'&&Boolean(info.paid_through)&&['active','canceled'].includes(info.status);
   cancelSection.hidden=!recurring;
   cancelButton.hidden=info.status==='canceled';
   text('xrm-bill-cancel-summary',info.status==='canceled'
    ?'Renovação cancelada. Acesso ao período pago até '+formatDate(info.paid_through)+'.'
    :'Seu cartão renova mensalmente. Período já pago válido até '+formatDate(info.paid_through)+'. Você pode encerrar as próximas cobranças aqui.');
  const quotas=root.querySelector('#xrm-bill-quotas');const isFleet=String(info.plan_code||'').startsWith('fleet_');
   const trialCap=info.status==='trial'&&!expired?Math.min(5,info.vehicle_limit||5):info.vehicle_limit;
   quotas.replaceChildren(...(isFleet
    ?[renderQuota('Veículos',info.vehicles_used,trialCap)]
    :[renderQuota('Empresas',info.companies_used,info.company_limit),
      renderQuota('Veículos',info.vehicles_used,info.vehicle_limit),
      renderQuota('Contratos',info.contracts_used,info.contract_limit),
      renderQuota('Usuários',info.seats_used,info.seat_limit)]
   ));
  if(effective?.usage&&effective.limits){
   const labels={companies:'Empresas',vehicles:'Veículos',drivers:'Motoristas ativos',employees:'Funcionários'};
   quotas.replaceChildren(...Object.keys(labels).map(key=>renderQuota(labels[key],effective.usage[key]??0,effective.limits[key])));
  }
  const cards=root.querySelector('#xrm-bill-companies');cards.replaceChildren();
  for(const c of info.companies||[]){
   const card=document.createElement('div');card.className='xrm-company-card';
   const name=document.createElement('b');name.textContent=c.name;
   const metrics=document.createElement('small');metrics.textContent=c.vehicles+' veículos · '+c.contracts+' contratos · '+c.users+' usuários';
   card.append(name,metrics);cards.append(card);
  }
  selectCompanies('xrm-bill-contract-company',info.companies,getCompany()?.id);
  const companyForm=root.querySelector('#xrm-bill-company-form');
  companyForm.querySelector('button').disabled=info.company_limit!=null&&info.companies_used>=info.company_limit;
  if(effective)fleetCalculator?.setCount(Math.max(5,Math.min(100,effective.usage?.stored_vehicles||info.vehicle_limit||5)));
  else if(/^fleet_\d+$/.test(String(info.plan_code||'')))fleetCalculator?.setCount(info.vehicle_limit||5);
  const requestPlan=root.querySelector('#xrm-plan-change-request');
  const isPending=['pending','trial','canceled'].includes(info.status);
  if(!free&&['active','canceled'].includes(info.status)){
    checkoutButton.disabled=true;pixButton.disabled=true;checkoutButton.textContent=info.status==='canceled'?'Renovação cancelada':'Assinatura ativa';
   }
  requestPlan.hidden=isPending;
  requestPlan.style.display=isPending?'none':'';
  // selection is updated by the fleet simulator
  feedback('xrm-bill-feedback',info.status==='trial'&&!expired?'Teste ativo. O contador indica o tempo restante.':info.status==='trial'&&expired?'Teste encerrado; escolha cartão ou Pix.':info.status==='pending'?'Cadastro concluído; aguardando pagamento.':'Capacidade atualizada.');
  if(free){
   text('xrm-bill-plan','XRMOVI Free');
   text('xrm-bill-price','R$ 0');
   text('xrm-bill-status','Gratuito permanente');
   const expiredTrial=info.trial_end&&new Date(info.trial_end)<=new Date();
   const expiredPaid=info.paid_through&&new Date(info.paid_through)<=new Date();
   const change=expiredPaid?'Seu período pago terminou. ':expiredTrial?'Seu teste Pro terminou. ':'';
   text('xrm-bill-details',change+'Sua empresa pode continuar usando o Free sem prazo e sem dados de pagamento.');
   feedback('xrm-bill-feedback',effective.selection_required?'Escolha quais registros permanecerão ativos no Free.':'');
  }
  void renderFreeSelection(info);
 }
 // When a buyer returns from Mercado Pago, verify their own pending subscription
 // against provider-approved recurring invoices, never by trusting a browser redirect.
 const checkedAfterReturn=new Set();
 async function reconcileOnce(cid){
  try{
   feedback('xrm-bill-feedback','Conferindo pagamento no Mercado Pago...');
   const {data,error}=await client.functions.invoke('xrmovi-reconcile-subscription',{body:{company_id:cid}});
   if(error)throw error;
   if(data?.status==='active'){
    await refresh();
    await onDataChanged?.();
    feedback('xrm-bill-plan-feedback','Pagamento confirmado. Assinatura ativada com segurança.');
   }else if(data?.status==='pending'){
    feedback('xrm-bill-plan-feedback','Pagamento ainda não confirmado. Se a cobrança foi concluída, clique em Verificar pagamento. Para corrigir dados antes da aprovação, use Retomar pagamento pendente.');
   }
  }catch{
   feedback('xrm-bill-plan-feedback','Não foi possível conferir automaticamente o pagamento. Use Verificar pagamento antes de tentar de novo.',true);
  }
 }

 async function refresh(){
  historyRequest++;
  historyList.replaceChildren();
  const base=getCompany();if(!base||base.role!=='owner')return;
  const rid=++request;
  feedback('xrm-bill-feedback','Atualizando sua assinatura...');
  try{
   const {data,error}=await client.rpc('xrmovi_account_overview',{cid:base.id});
   if(rid!==request)return;
   if(error)throw error;
   render(data);
   if(history.open)void loadHistory();
   const checkoutReturn=new URLSearchParams(location.search).has('preapproval_id');
   if((!data?.effective_access||checkoutReturn)&&['pending','trial'].includes(data?.status)&&!checkedAfterReturn.has(base.id)){
    checkedAfterReturn.add(base.id);
    void reconcileOnce(base.id);
   }
  }catch(err){
   if(rid!==request)return;
   current=null;
   root.querySelector('#xrm-bill-quotas').replaceChildren();
   root.querySelector('#xrm-bill-companies').replaceChildren();
   feedback('xrm-bill-feedback',err?.message||'Área comercial indisponível.',true);
  }
 }
 nav?.addEventListener('click',()=>{void refresh()});
 document.getElementById('fleet-mobile-view')?.addEventListener('change',e=>{if(e.target.value==='subscription')void refresh()});
 return {refresh};
}
