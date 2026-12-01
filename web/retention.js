let goal, garden=[];
const zoneName=()=>Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
async function refreshHome(){
  const value=await rpc("bootstrap",{zone_name:zoneName()});
  data=value.dashboard;
  data.groups=data.groups.map(([subject,chapter,total,seen,learned,ready,missed])=>({subject,chapter,total,seen,learned,ready,missed}));studyTools=value.tools;goal=value.goal;garden=value.garden;
}
function dateForm(){
  return '<form class="plan-controls" data-date-form><label>Exam date <input required aria-label="Exam date" type="date" name="date" value="'+esc(goal.exam_date||"")+'"></label><button class="outline">Save</button>'+
    (goal.exam_date?'<button class="textbtn" type="button" data-clear-date>Clear date</button>':'')+'</form>';
}
function goalCard(){
  const delta=goal.delta==null?'':' ('+(goal.delta>=0?'+':'')+Number(goal.delta).toFixed(1)+' since last snapshot)';
  return '<section class="panel" id="goal">'+(goal.exam_date?'<strong>'+Math.max(0,goal.days_left)+' days left</strong> · ':'')+
    'Readiness '+Number(goal.readiness).toFixed(1)+'%'+delta+
    (goal.exam_date?'':'<button class="textbtn" data-show-date>Set your exam date</button>')+
    '<p>Today’s target · '+goal.done+' of '+goal.target+' done</p><progress aria-label="Daily practice target" value="'+goal.done+'" max="'+Math.max(1,goal.target)+'"></progress></section>';
}
function gardenCard(){
  const count=garden.reduce((n,c)=>n+c.fading+c.wilting,0);
  return '<section class="panel" id="garden"><h2>Memory garden</h2>'+data.subjects.map(s=>{
    const dots=garden.filter(c=>c.subject===s.id).map(c=>{
      const status=!c.total_attempted?'Not started':c.wilting/c.total_attempted>=0.2?'Wilting':(c.fading+c.wilting)/c.total_attempted>=0.25?'Fading':'Fresh';
      const name=(chapterBy(c.id)?.name||'Chapter')+' · '+status;
      return '<button class="garden-dot" data-state="'+status+'" title="'+esc(name)+'" aria-label="'+esc(name)+'" data-path="'+route("chapter",c.id)+'">'+({"Fresh":"●","Fading":"◐","Wilting":"◆","Not started":"○"})[status]+'</button>';
    }).join("");
    return dots?'<div class="dot-row"><strong>'+esc(s.name)+'</strong><div>'+dots+'</div></div>':'';
  }).join("")+'<small>● Fresh · ◐ Fading · ◆ Wilting · ○ Not started</small>'+
    (count?'<p><button class="outline" data-short="rescue">Rescue '+Math.min(5,count)+' fading '+(Math.min(5,count)===1?'memory':'memories')+'</button></p>':'')+'</section>';
}
function rhythmCard(){
  const week=goal.week.slice(-7),active=week.filter(d=>d.n>=3||d.covered).length,target=goal.settings.weekly_goal;
  const cell=(d,i,mini)=>{
    const state=d.n>=3?'active':d.covered?'covered':d.n?'started':'open',label=d.day+' · '+state+' · '+d.n+' answers';
    return '<span class="day-cell '+state+'" title="'+esc(label)+'" aria-label="'+esc(label)+'">'+(mini?'':["M","T","W","T","F","S","S"][i])+'</span>';
  };
  return '<section class="panel" id="rhythm"><h2>Weekly rhythm</h2><div class="rhythm-row"><span class="goal-ring" style="--fill:'+Math.min(100,100*active/target)+'%">'+(active?active+'/'+target:'·')+'</span><strong>'+(active?active+' of '+target+' days':target+' study days this week')+'</strong></div><div class="week-cells">'+week.map((d,i)=>cell(d,i,false)).join("")+'</div><small>Three answers make a study day. A day between two active days is covered.</small><div class="heatmap" aria-label="Last twelve weeks">'+goal.week.map((d,i)=>cell(d,i,true)).join("")+'</div></section>';
}
function prefs(){
  const s=goal.settings;
  return dateForm()+'<label class="field">Weekly study days<select id="weekly-goal">'+[3,4,5,6,7].map(n=>'<option '+(s.weekly_goal===n?'selected':'')+'>'+n+'</option>').join("")+'</select></label>'+
    '<label class="tick"><input type="checkbox" id="auto-advance" '+(s.auto_advance?'checked':'')+'> Advance after a correct answer</label>'+
    '<label class="tick"><input type="checkbox" id="remind-enabled" '+(s.remind_enabled?'checked':'')+'> Study reminders</label><small>Up to three reminders a week when a review would help. On iPhone, open the app from the Home Screen.</small>'+
    '<label class="field">Preferred reminder time (optional)<input id="remind-time" type="time" value="'+esc((s.remind_time||'').slice(0,5))+'"></label>';
}
async function savePrefs(input){
  const enabled=$("#remind-enabled");let subscription=null;
  try{
    if(input===enabled && enabled.checked){
      if(!window.RECALL_CONFIG.vapid || !("PushManager" in window) || !("Notification" in window))throw Error("Study notifications are unavailable on this device or deployment.");
      if(await Notification.requestPermission()!=="granted")throw Error("Study reminders need notification permission in browser settings.");
      const reg=await navigator.serviceWorker.ready;
      const key=Uint8Array.from(atob(window.RECALL_CONFIG.vapid.replace(/-/g,"+").replace(/_/g,"/")),c=>c.charCodeAt(0));
      subscription=(await reg.pushManager.getSubscription() || await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:key})).toJSON();
    }
    const options={weekly_goal:Number($("#weekly-goal").value),auto_advance:$("#auto-advance").checked,remind_enabled:enabled.checked,remind_time:$("#remind-time").value||null};
    await rpc("settings",{...options,subscription});
    Object.assign(goal.settings,options);
  }catch(err){account();toast(err.message);}
}
document.addEventListener("change",e=>{if(e.target.matches("#weekly-goal,#auto-advance,#remind-enabled,#remind-time"))savePrefs(e.target);});
async function setDate(date){
  await rpc("set_exam_date",{exam_date:date});await refreshHome();if(dlg.open)account();if(!session)render();
}
document.addEventListener("submit",e=>{if(e.target.matches("[data-date-form]")){e.preventDefault();e.stopImmediatePropagation();run(()=>setDate(new FormData(e.target).get("date")));}});
async function shortSession(mode){
  revisionPlan=await rpc("short_plan",{mode,quantity:mode==="quick"?3:5});
  if(!revisionPlan.cards.length && mode==="rescue")revisionPlan=await rpc("short_plan",{mode:"quick",quantity:3});
  await startPlan();
}
let lastLine="";
const phrases={
 fixed:["Fixed it. That one is yours now.","You remembered this time.","That review paid off.","Back in mind."],
 defeated:["Nemesis defeated.","Three recalls in a row.","This one has settled in."],
 held:["Held for {n} days. Your memory works.","Still there after {n} days.","Remembered across {n} days."]
};
function afterFeedback(s){
  const feedback=$(".feedback");
  if(s.result.celebration){
    const lines=phrases[s.result.celebration].filter(x=>x!==lastLine);
    lastLine=lines[Math.floor(Math.random()*lines.length)];
    const line=document.createElement("small");line.setAttribute("aria-live","polite");
    line.textContent=lastLine.replace("{n}",s.result.days)+(s.result.celebration==="defeated"&&s.result.days!=null?' '+s.result.days+' days since the last miss.':'');
    feedback.append(line);
  }
  if(s.pick!==s.result.answer)return;
  const card=s.card;
  const next=()=>{if(session===s && s.card===card && !dlg.open && !document.hidden)$('[data-action="next"]')?.click();};
  if(goal.settings.auto_advance)s.timer=setTimeout(next,1500);
  feedback.onclick=e=>{
    if(e.target.closest("button,figure"))return;
    if(goal.settings.auto_advance){clearTimeout(s.timer);return;}
    next();
  };
}
document.addEventListener("keydown",e=>{
  if(!session?.card || busy || dlg.open || e.repeat || e.altKey || e.ctrlKey || e.metaKey || e.target.closest("input,textarea,select,[contenteditable=true]"))return;
  const k=e.key.toLowerCase(),idx=/^[1-4]$/.test(k)?Number(k)-1:"abcd".indexOf(k);
  let el;
  if(k.length===1 && idx>=0 && !session.result)el=document.querySelectorAll("[data-pick]")[idx];
  else if(session.result && ["enter"," "].includes(k))el=$('[data-action="next"]');
  else if(k==="s"||k==="f")el=$('[data-mark="'+(k==="s"?"saved":"flagged")+'"]');
  if(el){e.preventDefault();el.click();}
});
async function deepLink(){
  if(location.hash!=="#Dashboard?rescue=1")return;
  history.replaceState(null,"","#Dashboard");
  await shortSession("rescue");
}
navigator.serviceWorker?.addEventListener("message",e=>{if(e.data==="rescue" && !session && !busy && data)run(()=>shortSession("rescue"));});
function conceptField(value){
  return '<label class="field">Concept (optional)<input name="concept" maxlength="120" list="concept-options" value="'+esc(value)+'"></label><datalist id="concept-options"></datalist>';
}
async function fillConcepts(cid){
  const list=document.querySelector(dlg.open?"#dialog #concept-options":"#editor #concept-options");if(!list)return;
  list.dataset.chapter=cid||"";list.replaceChildren();
  if(!cid)return;
  const entries=await rpc("concepts",{cid});
  if(list.isConnected && list.dataset.chapter===cid)for(const name of entries){const option=document.createElement("option");option.value=name;list.append(option);}
}
document.addEventListener("input",e=>{
  if(e.target.closest("#editor")&&["chapter","subject"].includes(e.target.name)){
    const f=e.target.form,subject=data.subjects.find(s=>s.name===f.elements.subject.value.trim());
    const cid=data.chapters.find(c=>c.subject===subject?.id && c.name===f.elements.chapter.value.trim())?.id;
    fillConcepts(cid).catch(err=>toast(err.message));
  }
});

function kindField(value){
  const labels={"":"Automatic","conceptual":"Theory or concept","mental":"Mental math","written":"Needs pen and paper"};
  return '<label class="field">Question type<select name="kind">'+Object.entries(labels).map(([k,label])=>
    '<option value="'+k+'" '+((value||"")===k?'selected':'')+'>'+label+'</option>').join("")+'</select></label>';
}
