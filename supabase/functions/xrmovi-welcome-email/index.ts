import {createClient} from "npm:@supabase/supabase-js@2.58.0";
const response=(v:unknown,status=200)=>new Response(JSON.stringify(v),{status,headers:{"content-type":"application/json","cache-control":"no-store"}});
import { welcomeMessage } from "./message.ts";
import { sendSubscriptionNotices } from "./subscription-mail.mjs";
Deno.serve(async req=>{
 if(req.method!=="POST")return response({error:"Method not allowed"},405);
 const token=req.headers.get("x-xrmovi-worker-secret")||"";
 if(!/^[a-f0-9]{64}$/i.test(token))return response({error:"Unauthorized"},401);
 const url=Deno.env.get("SUPABASE_URL")||"";
 const key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")||"";
 if(!url||!key)return response({error:"Database unavailable"},503);
 const db=createClient(url,key,{auth:{persistSession:false}});
 const authClient=createClient(url,key,{auth:{persistSession:false}});
 const {data:authorized,error:authError}=await authClient.rpc("xrmovi_support_worker_authorized",{p_token:token});
 if(authError||authorized!==true)return response({error:"Unauthorized"},401);
 const apiKey=Deno.env.get("XRMOVI_RESEND_API_KEY")||"";
 const from=Deno.env.get("XRMOVI_SUPPORT_MAIL_FROM")||"";
 if(!apiKey.startsWith("re_")||!from.includes("@"))return response({status:"provider_not_configured",sent:0},503);
 const {data:items,error:claimError}=await db.rpc("xrmovi_welcome_mail_claim",{max_messages:10});
 if(claimError)return response({error:"Queue unavailable",detail:claimError.message},503);
 const subscription=sendSubscriptionNotices({
  rpc:(fn:string,args:Record<string,unknown>)=>db.rpc(fn,args),from,apiKey
 }).catch(()=>({status:"retry",sent:0,retries:0}));
 let sent=0,failed=0;
 for(const item of items||[]){
  let ok=false,providerId="",error="";
  try{
   const {data:accountStatus,error:statusError}=await db.rpc("xrmovi_welcome_account_status",{p_account_id:item.account_id});
   if(statusError)throw statusError;
   const { subject, html } = welcomeMessage(accountStatus);
   const r=await fetch("https://api.resend.com/emails",{method:"POST",headers:{"Authorization":"Bearer "+apiKey,"Content-Type":"application/json","Idempotency-Key":"xrmovi-welcome-"+item.account_id},body:JSON.stringify({from,to:[String(item.email)],subject,html}),signal:AbortSignal.timeout(12000)});
   const data=await r.json().catch(()=>({}));
   ok=r.ok&&typeof data.id==="string";providerId=ok?data.id:"";if(!ok)error="Email provider HTTP "+r.status;
  }catch(e){error=e instanceof Error?e.message:"Delivery error";}
  const {error:finishError}=await db.rpc("xrmovi_welcome_mail_finish",{p_id:item.id,p_sent:ok,p_provider_id:providerId,p_error:error});
  if(finishError){
   await subscription;
   return response({error:"Queue finalization failed"},503);
  }
  if(ok)sent++;else failed++;
 }
 return response({status:"processed",sent,failed,subscription:await subscription});
});
