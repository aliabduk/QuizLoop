let revisionPlan;
async function previewPlan(minutes,cid){
  cid=cid || (dlg.open && document.querySelector("#plan-budget") && revisionPlan?.chapter);
  if(!cid)return chapterPicker("timed",null,minutes);
  revisionPlan=await rpc("chapter_plan",{minutes,cid});
  revisionPlan.chapter=cid;
  const {cards,samples,seconds}=revisionPlan;
  const groups=new Map();
  for(const c of cards){
    const name=chapterBy(c.chapter)?.name||"Chapter";
    groups.set(name,(groups.get(name)||0)+1);
  }
  modal("Short revision plan",'<form id="plan-budget"><label class="field">Time available (minutes)<input type="number" required min="5" max="60" name="minutes" value="'+minutes+'"></label><div class="plan-controls">'+[10,20,30].map(m=>'<button class="outline" type="button" data-plan-minutes="'+m+'">'+m+' min</button>').join("")+'<button class="outline">Update plan</button></div></form>'+
    (cards.length?'<section class="panel"><h3>'+cards.length+' questions · about '+Math.ceil(cards.length*seconds/60)+' min</h3><p>'+
    [["repeat","repeated misses"],["review","other due reviews"],["new","new"]].map(([key,name])=>cards.filter(c=>c.kind===key).length+" "+name).join(" · ")+'</p><p>'+Array.from(groups,([name,n])=>esc(name)+" ("+n+")").join(" · ")+'</p><small>'+
    (samples>=5?"Estimated from your recent practice pace.":"Estimated at 90 seconds per question until five timed answers are available.")+'</small></section><button class="primary" data-start-plan>Start this plan</button>':'<p>No questions fit this plan. Try a longer time or return when reviews are due.</p>'));
}
async function startPlan(){
  const plan=revisionPlan;
  if(!plan || plan.exam!==examState.active && examState.role!=="super")throw Error("Reopen the plan for your active exam.");
  session={level:"plan",plan,position:0,until:Date.now()+plan.minutes*60000,idx:0,hits:0};
  try{await loadCard();dlg.close();}catch(e){session=null;throw e;}
}
async function plannedCard(s,day_start){
  while(s.position<s.plan.cards.length && Date.now()<s.until){
    const entry=s.plan.cards[s.position];
    if(entry.early){
      const early=await rpc("card",{qid:entry.id});s.position++;
      if(early)return {...early,chapter:entry.chapter,early:true,answered_at:entry.answered_at};
      continue;
    }
    const card=await rpc("next",{scope:"question",item:s.plan.cards[s.position].id,day_start});
    s.position++;
    if(card)return card;
  }
  return null;
}
function stopAnswerClock(s){
  if(s?.clockStart!=null){s.activeMs+=performance.now()-s.clockStart;s.clockStart=null;}
}
document.addEventListener("visibilitychange",()=>{
  if(!session?.card || session.result || session.pending)return;
  if(document.hidden)stopAnswerClock(session);
  else if(session.clockStart==null)session.clockStart=performance.now();
});

document.addEventListener("input",e=>{
  if(e.target.closest("#plan-budget")){
    const start=document.querySelector("[data-start-plan]");
    if(start)start.disabled=Number(e.target.value)!==revisionPlan?.minutes;
  }
});
