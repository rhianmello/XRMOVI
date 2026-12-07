const { test,before,after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');

const root=path.resolve(__dirname,'../..');
const origin='https://xrmovi.test';
const types={'.html':'text/html','.js':'text/javascript','.css':'text/css','.json':'application/json','.svg':'image/svg+xml'};
let browser;
before(async()=>{browser=await chromium.launch({headless:true})});
after(async()=>{await browser?.close()});

async function fixture({width=390,admin=false,rpcResults={},rpcErrors={},managed=false}={}){
  const page=await browser.newPage({ viewport:{width,height:860}, serviceWorkers:'block' });
  await page.addInitScript(({isAdmin,rpcResults,rpcErrors,managed})=>{
    window.calls=[];
    const response={
      xrmovi_platform_is_admin:isAdmin,
      xrmovi_commercial_admin_overview:{ accounts:[{id:'a1',owner_id:'holder',email:'holder@example.invalid',
        companies:[{ id:'c1',name:'Empresa sintética' }]}], summary:{}, payments:[],requests:[],revenue:[] },
      xrmovi_admin_freemium_overview:{accounts:1,free:1,active_daily:1,demand:[{feature:'financial',companies:1}],
        funnel:{free_created:1,no_checkout:0,checkout_started:1,awaiting_payment:0,closed_without_payment:1,confirmed_payment:0}},
      xrmovi_marketing_admin_dashboard_verified:{campaigns:[]},
    };
    window.testClient={
      auth:{getUser:async()=>({data:{user:{id:'test-admin',email:'user@example.invalid',
        app_metadata:managed?{xrmovi_staff_managed_company_id:'c1'}:{}}}}),
        getSession:async()=>({data:{session:null}}), onAuthStateChange:()=>({})},
      rpc:async(name,args)=>{
        calls.push([name,args]);
        if(rpcErrors[name])return {error:rpcErrors[name]};
        return {data:rpcResults[name]??response[name]??[]};
      },
      functions:{invoke:async()=>({data:{enabled:false}})},
      channel:(name)=>({
        on(){return this;}, subscribe(fn){fn?.('SUBSCRIBED');return this;},
        presenceState:()=>({'online':[{id:'visitor-a'},{id:'visitor-a'},{id:'visitor-b'}],observer:[{}]}),
        track:()=>calls.push(['presence.track',name]),
      }),
      removeChannel:()=>{},
    };
  },{isAdmin:admin,rpcResults,rpcErrors,managed});
  await page.route('**/*',route=>{
    const url=new URL(route.request().url());
    if(url.hostname==='esm.sh'&&url.pathname.includes('supabase-js')){
      return route.fulfill({contentType:'text/javascript',body:'export function createClient(){return window.testClient;}'});
    }
    if(url.origin!==origin)return route.fulfill({status:404,body:''});
    const name=url.pathname.endsWith('/')?url.pathname+'index.html':url.pathname;
    const file=path.resolve(root,name.slice(1));
    if(!file.startsWith(root+path.sep)||!fs.statSync(file,{throwIfNoEntry:false})?.isFile()){
      return route.fulfill({status:404,body:''});
    }
    return route.fulfill({contentType:types[path.extname(file)]||'application/octet-stream',body:fs.readFileSync(file)});
  });
  return page;
}

function operationContext(grants,{tier='pro',role='collaborator',credentials={ready:true}}={}){
  return {
    credentials,
    companies:[{id:'c1',name:'Empresa de teste',tier,role,status:'active',
      permissions:grants.map(([module,operation])=>({module,operation}))}],
  };
}

test('operational Free route offers Pro to the owner before querying operational data',async()=>{
  const page=await fixture({
    rpcResults:{xrmovi_app_access_context:operationContext([],{tier:'free',role:'owner'})},
  });
  try {
    for(const route of ['operacoes.html','os.html']){
      await page.goto(origin+'/v3/'+route);
      const link=page.getByRole('link',{name:'Conhecer o Pro em Minha assinatura'});
      await link.waitFor();
      assert.equal(await link.getAttribute('href'),'./#subscription');
      assert.equal(await page.locator('#moduleData').isVisible(),false);
      assert.deepEqual(await page.evaluate(()=>calls.map(([name])=>name)),['xrmovi_app_access_context']);
    }
  } finally { await page.close(); }
});

test('operational orders allow delegated creation and keep existing orders read-only',async()=>{
  const context=operationContext([['work_orders','view'],['work_orders','create']]);
  const page=await fixture({rpcResults:{
    xrmovi_app_access_context:context,
    xrmovi_os_list:[{id:'o1',code:'OS-00001',title:'Revisão programada',category:'frota',priority:'baixa',status:'aberta'}],
  }});
  try {
    await page.goto(origin+'/v3/os.html');
    await page.getByRole('button',{name:'Visualizar'}).click();
    assert.equal(await page.getByRole('button',{name:'Salvar OS'}).isDisabled(),true);
    await page.getByRole('button',{name:'Cancelar'}).click();
    await page.getByRole('button',{name:'+ Nova OS',exact:true}).click();
    assert.equal(await page.locator('#vehicle').isDisabled(),true);
    await page.getByLabel('Título do serviço').fill('Serviço delegado');
    await page.getByRole('button',{name:'Salvar OS'}).click();
    await page.getByText('Ordem de serviço salva.').waitFor();
    const calls=await page.evaluate(()=>window.calls);
    assert.equal(calls.find(([name])=>name==='xrmovi_os_save')[1].p_title,'Serviço delegado');
    assert.equal(calls.some(([name])=>name==='xrmovi_my_vehicles'),false);
  } finally { await page.close(); }
});

test('operational inventory and checklist grants work without access to orders',async()=>{
  const context=operationContext([
    ['stock_management','view'],['stock_management','edit'],['operations_checklist','view'],['checklist_responses','create'],
  ]);
  const page=await fixture({rpcResults:{
    xrmovi_app_access_context:context,
    xrmovi_operations_list:[{id:'r1',title:'Registro operacional',status:'aberto',quantity:1}],
    xrmovi_checklist_items:[{id:'i1',label:'Conferir luzes'}],
  }});
  try {
    await page.goto(origin+'/v3/operacoes.html');
    await page.getByRole('button',{name:'Movimentar',exact:true}).waitFor();
    assert.equal(await page.locator('#add').isDisabled(),true);
    assert.equal(await page.getByRole('button',{name:'Inspeções da frota'}).isVisible(),false);
    await page.getByRole('button',{name:'Checklists de veículos'}).click();
    await page.getByRole('button',{name:'Itens',exact:true}).click();
    await page.getByText('Conferir luzes').waitFor();
    assert.equal(await page.getByRole('button',{name:'+ Adicionar item',exact:true}).isVisible(),false);
    await page.getByRole('button',{name:'Registrar',exact:true}).click();
    await page.waitForFunction(()=>calls.some(([name])=>name==='xrmovi_checklist_answer_add'));
    const calls=await page.evaluate(()=>window.calls);
    assert.equal(calls.some(([name])=>name==='xrmovi_os_list'),false);
    assert.equal(calls.find(([name])=>name==='xrmovi_checklist_answer_add')[1].p_item,'i1');
  } finally { await page.close(); }
});

test('operational legacy fallback is unavailable to managed accounts and on unexpected failures',async()=>{
  const rpcResults={xrmovi_my_companies:[{id:'c1',name:'Empresa legada',role:'owner'}]};
  for(const [managed,code,fallback] of [[false,'PGRST202',true],[true,'PGRST202',false],[false,'42501',false]]){
    const page=await fixture({managed,rpcResults,rpcErrors:{xrmovi_app_access_context:{code,message:'Acesso indisponível'}}});
    try {
      await page.goto(origin+'/v3/os.html');
      if(fallback)await page.locator('#moduleData').waitFor();
      else await page.getByText(/Acesso indisponível/).waitFor();
      const names=await page.evaluate(()=>calls.map(([name])=>name));
      assert.equal(names.includes('xrmovi_my_companies'),fallback);
      assert.equal(names.includes('xrmovi_os_list'),fallback);
    } finally { await page.close(); }
  }
});

test('operational route sends a managed temporary password session to first access',async()=>{
  const page=await fixture({managed:true,rpcResults:{
    xrmovi_app_access_context:operationContext([],{credentials:{ready:false,password_change_required:true}}),
  }});
  try {
    await page.route(origin+'/v3/',route=>route.fulfill({contentType:'text/html',body:'<h1>Entrada do painel</h1>'}));
    await page.goto(origin+'/v3/operacoes.html');
    await page.waitForURL(origin+'/v3/');
    await page.getByText('Entrada do painel').waitFor();
  } finally { await page.close(); }
});

test('public Free CTA opens signup and the Pro simulator reflects the seven-vehicle price',async()=>{
  const page=await fixture();
  try {
    await page.goto(origin+'/');
    await page.getByRole('button',{name:'Recusar',exact:true}).click();
    await page.getByText(/três veículos e três motoristas ativos/).first().waitFor();
    await page.locator('#fleet-cars').fill('7');
    await page.waitForFunction(()=>document.querySelector('[data-fleet-price]').textContent.includes('37,90'));
    const trial=new URL(await page.locator('[data-fleet-trial]').getAttribute('href'),origin);
    assert.equal(trial.searchParams.get('vehicles'),'7');
    assert.equal(trial.searchParams.get('trial'),'1');
    await page.locator('#inicio a[href*="signup=1"]').first().click();
    await page.getByRole('button',{name:'Criar minha conta',exact:true}).waitFor();
    assert.equal(await page.locator('#xrm-confirm-row').isVisible(),true);
    assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+2));
  } finally {await page.close();}
});

test('CEO sees filtered Freemium metrics and observes online visitors without publishing presence',async()=>{
  const page=await fixture({width:1280,admin:true});
  try {
    await page.goto(origin+'/admin/');
    await page.waitForFunction(()=>document.querySelector('#k-online').textContent==='2');
    await page.locator('[data-tab="conversions"]').click();
    const panel=page.locator('#xrm-ceo-freemium');
    await panel.getByText('Relatórios profissionais · 1',{exact:true}).waitFor();
    const closed=panel.locator('.conversion-metric').filter({hasText:'Tentativas encerradas sem confirmação'});
    assert.equal(await closed.locator('strong').textContent(),'1');
    const awaiting=panel.locator('.conversion-metric').filter({hasText:'Aguardando pagamento'});
    assert.equal(await awaiting.locator('strong').textContent(),'0');
    await panel.getByLabel('Plano',{exact:true}).selectOption('free');
    await panel.getByLabel('Empresa',{exact:true}).selectOption('c1');
    await panel.getByRole('button',{name:'Aplicar filtros'}).click();
    assert.deepEqual(await page.evaluate(()=>calls.filter(([name])=>name==='xrmovi_admin_freemium_overview').at(-1)[1]),
      {p_days:30,p_tier:'free',p_state:null,p_classification:null,p_company:'c1',p_recent:null});
    assert.equal(await page.evaluate(()=>calls.some(([name])=>name==='presence.track')),false);
  } finally {await page.close();}
});

test('a regular authenticated user cannot load commercial metrics or the online counter',async()=>{
  const page=await fixture();
  try {
    await page.goto(origin+'/admin/');
    await page.getByText('Usuário não autorizado como administrador da plataforma.').waitFor();
    assert.deepEqual(await page.evaluate(()=>calls.map(([name])=>name)),['xrmovi_platform_is_admin']);
    assert.equal(await page.locator('#xrm-ceo-freemium').isVisible(),false);
  } finally {await page.close();}
});
