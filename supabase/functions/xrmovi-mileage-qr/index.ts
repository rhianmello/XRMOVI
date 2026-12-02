import { createClient } from 'npm:@supabase/supabase-js@2.57.4';

const allowedOrigins = new Set(['https://frota.nospassa.com.br','https://www.frota.nospassa.com.br','https://xrmovi.com.br','https://www.xrmovi.com.br']);
const cors = { 'Access-Control-Allow-Origin':'https://xrmovi.com.br','Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Vary':'Origin','Cache-Control':'no-store' };
function respond(value:unknown,status=200,origin=''){return new Response(JSON.stringify(value),{status,headers:{...cors,'Access-Control-Allow-Origin':allowedOrigins.has(origin)?origin:'https://xrmovi.com.br','Content-Type':'application/json; charset=utf-8','Referrer-Policy':'no-referrer'}})}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
function supabaseService(){
 const api=Deno.env.get('SUPABASE_URL');
 const secrets=Deno.env.get('SUPABASE_SECRET_KEYS');
 const key=(secrets?JSON.parse(secrets)?.default:undefined)||Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
 if(!api||!key)throw Error('Integração indisponível');
 return createClient(api,key,{auth:{autoRefreshToken:false,persistSession:false}});
}
Deno.serve(async(req:Request)=>{
 const origin=req.headers.get('origin')||'';
 const reply=(value:unknown,status=200)=>respond(value,status,origin);
 if(origin&&!allowedOrigins.has(origin))return reply({error:'Origem não permitida'},403);
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers:{...cors,'Access-Control-Allow-Origin':allowedOrigins.has(origin)?origin:'https://xrmovi.com.br'}});
 if(req.method!=='POST')return reply({error:'Método não permitido'},405);

 try{
  const db=supabaseService();
  const media=req.headers.get('content-type')||'';
  if(media.includes('application/json')){
   const {token}=await req.json();
   if(typeof token!=='string'||!uuid.test(token))return reply({error:'QR Code inválido'},400);
   const {data,error}=await db.rpc('xrmovi_qr_vehicle_info',{token});
   if(error||!data)return reply({error:'QR Code expirado ou não encontrado'},404);
   return reply({vehicle:data});
  }
  if(!media.includes('multipart/form-data'))return reply({error:'Envie dados e foto do painel'},415);
  const requestBytes=Number(req.headers.get('content-length')||'0');
  if(requestBytes>5242880+65536)return reply({error:'Envie uma foto de até 5 MB.'},413);
  const body=await req.formData();
  const token=String(body.get('token')||'');
  const kind=String(body.get('kind')||'km');
  const person=String(body.get('driver')||'').trim();
  const meter=Number(body.get('meter'));
  const file=body.get('photo');
  if(kind==='fuel'||kind==='oil'){
   const date=String(body.get('date')||''),meter=Number(body.get('meter')),liters=Number(body.get('liters')),cost=Number(body.get('cost')),station=String(body.get('station')||'').trim(),oilType=String(body.get('oil_type')||'').trim(),notes=String(body.get('notes')||'').trim(),file=body.get('photo');
   if(!uuid.test(token)||person.length<2||person.length>100||!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(date)||!Number.isFinite(meter)||meter<0||!(file instanceof File)||file.size<100||file.size>5242880)return reply({error:'Confira o nome, a data, o KM e a foto (até 5 MB).'},400);
   if(kind==='fuel'&&(!(liters>0)||!(cost>=0)||station.length<2))return reply({error:'Informe litros, valor e posto.'},400);
   if(kind==='oil'&&oilType.length<2)return reply({error:'Informe o tipo de óleo.'},400);
   const supported=new Map([['image/jpeg','jpg'],['image/png','png'],['image/webp','webp']]);
   if(!supported.has(file.type))return reply({error:'Use JPG, PNG ou WEBP.'},400);
   const bin=new Uint8Array(await file.slice(0,12).arrayBuffer());
   const valid=(file.type==='image/jpeg'&&bin[0]===255&&bin[1]===216&&bin[2]===255)||(file.type==='image/png'&&bin[0]===137&&bin[1]===80&&bin[2]===78)||(file.type==='image/webp'&&String.fromCharCode(...bin.slice(0,4))==='RIFF'&&String.fromCharCode(...bin.slice(8,12))==='WEBP');
   if(!valid)return reply({error:'Arquivo de imagem inválido.'},400);
   const {data:vehicle,error:lookupError}=await db.rpc('xrmovi_qr_vehicle_info',{token});
   if(lookupError||!vehicle?.id)return reply({error:'QR Code inválido ou revogado'},404);
   const path=`qr-services/${vehicle.id}/${crypto.randomUUID()}.${supported.get(file.type)}`;
   const {error:uploadError}=await db.storage.from('xrmovi-odometer-proof').upload(path,file,{contentType:file.type,cacheControl:'0',upsert:false});
   if(uploadError)return reply({error:'Não foi possível armazenar o comprovante.'},503);
   const {error:saveError}=await db.rpc('xrmovi_qr_service_submit',{token,p_kind:kind,p_driver:person,p_date:date,p_meter:meter,p_liters:kind==='fuel'?liters:null,p_cost:Number.isFinite(cost)?cost:null,p_station:kind==='fuel'?station:null,p_oil_type:kind==='oil'?oilType:null,p_notes:notes,p_photo:path});
   if(saveError){await db.storage.from('xrmovi-odometer-proof').remove([path]);return reply({error:saveError.message||'Não foi possível registrar.'},400)}
   return reply({ok:true,status:'pending',kind});
  }
  if(!uuid.test(token)||!person||person.length>100||person.length<2||!Number.isFinite(meter)||meter<0||meter>1e7||!(file instanceof File)||file.size<100||file.size>5242880)return reply({error:'Confira o QR Code, seu nome, o KM total e a foto (até 5 MB).'},400);
  const supported=new Map([['image/jpeg','jpg'],['image/png','png'],['image/webp','webp']]);
  if(!supported.has(file.type))return reply({error:'Use foto JPG, PNG ou WEBP.'},400);
  const bin=new Uint8Array(await file.slice(0,12).arrayBuffer());
  const jpeg=bin[0]===255&&bin[1]===216&&bin[2]===255;
  const png=bin[0]===137&&bin[1]===80&&bin[2]===78&&bin[3]===71;
  const webp=String.fromCharCode(...bin.slice(0,4))==='RIFF'&&String.fromCharCode(...bin.slice(8,12))==='WEBP';
  if(!(jpeg||png||webp)||(file.type==='image/jpeg'&&!jpeg)||(file.type==='image/png'&&!png)||(file.type==='image/webp'&&!webp))return reply({error:'Arquivo não é uma imagem válida.'},400);
  const {data:vehicle,error:lookupError}=await db.rpc('xrmovi_qr_vehicle_info',{token});
  if(lookupError||!vehicle?.id)return reply({error:'QR Code inválido ou revogado'},404);
  const path=`qr/${vehicle.id}/${crypto.randomUUID()}.${supported.get(file.type)}`;
  const {error:uploadError}=await db.storage.from('xrmovi-odometer-proof').upload(path,file,{contentType:file.type,cacheControl:'0',upsert:false});
  if(uploadError)return reply({error:'Não foi possível armazenar a foto. Tente novamente.'},503);
  const {data:result,error:reportError}=await db.rpc('xrmovi_qr_submit',{token,p_meter:meter,p_driver:person,p_photo:path});
  if(reportError){await db.storage.from('xrmovi-odometer-proof').remove([path]);return reply({error:reportError.message||'Não foi possível registrar a leitura.'},400);}
  return reply({ok:true,status:result?.status,reason:result?.reason||null,vehicle:vehicle.plate});
 }catch{return reply({error:'Não foi possível concluir o envio da leitura.'},500)}
});
