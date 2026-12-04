import assert from 'node:assert/strict';
import { readFile, stat } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { extname, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const origin = 'https://xrmovi-integration.test';
const root = fileURLToPath(new URL('../../',import.meta.url));
const mime = {'.html':'text/html','.js':'text/javascript','.css':'text/css','.json':'application/json','.svg':'image/svg+xml'};
const clientModule = `
export function createClient() {
  return {
    auth: { getUser: () => window.xrmLocalAuth(), signOut: async () => ({}), onAuthStateChange: () => ({}) },
    rpc: (name,args) => window.xrmLocalRpc(name,args),
    functions: { invoke: async () => ({data:{enabled:false}}) },
    storage: { from: () => ({}) },
    channel: () => ({on(){return this;},subscribe(){return this;},presenceState(){return {};}}),
    removeChannel: () => {},
  };
}`;

async function openBrowser(browser,{authUrl,restUrl},actor,route,sourceRoot=root) {
    const page=await browser.newPage({viewport:{width:1366,height:860},serviceWorkers:'block'});
    const request = async (url,body) => {
      const headers={Authorization:'Bearer '+actor.token,'Content-Type':'application/json'};
      const options = body===undefined?{headers}:{method:'POST',headers,body:JSON.stringify(body)};
      const response=await fetch(url,{...options,signal:AbortSignal.timeout(10000)});
      const data=await response.json().catch(()=>null);
      return response.ok?{data}:{error:data};
    };
    await page.exposeFunction('xrmLocalAuth',async()=>{
      const result=await request(authUrl+'/user');
      return result.error?result:{data:{user:result.data}};
    });
    await page.exposeFunction('xrmLocalRpc', (name,args)=>request(restUrl+'/rpc/'+name,args||{}));
    await page.route('**/*',async interception=>{
      const url=new URL(interception.request().url());
      if(url.hostname==='esm.sh'&&url.pathname.includes('supabase-js')){
        return interception.fulfill({contentType:'text/javascript',body:clientModule});
      }
      if(url.origin!==origin)return interception.fulfill({status:404,body:''});
      const filename=url.pathname.endsWith('/')?url.pathname+'index.html':url.pathname;
      const file=resolve(sourceRoot,filename.slice(1));
      if(!file.startsWith(sourceRoot.replace(/[\\/]+$/,'')+sep)||!(await stat(file).catch(()=>null))?.isFile()){
        return interception.fulfill({status:404,body:''});
      }
      return interception.fulfill({contentType:mime[extname(file)]||'application/octet-stream',body:await readFile(file)});
    });
    await page.goto(origin+route);
    const consent=page.getByRole('button',{name:'Recusar',exact:true});
    if(await consent.isVisible())await consent.click();
    return page;
}

export async function runBrowserCommercialRoles({ authUrl, restUrl, freeOwner, proOwner, employee, collaborator, ceo }) {
  const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
  const browser = await chromium.launch({headless:true});
  const open=(actor,route)=>openBrowser(browser,{authUrl,restUrl},actor,route);
  try {
    const free=await open(freeOwner,'/v3/');
    await free.waitForFunction(()=>document.body.dataset.xrmTier==='free',null,{timeout:8000});
    await free.locator('.fleet-main-nav [data-view="financial"]').click();
    await free.getByRole('heading',{name:'Relatórios profissionais',exact:true}).waitFor({timeout:6000});
    await free.locator('.fleet-main-nav [data-view="drivers"]').click();
    for (const name of ['Motorista A','Motorista B','Motorista C','Motorista D']) {
      await free.locator('#driver-new').click();
      assert.equal(await free.locator('#v3-edit-form input[type="file"]').count(),0);
      await free.locator('#v3-edit-form input[name="name"]').fill(name);
      await free.locator('#v3-edit-form button[type="submit"]').click();
      if(name!=='Motorista D'){
        await free.locator('#v3-edit-overlay').waitFor({state:'hidden',timeout:6000});
        await free.locator('#view-drivers').getByText(name,{exact:true}).filter({visible:true}).first().waitFor({timeout:6000});
      }
    }
    await free.locator('#v3-edit-form [data-quota-offer="drivers"]').waitFor({timeout:6000});
    assert.match(await free.locator('#v3-edit-feedback').textContent(),/Limite de motoristas/);
    await free.locator('#v3-edit-close').click();
    await free.locator('.fleet-main-nav [data-view="assets"]').click();
    for(const plate of ['TST1A21','TST1A22','TST1A23','TST1A24']){
      const form=free.locator('#v3-edit-form');
      await free.locator('#assets-actions button').click();
      assert.equal(await form.locator('input[type="file"], select[name="oil_enabled"]').count(),0);
      assert.equal(await form.getByRole('button',{name:/Programar alertas de troca de óleo/}).isVisible(),true);
      await form.locator('input[name="plate"]').fill(plate);
      await form.locator('input[name="brand"]').fill('Marca de teste');
      await form.locator('input[name="model"]').fill('Modelo de teste');
      await form.locator('button[type="submit"]').click();
      if(plate!=='TST1A24')await free.locator('#v3-edit-overlay').waitFor({state:'hidden',timeout:6000});
    }
    await free.locator('#v3-edit-form [data-quota-offer="vehicles"]').waitFor({timeout:6000});
    assert.match(await free.locator('#v3-edit-feedback').textContent(),/Limite de veículos/);
    await free.close();

    const pro=await open(proOwner,'/v3/#staff');
    await pro.waitForFunction(()=>document.body.dataset.xrmTier==='pro',null,{timeout:8000});
    await pro.getByText('Administrador da frota',{exact:true}).waitFor({timeout:6000});
    await pro.close();

    const delegated=await open(employee,'/v3/#subscription');
    await delegated.waitForFunction(()=>document.body.dataset.xrmTier==='pro',null,{timeout:8000});
    assert.equal(await delegated.locator('#view-subscription').isVisible(),false);
    assert.equal(await delegated.locator('.fleet-main-nav [data-view="subscription"]').isVisible(),false);
    await delegated.close();

    const worker=await open(collaborator,'/v3/#staff');
    await worker.waitForFunction(()=>document.body.dataset.xrmTier==='pro',null,{timeout:8000});
    assert.equal(await worker.locator('#view-assets').isVisible(),true);
    assert.equal(await worker.locator('#assets-actions button').count(),0);
    assert.equal(await worker.locator('#view-staff').isVisible(),false);
    await worker.close();

    const management=await open(ceo,'/admin/');
    await management.waitForFunction(()=>Boolean(localStorage.getItem('xrmovi_ga4_internal_admin_v1')),null,{timeout:8000});
    const result=await management.evaluate(()=>window.xrmLocalRpc('xrmovi_admin_freemium_overview',{}));
    assert.equal(result.data.accounts,2);
    assert.equal(result.data.linked_employees,2);
    await management.close();
    console.log('OK: Chromium → Auth/PostgREST para titular Free, titular em Pro trial, gestor, colaborador e CEO. Três veículos e três motoristas cadastrados, quarta tentativa de cada tipo bloqueada.');
  } finally {await browser.close();}
}

export async function runBrowserLegacyCompatibility({authUrl,restUrl,holder,legacyRoot}) {
  const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
  const browser=await chromium.launch({headless:true});
  try {
    for(const sourceRoot of [legacyRoot,root]){
      const page=await openBrowser(browser,{authUrl,restUrl},holder,'/v3/#subscription',sourceRoot);
      await page.locator('#xrm-bill-status').getByText('Ativa',{exact:true}).waitFor({timeout:8000});
      assert.match(await page.locator('#xrm-bill-price').textContent(),/19,90/);
      assert.equal(await page.locator('#xrm-bill-cancel-section').isVisible(),true);
      await page.locator('.fleet-main-nav [data-view="assets"]').click();
      await page.locator('#view-assets').getByText('LEG1A23',{exact:true}).filter({visible:true}).first().waitFor({timeout:6000});
      await page.close();
    }
    console.log('OK: UI publicada 8bd297a e candidata acessam o backend migrado, mantendo assinatura ativa a R$ 19,90 e veículo legado visível.');
  } finally {await browser.close();}
}
