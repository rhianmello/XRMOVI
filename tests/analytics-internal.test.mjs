import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';

const read=path=>readFileSync(new URL('../'+path,import.meta.url),'utf8');
const analytics=read('analytics/xrmovi-analytics.js');
const admin=read('admin/index.html');
const auth=read('auth/public-auth.js');
const presence=read('analytics/xrmovi-presence.js').replace(/^import .*$/m,'');
const KEY='xrmovi_ga4_internal_admin_v1';

function boot(initial={},consent='denied') {
 const items=new Map(Object.entries(initial));
 const localStorage={
  getItem:key=>items.has(key)?items.get(key):null,
  setItem:(key,value)=>items.set(key,String(value)),
  removeItem:key=>items.delete(key)
 };
 const events=[];
 const window={gtag:(...args)=>events.push(args)};
 const document={readyState:'loading',cookie:'',addEventListener(){}};
 const source=analytics.replace(/\}\)\(\);\s*$/,'status = testConsent; loaded = true;})();');
 vm.runInNewContext(source,{
  window,document,localStorage,
  testConsent:consent,
  Date,JSON,Number,URL,URLSearchParams,setTimeout,clearTimeout,
  location:{hostname:'xrmovi.com.br',origin:'https://xrmovi.com.br',pathname:'/',search:''}
 });
 return {api:window.XrmoviAnalytics,items,events};
}

test('verified owner flag excludes only this browser and expires',()=>{
 const {api,items}=boot();
 assert.equal(api.isInternal(),false);
 api.setInternal(true);
 assert.equal(api.isInternal(),true);
 const saved=JSON.parse(items.get(KEY));
 assert.equal(saved.role,'platform_admin');
 assert.ok(saved.until>Date.now());
 assert.ok(saved.until<=Date.now()+14*24*60*60*1000+1000);
 api.setInternal(false);
 assert.equal(api.isInternal(),false);
 assert.equal(items.has(KEY),false);
});

test('expired or malformed internal flags are not honored',()=>{
 const expired=boot({[KEY]:JSON.stringify({role:'platform_admin',until:1})});
 assert.equal(expired.api.isInternal(),false);
 assert.equal(expired.items.has(KEY),false);
 const bad=boot({[KEY]:'not-json'});
 assert.equal(bad.api.isInternal(),false);
 const forgedRole=boot({[KEY]:JSON.stringify({role:'customer',until:Date.now()+60000})});
 assert.equal(forgedRole.api.isInternal(),false);
});

test('admin classification requires successful platform authorization',()=>{
 const proof="const check=await rpc('platform_is_admin');if(check!==true)throw Error(";
 assert.ok(admin.includes(proof));
 assert.ok(admin.indexOf("localStorage.setItem('"+KEY+"'")>admin.indexOf(proof));
 assert.match(admin,/localStorage\.removeItem\('xrmovi_ga4_internal_admin_v1'\)/);
 assert.match(auth,/if\(!adminError&&isAdmin===true\)\{\s*window\.XrmoviAnalytics\?\.setInternal\?\.\(true\)/);
});

test('analytics and attribution guard against owner/test traffic',()=>{
 assert.match(analytics,/function startTag\(\)\{\s*if\(loaded\|\|isInternal\(\)\)return;/);
 assert.match(analytics,/function track\(name,data\)\{\s*if\(status!=='accepted'\|\|isInternal\(\)/);
 assert.match(analytics,/function captureCampaign\(\)\{\s*if\(status!=='accepted'\|\|isInternal\(\)\)return;/);
 assert.match(analytics,/async function syncAttribution\(client\)\{\s*if\(status!=='accepted'\|\|isInternal\(\)/);
 assert.match(analytics,/async function syncPurchaseIdentity\(client\)\{\s*if\(isInternal\(\)/);
 assert.doesNotMatch(analytics,/gtag\('event','purchase'/);
});

test('verified platform administrators do not publish visits or operational presence',async()=>{
 for(const [isAdmin,expected] of [[true,[]],[false,['xrmovi_presence_ping','xrmovi_track_access','xrmovi-online-visitors-v1']]]){
  const calls=[];
  const db={
   auth:{getUser:async()=>({data:{user:{id:'synthetic',email:'user@example.invalid'}}})},
   async rpc(name){if(name==='xrmovi_platform_is_admin')return {data:isAdmin};calls.push(name);return {};},
   channel(name){calls.push(name);return {subscribe(){}};},
  };
  await vm.runInNewContext('(async()=>{'+presence+'})()',{
   createClient:()=>db,crypto:{randomUUID:()=>'local-test-id'},
   fetch:async()=>({ok:true,json:async()=>({})}),console,
   document:{visibilityState:'visible',querySelector:()=>null},
   window:{addEventListener(){},setInterval(){}},
   location:{pathname:'/v3/',hash:''},
   sessionStorage:{getItem(){},setItem(){}},
  });
  assert.deepEqual(calls,expected);
 }
});

test('commercial transition telemetry requires consent and records actual changes once per observation',()=>{
 const key='company-identifier-only-local';
 const rejected=boot();
 rejected.api.observeSubscription(key,'free');
 rejected.api.observeSubscription(key,'paid');
 assert.equal(rejected.events.length,0);
 assert.equal(rejected.items.size,0);
 const accepted=boot({},'accepted');
 for(const state of ['free','trial','paid','paid','blocked','free','free'])accepted.api.observeSubscription(key,state);
 assert.deepEqual(accepted.events.map(event=>event[1]),['xrmovi_upgrade_completed','xrmovi_downgrade_completed']);
 assert.ok(!JSON.stringify(accepted.events).includes(key));
});
