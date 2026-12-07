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

async function fixture({width=390,admin=false}={}){
  const page=await browser.newPage({ viewport:{width,height:860}, serviceWorkers:'block' });
  await page.addInitScript(isAdmin=>{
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
      auth:{getUser:async()=>({data:{user:{id:'test-admin',email:'user@example.invalid'}}}),
        getSession:async()=>({data:{session:null}}), onAuthStateChange:()=>({})},
      rpc:async(name,args)=>{calls.push([name,args]);return {data:response[name]??[]};},
      functions:{invoke:async()=>({data:{enabled:false}})},
      channel:(name)=>({
        on(){return this;}, subscribe(fn){fn?.('SUBSCRIBED');return this;},
        presenceState:()=>({'online':[{id:'visitor-a'},{id:'visitor-a'},{id:'visitor-b'}],observer:[{}]}),
        track:()=>calls.push(['presence.track',name]),
      }),
      removeChannel:()=>{},
    };
  },admin);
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
