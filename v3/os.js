import{createClient}from 'https://esm.sh/@supabase/supabase-js@2.58.0';
import { operationalCompanies, operationalDenial, operationalGrant } from './operational-access.js?v=20261207-1';

const $=id=>document.getElementById(id),fmt=n=>Number(n||0).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
let sb,companies=[],cid=null,orders=[],vehicles=[],editing=null,request=0;
const company=()=>companies.find(item=>item.id===cid);
const can=(operation)=>operationalGrant(company(),'work_orders',operation);
const notice=t=>{$('notice').textContent=t};
async function rpc(name,args={}){const{data,error}=await sb.rpc('xrmovi_'+name,args);if(error)throw error;return data}
function option(value,label){const e=document.createElement('option');e.value=value;e.textContent=label;return e}
async function init(){const{data:{user}}=await sb.auth.getUser();$('signin').classList.toggle('hidden',!!user);$('workspace').classList.toggle('hidden',!user);if(!user)return;companies=await operationalCompanies(rpc,user);if(!companies.length){notice('Nenhuma empresa associada. Crie sua empresa na página principal.');return}const selected=cid;const sel=$('company');sel.replaceChildren(...companies.map(c=>option(c.id,c.name)));cid=companies.some(c=>c.id===selected)?selected:companies[0].id;sel.value=cid;await load()}
async function load() {
  const current=++request, companyId=cid;
  $('moduleData').hidden=true;
  $('add').disabled=true;
  $('editor').close();
  orders=[];
  vehicles=[];
  if (!can('view')) {
    operationalDenial($('notice'),company());
    return;
  }
  notice('Consultando ordens...');
  const result=await Promise.allSettled([
    rpc('os_list',{cid:companyId}),
    operationalGrant(company(),'vehicles') ? rpc('my_vehicles',{cid:companyId}) : [],
  ]);
  if (current!==request) return;
  if (result[0].status==='rejected') {
    notice('Falha ao consultar: '+result[0].reason.message);
    return;
  }
  orders=result[0].value||[];
  vehicles=result[1].status==='fulfilled' ? result[1].value||[] : [];
  notice(result[1].status==='rejected' ? result[1].reason.message : '');
  $('add').disabled=!can('create');
  $('moduleData').hidden=false;
  render();
}
function render(){const q=$('search').value.toLowerCase(),status=$('status').value,category='frota';const filtered=orders.filter(o=>(!status||o.status===status)&&(o.category==='frota'||!!o.vehicle_id)&&[o.code,o.title,o.assigned_to,o.location].join(' ').toLowerCase().includes(q));$('total').textContent=filtered.length;$('open').textContent=filtered.filter(o=>o.status==='aberta').length;$('progress').textContent=filtered.filter(o=>o.status==='em_execucao').length;$('done').textContent=filtered.filter(o=>o.status==='concluida').length;const rows=$('rows');rows.replaceChildren();const canEdit=can('edit');
for(const o of filtered){const tr=document.createElement('tr');for(const val of [o.code,o.title,'Frota',o.priority,o.assigned_to||'—',o.due_date||'—',o.status,fmt(o.actual_cost)]){const td=document.createElement('td');td.textContent=val;if(val===o.priority||val===o.status){const span=document.createElement('span');span.textContent=val.replaceAll('_',' ');span.className='tag '+val;td.replaceChildren(span)}tr.append(td)}const action=document.createElement('td'),b=document.createElement('button');b.textContent=canEdit?'Editar':'Visualizar';b.onclick=()=>showEditor(o);action.append(b);tr.append(action);rows.append(tr)}$('empty').classList.toggle('hidden',filtered.length!==0)}
function showEditor(record=null){if($('moduleData').hidden)return;editing=record;const f=$('osForm');f.reset();$('editorTitle').textContent=record?'Ordem '+record.code:'Nova ordem de serviço';const select=$('vehicle');select.replaceChildren(option('','Sem veículo'),...vehicles.map(v=>option(v.id,v.plate+' — '+v.model)));if(record)for(const [key,value] of Object.entries({title:record.title,description:record.description,category:record.category,priority:record.priority,status:record.status,vehicle:record.vehicle_id,location:record.location,assigned:record.assigned_to,due:record.due_date,estimate:record.estimated_cost,actual:record.actual_cost})){if(f.elements[key])f.elements[key].value=value??''}const writable=can(record?'edit':'create');for(const input of f.querySelectorAll('input,select,textarea'))input.disabled=!writable||(input===select&&!operationalGrant(company(),'vehicles'));f.querySelector('button[type=submit]').disabled=!writable;$('editor').showModal()}
$('company').onchange=async e=>{cid=e.target.value;await load()};$('search').oninput=render;$('status').onchange=render;$('refresh').onclick=load;$('add').onclick=()=>showEditor();$('cancel').onclick=()=>$('editor').close();
$('osForm').onsubmit=async e=>{e.preventDefault();if($('moduleData').hidden||!can(editing?'edit':'create'))return;const current=request;const button=e.target.querySelector('button[type=submit]');button.disabled=true;const f=new FormData(e.target),txt=k=>String(f.get(k)||'').trim(),numeric=k=>Number(f.get(k)||0);try{await rpc('os_save',{cid,p_id:editing?.id||null,p_title:txt('title'),p_description:txt('description'),p_category:editing?.category||'frota',p_priority:txt('priority'),p_status:txt('status'),p_vehicle:txt('vehicle')||null,p_location:txt('location'),p_assigned:txt('assigned'),p_due:txt('due')||null,p_estimate:numeric('estimate'),p_actual:numeric('actual')});if(current!==request)return;$('editor').close();await load();if(current+1===request&&!$('moduleData').hidden)notice('Ordem de serviço salva.')}catch(err){if(current===request)notice('Erro ao salvar: '+err.message)}finally{if(current===request)button.disabled=false}};
$('login').onsubmit=async e=>{e.preventDefault();const f=new FormData(e.target);const{error}=await sb.auth.signInWithPassword({email:String(f.get('email')).trim(),password:String(f.get('password'))});if(error)notice(error.message);else try{await init()}catch(err){notice(err.message)}};
try{const res=await fetch('./config.json',{cache:'no-store'});const cfg=await res.json();sb=createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);await init()}catch(err){notice('Não foi possível iniciar: '+err.message)}
