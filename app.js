// Delirium recognition survey: front end.
// Talks to the database only through the functions in supabase/schema.sql.
{
const CFG = window.SURVEY_CONFIG || {};
const LIVE = !!(CFG.supabaseUrl && CFG.supabaseKey);
const PREVIEW = new URLSearchParams(location.search).has('preview');
const FOLLOWUP = CFG.followUp !== false;
const STORE = 'delirium-survey-v1';

const ROWS = [
  ['age','Age',v=>v+' years'],
  ['cognition','Documented cognition',v=>({none:'No cognitive impairment recorded',dementia:'Dementia diagnosis on record'})[v]],
  ['collateral','Family or carer report',v=>({no_change:'No change from usual',gradual:'Gradual decline over the past 6 months',acute:'Sudden change since yesterday, worse at night',unavailable:'No one available to ask'})[v]],
  ['attention','Attention: months of the year backwards',v=>({normal:'Names 7 or more months correctly',impaired:'Starts but names fewer than 7',untestable:'Unable to start'})[v]],
  ['alertness','Alertness and behaviour',v=>({alert:'Alert and calm',drowsy:'Drowsy, wakes to voice',agitated:'Agitated, pulling at cannula'})[v]],
  ['sbp','Systolic BP',v=>v+' mmHg'],
  ['crp','CRP',v=>v+' mg/L']
];
const ATTS = ROWS.map(r=>r[0]);
const PRI = {age:.02,sbp:-.01,crp:.004,cognition:{dementia:.4},collateral:{gradual:.3,acute:1.5,unavailable:.4},attention:{impaired:1,untestable:1.5},alertness:{drowsy:.8,agitated:1}};
const ROLES = ['Consultant','Specialty registrar','Core or internal medicine trainee','Foundation doctor','GP','Medical student','Registered nurse','Advanced clinical practitioner','Other'];
const SPECS = ['Geriatric medicine','Acute or general internal medicine','Emergency medicine','Neurology','Psychiatry (including liaison)','Intensive care or anaesthetics','Surgery','General practice','Not yet specialised','Other'];
const YEARS = ['Still training (student)','Less than 2 years','2 to 5 years','6 to 10 years','More than 10 years'];
const TRAIN = ['Formal delirium training','Informal teaching only','None that I recall'];
const FREQ = ['Most working days','Weekly','Monthly','Rarely'];
const STMTS = [
  'Delirium is in itself harmful to the brain, beyond any underlying trigger or predisposing factors.',
  'Delirium is mainly a marker of how unwell a patient is.',
  'Picking up delirium changes how I manage a patient.',
  'In a person with dementia, delirium is mostly an unmasking of the dementia.'
];
const LIK = ['Strongly disagree','Disagree','Neutral','Agree','Strongly agree'];
const STEM = 'Two patients were admitted to an acute medical ward overnight after a fall at home. You are seeing both on the morning ward round. Anything not listed is unremarkable, and neither has had recent medication changes.';

const app = document.getElementById('app');
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c]);
const uid = () => (crypto.randomUUID ? crypto.randomUUID() : 'local-'+Math.random().toString(36).slice(2));

let D = null, S = null, t0 = 0, queue = [], flushing = false, saveFailed = false, busy = false;

// ---------- database calls ----------
async function rpc(name, body){
  const h = {'Content-Type':'application/json', apikey: CFG.supabaseKey};
  if (CFG.supabaseKey.startsWith('eyJ')) h.Authorization = 'Bearer ' + CFG.supabaseKey; // legacy anon key
  const r = await fetch(CFG.supabaseUrl.replace(/\/$/,'') + '/rest/v1/rpc/' + name, {method:'POST', headers:h, body:JSON.stringify(body)});
  const text = await r.text();
  if (!r.ok) throw new Error(text || ('HTTP ' + r.status));
  return text ? JSON.parse(text) : null;
}
function enqueue(name, body){ if (!LIVE) return; queue.push({name, body}); persist(); flush(); }
async function flush(){
  if (!LIVE || flushing) return;
  flushing = true;
  while (queue.length){
    let ok = false;
    for (let i = 0; i < 4 && !ok; i++){
      try { await rpc(queue[0].name, queue[0].body); ok = true; }
      catch(e){ if (/unknown_or_finished/.test(e.message)) { ok = true; break; } await new Promise(r=>setTimeout(r, 1000*(i+1))); }
    }
    if (!ok){ saveFailed = true; flushing = false; persist(); saveNote(); return; }
    queue.shift(); persist();
  }
  saveFailed = false; flushing = false; saveNote();
}
function saveNote(){
  if (S && S.step === 'done') return render();
  noteText();
}
function noteText(){
  const el = document.getElementById('savenote');
  if (el) el.textContent = saveFailed ? 'Connection problem: your answers are kept on this device and will be sent when you continue.' : '';
}

// ---------- local copy, so a refresh resumes ----------
function persist(){ try { localStorage.setItem(STORE, JSON.stringify({S, queue})); } catch(e){} }
function loadSaved(){
  try {
    const x = JSON.parse(localStorage.getItem(STORE) || 'null');
    if (x && x.S && x.S.respID && Date.now() - Date.parse(x.S.started) < 864e5) return x;
  } catch(e){}
  return null;
}

// ---------- survey state ----------
function fresh(){
  return {step:'consent', respID:null, block:null, tasks:[], ti:0, ans:[], about:{}, att:{}, consent:false,
          started:new Date().toISOString(), finished:null, device:(innerWidth<600?'phone':innerWidth<1000?'tablet':'desktop'),
          prac:null, cur:null};
}
function buildTasks(block){
  const base = D.blocks[block-1].map((pair,i)=>({type:'main', src:i+1, pair}));
  const flip = Math.random() < .5;
  const chk = {type:'check', src:0, pair: flip ? [D.attention_check[1], D.attention_check[0]] : D.attention_check};
  const rep = {type:'repeat', src:3, pair:[base[2].pair[1], base[2].pair[0]]};
  return base.slice(0,6).concat([chk], base.slice(6), [rep]).map((x,i)=>({...x, qID:i+1}));
}
async function ensureStarted(){
  if (S.respID) return true;
  if (LIVE){
    try {
      const r = await rpc('start_response', {p_device:S.device, p_test:PREVIEW});
      S.respID = r.resp_id; S.block = r.block;
    } catch(e){
      S.startError = /survey_closed/.test(e.message) ? 'closed' : 'network';
      return false;
    }
  } else {
    S.respID = uid(); S.block = 1 + Math.floor(Math.random()*D.blocks.length);
  }
  S.tasks = buildTasks(S.block); S.startError = null; persist();
  return true;
}

// ---------- views ----------
function opts(name, list, val){
  return '<div class="opts" role="group">' + list.map(o=>`<button type="button" class="opt" data-f="${name}" data-v="${esc(o)}" aria-pressed="${val===o}">${esc(o)}</button>`).join('') + '</div>';
}
function sheet(pair, sel){
  let h = '<div class="sheet" role="table" aria-label="Patient comparison"><div class="hd0"></div>';
  h += ['A','B'].map(s=>`<div class="hd ${s}"><div class="band ${s}"></div><b>Patient ${s}</b></div>`).join('');
  for (const [k,lab,f] of ROWS){
    h += `<div class="lab">${lab}</div>`;
    h += [0,1].map(i=>{const s=i?'B':'A'; return `<div class="v ${s}${sel===i?' sel'+s:''}">${esc(f(pair[i][k]))}</div>`;}).join('');
  }
  h += '<div class="lab">Your choice</div>';
  h += [0,1].map(i=>{const s=i?'B':'A'; return `<div class="v ${s}"><button type="button" class="pickbtn ${s}" data-pick="${i}" aria-pressed="${sel===i}">Patient ${s}</button></div>`;}).join('');
  return h + '</div>';
}
const V = {
consent(){
  const err = S.startError==='closed' ? '<p class="err">This survey is now closed. Thank you for your interest.</p>'
            : S.startError==='network' ? '<p class="err">We could not connect. Please check your connection and press Start again.</p>' : '';
  return `<h2>Before you start</h2>
<p>We are asking clinicians to compare short descriptions of pairs of older patients and say which is more likely to have delirium. There are no right or wrong answers: we want your clinical judgement.</p>
<div class="card"><p><b>What it involves.</b> About 10 minutes: a few questions about your role, 14 patient pairs, and 4 short statements.</p>
<p><b>Your data.</b> The survey is anonymous. We do not collect your name, email or IP address. Answers are stored securely and used only for research.</p>
<p><b>Taking part is voluntary.</b> You can stop at any time by closing the page. Answers from incomplete surveys may be kept.</p>
<p style="margin:0"><b>Questions?</b> Contact the study team at ${esc(CFG.contactEmail || '')}.</p></div>
<label class="check"><input type="checkbox" id="consent" ${S.consent?'checked':''}> I have read this information and agree to take part.</label>
<button class="go" id="next" ${S.consent&&!busy?'':'disabled'}>${busy?'Starting…':'Start'}</button>${err}`;
},
eligibility(){return `<h2>About your role</h2>
<label class="field">What is your current role?</label>${opts('role',ROLES,S.about.role)}
<label class="field">Do you currently work or study in the UK?</label>${opts('uk',['Yes','No'],S.about.uk)}
<button class="go" id="next" ${S.about.role&&S.about.uk?'':'disabled'}>Continue</button>`;},
ineligible(){return `<h2>Thank you for your interest</h2><p>This survey is for clinicians and students working in the UK, so we will not ask you any further questions.</p>`;},
about(){return `<h2>A little more about you</h2>
<label class="field" for="spec">Main specialty</label><select id="spec"><option value="">Choose…</option>${SPECS.map(s=>`<option ${S.about.specialty===s?'selected':''}>${esc(s)}</option>`).join('')}</select>
<label class="field" for="yrs">Time since qualifying</label><select id="yrs"><option value="">Choose…</option>${YEARS.map(s=>`<option ${S.about.years===s?'selected':''}>${esc(s)}</option>`).join('')}</select>
<label class="field">Have you had training on delirium?</label>${opts('training',TRAIN,S.about.training)}
<label class="field">How often do you assess older inpatients?</label>${opts('frequency',FREQ,S.about.frequency)}
<div class="hp" aria-hidden="true"><label>Leave this empty <input id="website" tabindex="-1" autocomplete="off"></label></div>
<button class="go" id="next" ${S.about.specialty&&S.about.years?'':'disabled'}>Continue</button>`;},
intro(){const sel=S.prac; return `<h2>How the patient pairs work</h2>
<p>You will see 14 pairs of patients. For each pair, choose the patient you think is <b>more likely to have delirium right now</b>. Both may seem likely or unlikely: pick the more likely one anyway.</p>
<div class="stem">${STEM}</div>
<h3>Practice pair (not scored)</h3>${sheet(D.practice, sel)}
<p class="note" style="margin-top:12px">Go with your first clinical impression. Most people take 20 to 40 seconds per pair.</p>
<button class="go" id="next" ${sel===null?'disabled':''}>Start the 14 pairs</button>`;},
task(){const t=S.tasks[S.ti], c=S.cur||{}, s=c.choice===0?'A':'B'; return `<div class="stem">${STEM}</div>
<h2>Which patient is more likely to have delirium right now?</h2>${sheet(t.pair, c.choice ?? null)}
${FOLLOWUP&&c.choice!=null?`<div class="fu"><label class="field">For Patient ${s}, would you record delirium as a diagnosis or start your delirium care pathway?</label>${opts('fu',['Yes','No'],c.fu)}</div>`:''}
<button class="go" id="next" ${c.choice!=null&&(!FOLLOWUP||c.fu)?'':'disabled'}>${S.ti+1<S.tasks.length?'Next pair':'Continue'}</button><p class="savenote" id="savenote"></p>`;},
attitudes(){return `<h2>Your views on delirium</h2><p>How far do you agree with each statement?</p>
${STMTS.map((st,i)=>`<p class="stmt">${i+1}. ${esc(st)}</p><div class="likert" role="group">${LIK.map(l=>`<button type="button" class="opt" data-f="att${i+1}" data-v="${l}" aria-pressed="${S.att['att'+(i+1)]===l}">${l}</button>`).join('')}</div>`).join('')}
<button class="go" id="next" ${STMTS.every((_,i)=>S.att['att'+(i+1)])?'':'disabled'}>Finish</button>`;},
done(){
  if (LIVE && (queue.length || flushing) && !saveFailed) return `<h2>Saving your answers…</h2><p class="note">This takes a moment. Please keep this page open.</p>`;
  if (LIVE && saveFailed) return `<h2>We could not save your last answers</h2><p>Your answers are kept on this device. Please check your connection and try again.</p><button class="go" id="retry">Try again</button>`;
  return `<h2>Thank you, that's everything</h2><p>Your answers have been recorded. You can close this page.</p>${PREVIEW?review():''}`;
}
};

// ---------- preview-only review panel ----------
function u(p){let x=0; for (const a of ATTS){const pr=PRI[a]; x += typeof pr==='number' ? pr*p[a] : (pr[p[a]]||0);} return x;}
function rowsCSV(){
  const out=[['respID','block','qID','task_type','design_q','altID','choice','followup','rt_ms',...ATTS].join(',')];
  for (const a of S.ans){const t=S.tasks[a.qID-1];
    t.pair.forEach((p,i)=>out.push([S.respID,S.block,a.qID,t.type,t.src,i+1,a.choice===i?1:0,a.choice===i?a.fu:'',a.rt,...ATTS.map(k=>p[k])].join(',')));}
  return out.join('\n');
}
function review(){
  const ty = a => S.tasks[a.qID-1].type;
  const chk = S.ans.find(a=>ty(a)==='check'), ct = chk && S.tasks[chk.qID-1];
  const chkOK = ct && u(ct.pair[chk.choice]) > u(ct.pair[1-chk.choice]);
  const rep = S.ans.find(a=>ty(a)==='repeat'), orig = S.ans.find(a=>ty(a)==='main' && S.tasks[a.qID-1].src===3);
  const same = rep && orig && rep.choice !== orig.choice; // sides are swapped in the repeat
  return `<div class="card" style="margin-top:28px"><h3 style="margin-top:0">Preview only: what was recorded</h3>
<p class="note">${LIVE?'Saved to the database as test data (is_test = true).':'Demo mode: nothing was saved.'} Respondents never see this panel.</p>
<table><tbody><tr><td>Respondent</td><td class="n">${esc(S.respID)}, block ${esc(S.block)}</td></tr>
<tr><td>Attention check</td><td class="n"><span class="tag ${chkOK?'ok':''}">${chkOK?'Passed':'Failed'}</span></td></tr>
<tr><td>Repeated pair</td><td class="n"><span class="tag ${same?'ok':''}">${same?'Consistent':'Changed answer'}</span></td></tr></tbody></table>
<h3>Choice rows</h3><pre id="csv1"></pre></div>`;
}

// ---------- rendering and events ----------
function setProg(){
  const n = S.tasks.length || 14;
  const done = {consent:0,eligibility:0,about:0,intro:0,task:S.ti,attitudes:n,done:n+1}[S.step] ?? 0;
  document.getElementById('prog').hidden = S.step==='consent' || S.step==='ineligible';
  document.getElementById('barfill').style.width = Math.round(100*done/(n+1)) + '%';
  document.getElementById('progtxt').textContent = S.step==='task' ? `Pair ${S.ti+1} of ${n}` : S.step==='done' ? 'Complete' : '';
  document.getElementById('blk').textContent = S.block ? 'Block ' + S.block : '';
}
function render(){
  app.innerHTML = V[S.step]();
  setProg();
  const pre = document.getElementById('csv1'); if (pre) pre.textContent = rowsCSV();
  bind(); noteText();
}
function go(step){ S.step = step; S.cur = null; t0 = performance.now(); persist(); render(); scrollTo({top:0}); }

function bind(){
  const nx = document.getElementById('next');
  const c = document.getElementById('consent');
  if (c) c.onchange = () => { S.consent = c.checked; nx.disabled = !c.checked; };
  for (const b of app.querySelectorAll('.opt[data-f]')) b.onclick = () => {
    const f = b.dataset.f, v = b.dataset.v;
    if (f==='fu') S.cur.fu = v; else if (f.startsWith('att')) S.att[f] = v; else S.about[f] = v;
    const y = scrollY; render(); scrollTo({top:y});
  };
  for (const b of app.querySelectorAll('[data-pick]')) b.onclick = () => {
    const i = +b.dataset.pick;
    if (S.step==='intro') S.prac = i;
    else { const p = S.cur; S.cur = {choice:i, fu: p && p.choice===i ? p.fu : undefined, rt: Math.round(performance.now()-t0)}; }
    const y = scrollY; render(); scrollTo({top:y});
  };
  for (const [id,key] of [['spec','specialty'],['yrs','years']]){
    const el = document.getElementById(id);
    if (el) el.onchange = () => { S.about[key] = el.value; nx.disabled = !(S.about.specialty && S.about.years); };
  }
  const rt = document.getElementById('retry');
  if (rt) rt.onclick = () => { saveFailed = false; render(); flush(); };
  if (!nx) return;
  nx.onclick = async () => {
    if (S.step==='consent'){
      busy = true; render();
      const ok = await ensureStarted(); busy = false;
      ok ? go('eligibility') : render();
    }
    else if (S.step==='eligibility'){
      if (S.about.uk==='No'){ enqueue('save_profile', {p_resp:S.respID, p_profile:S.about}); go('ineligible'); }
      else go('about');
    }
    else if (S.step==='about'){
      S.about.hp = (document.getElementById('website')||{}).value || '';
      enqueue('save_profile', {p_resp:S.respID, p_profile:S.about}); go('intro');
    }
    else if (S.step==='intro'){ S.ti = 0; go('task'); }
    else if (S.step==='task'){
      const t = S.tasks[S.ti], a = {qID:t.qID, choice:S.cur.choice, fu:S.cur.fu||'', rt:S.cur.rt};
      S.ans = S.ans.filter(x=>x.qID!==a.qID).concat([a]);
      enqueue('save_task', {p_resp:S.respID, p_q:t.qID, p_task_type:t.type, p_design_q:t.src, p_choice:a.choice, p_followup:a.fu, p_rt:a.rt, p_alts:t.pair});
      if (S.ti+1 < S.tasks.length){ S.ti++; go('task'); } else go('attitudes');
    }
    else if (S.step==='attitudes'){
      S.finished = new Date().toISOString();
      enqueue('finish_response', {p_resp:S.respID, p_attitudes:S.att}); go('done');
    }
  };
}

// ---------- preview tools ----------
async function autofill(){
  if (!(await ensureStarted())) return render();
  Object.assign(S.about, {role:'Specialty registrar', uk:'Yes', specialty:'Geriatric medicine', years:'6 to 10 years', training:'Informal teaching only', frequency:'Most working days', hp:''});
  S.consent = true; S.ans = [];
  enqueue('save_profile', {p_resp:S.respID, p_profile:S.about});
  for (const t of S.tasks){
    const pA = 1/(1+Math.exp(u(t.pair[1])-u(t.pair[0]))), ch = Math.random()<pA ? 0 : 1;
    const a = {qID:t.qID, choice:ch, fu: Math.random() < 1/(1+Math.exp(-(u(t.pair[ch])-1.8))) ? 'Yes' : 'No', rt: Math.round(12000+Math.random()*30000)};
    S.ans.push(a);
    enqueue('save_task', {p_resp:S.respID, p_q:t.qID, p_task_type:t.type, p_design_q:t.src, p_choice:a.choice, p_followup:a.fu, p_rt:a.rt, p_alts:t.pair});
  }
  STMTS.forEach((_,i)=>{ S.att['att'+(i+1)] = LIK[1+Math.floor(Math.random()*4)]; });
  S.ti = S.tasks.length-1; S.finished = new Date().toISOString();
  enqueue('finish_response', {p_resp:S.respID, p_attitudes:S.att});
  go('done');
}

// ---------- start ----------
(async () => {
  const banner = document.getElementById('banner');
  if (!LIVE){ banner.hidden = false; banner.textContent = 'Demo mode: not connected to a database, so answers are not saved.'; }
  if (PREVIEW){
    document.getElementById('proto').hidden = false;
    document.getElementById('pmode').textContent = LIVE ? 'Answers are saved as test data.' : 'Nothing is saved.';
    document.getElementById('skip').onclick = async () => {
      if (!(await ensureStarted())) return render();
      S.consent = true; S.about.uk = 'Yes'; S.ti = 0; S.ans = []; go('task');
    };
    document.getElementById('auto').onclick = autofill;
    document.getElementById('restart').onclick = () => { try{localStorage.removeItem(STORE);}catch(e){} queue = []; S = fresh(); go('consent'); };
  }
  try {
    const r = await fetch('design.json', {cache:'no-cache'});
    D = await r.json();
  } catch(e){
    app.innerHTML = '<p class="err">The survey could not load. Please refresh the page.</p>'; return;
  }
  const saved = loadSaved();
  if (saved && saved.S.step !== 'done' && saved.S.step !== 'ineligible'){ S = saved.S; queue = saved.queue || []; }
  else S = fresh();
  t0 = performance.now();
  render(); flush();
})();
}
