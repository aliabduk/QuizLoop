let weekly = {pins:[], topics:[], activity:[], upcoming:[]};
let outlineSubject = "", expandedChapter = "", importPreview = null;

function weekChapters(){
  const byId = new Map(data.chapters.map(c=>[c.id,{...c, fresh:0,due:0,seen:0,total:0,answers:0,misses:0,topics:[],upcoming:0}]));
  for(const g of data.groups){
    const c=byId.get(g.chapter);
    if(c) Object.assign(c,{fresh:g.total-g.seen,due:g.ready-g.total+g.seen,total:g.total,seen:g.seen});
  }
  for(const t of weekly.topics) byId.get(t.chapter)?.topics.push(t);
  for(const a of weekly.activity){
    const c=byId.get(a.chapter);
    if(c){c.answers+=a.answers;c.misses+=a.misses;}
  }
  for(const row of weekly.upcoming) if(byId.has(row.chapter)) byId.get(row.chapter).upcoming+=row.n;
  return [...byId.values()].map(c=>({...c, unread:c.topics.filter(t=>!t.read).length}));
}

function topicDifficulty(t){return t.difficulty??3;}
function topicWeight(t){
  // Zero-mark topics retain a small reading allowance. Missing marks use one.
  return Math.max(0.5,t.marks??1)*topicDifficulty(t);
}
function topicOrder(a,b){
  return topicDifficulty(b)-topicDifficulty(a)||topicWeight(b)-topicWeight(a)||a.label.localeCompare(b.label);
}
function actionable(c){
  return c.topics.filter(t=>!t.read || t.seen<t.total || t.due>0 || t.upcoming>0);
}
function chapterPriority(c){
  const topics=actionable(c);
  return {difficulty:Math.max(1,...topics.map(topicDifficulty),topics.length?1:3),
    weight:topics.length?topics.reduce((n,t)=>n+topicWeight(t),0):Math.max(1,Number(c.weightage)||1)*3};
}
function chapterOrder(a,b){
  const x=chapterPriority(a),y=chapterPriority(b);
  return y.difficulty-x.difficulty || y.weight-x.weight || b.misses-a.misses || a.answers-b.answers || a.name.localeCompare(b.name);
}
function chapterFocus(rows){
  const hasWork=c=>c && (c.fresh||c.due||c.unread||c.upcoming);
  const chosen=weekly.pins.map(id=>rows.find(c=>c.id===id)).filter(hasWork);
  const pending=rows.filter(c=>!chosen.includes(c)&&(c.fresh||c.unread||c.due||c.upcoming)).sort(chapterOrder);
  const add=c=>{if(c && chosen.length<3 && !chosen.includes(c))chosen.push(c);};
  add(pending[0]);
  if(!chosen.some(c=>c.due))add(pending.find(c=>c.due));
  if(!chosen.some(c=>c.fresh||c.unread))add(pending.find(c=>c.fresh||c.unread));
  pending.forEach(add);
  return chosen.sort(chapterOrder);
}

function remainingBlocks(focus){
  const readDays=new Set(weekly.topics.map(t=>t.read_day).filter(Boolean));
  const days=goal.week.slice(-7), daily=goal.settings.study_minutes||60;
  const studied=d=>d.n>=3||d.covered||readDays.has(d.day);
  const used=weekly.activity.filter(a=>a.day===goal.today).reduce((n,a)=>n+a.seconds,0);
  const availableToday=Math.max(0,daily-Math.round(used/60));
  const past=days.filter(d=>d.day<goal.today && studied(d)).length;
  const slots=days.filter(d=>d.day>=goal.today && (d.day!==goal.today||availableToday>0));
  const count=Math.min(slots.length,Math.max(0,goal.settings.weekly_goal-past-(availableToday===0?1:0)));
  const budget=focus.map(c=>({...c,work:0,topics:c.topics.map(t=>({...t}))}));
  const forecast=new Set(),blocks=[];
  for(let i=0;i<count;i++){
    const index=count===1?0:Math.round(i*(slots.length-1)/(count-1));
    const day=slots[index].day;
    for(const r of weekly.upcoming){
      const key=r.chapter+'/'+r.day;
      if(r.day>day||forecast.has(key))continue;
      const c=budget.find(c=>c.id===r.chapter);
      if(c)c.due+=r.n;
      forecast.add(key);
    }
    const pool=budget.filter(c=>c.fresh||c.due||c.unread);
    // First pass covers each focus chapter. Subsequent blocks favour chapters
    // receiving fewer minutes relative to their exam marks and difficulty.
    pool.sort((a,b)=>(a.work/chapterPriority(a).weight)-(b.work/chapterPriority(b).weight)||chapterOrder(a,b));
    const available=day===goal.today?availableToday:daily;
    const selected=pool.slice(0,Math.min(2,available)).sort(chapterOrder);
    let balance=available, combined=selected.reduce((sum,c)=>sum+chapterPriority(c).weight,0);
    for(const [j,c] of selected.entries()){
      const weightShare=chapterPriority(c).weight;
      const allowance=j===selected.length-1?balance:Math.max(1,Math.min(balance-1,Math.round(balance*weightShare/combined)));
      const topics=actionable(c).sort(topicOrder).slice(0,Math.min(3,allowance));
      const minutes=Math.min(allowance,c.unread?allowance:Math.ceil(1.5*(c.due+c.fresh)));
      const reading=topics.find(t=>!t.read);
      const questionTime=reading?Math.floor(minutes/2):minutes;
      const capacity=Math.max(0,Math.floor(questionTime/1.5));
      const due=Math.min(capacity,c.due),fresh=Math.min(capacity-due,c.fresh);
      const allocations=[];
      let remaining=minutes,weight=topics.reduce((n,t)=>n+topicWeight(t),0);
      for(const [j,t] of topics.slice(0,minutes).entries()){
        const reserve=Math.min(topics.length,minutes)-j-1;
        const n=reserve?Math.min(remaining-reserve,Math.max(1,Math.round(remaining*topicWeight(t)/weight))):remaining;
        allocations.push({label:t.label,minutes:n});remaining-=n;weight-=topicWeight(t);
      }
      blocks.push({day,c,due,fresh,reading:reading?.label,minutes,allocations});
      c.work+=minutes;c.due-=due;c.fresh-=fresh;
      if(reading){reading.read=true;c.unread--;}
      balance-=minutes;combined-=weightShare;
    }
  }
  return blocks;
}
function syllabusPage(){
  return '<div class="intro"><h1>Subjects</h1><p>Choose a subject to view its chapters and practise questions.</p></div>'+
    '<input class="findstudy" id="library-search" type="search" aria-label="Search subjects and chapters" placeholder="Search subjects and chapters" value="'+esc(librarySearch)+'">'+
    '<div id="matches">'+matchingRows()+'</div>';
}

function revisionPage(){
  const rows=data.chapters.map(chapter=>{
    const m=metrics("chapter",chapter.id),fresh=m.total-m.seen,due=Math.max(0,m.ready-fresh);
    return {...chapter,m,due};
  }).filter(c=>c.due>0).sort((a,b)=>b.due-a.due||a.name.localeCompare(b.name));
  const total=rows.reduce((n,c)=>n+c.due,0);
  return '<div class="intro"><h1>Revision</h1><p>'+total+' questions are due across '+rows.length+' chapters.</p></div>'+
    (rows.length?'<div class="catalogue">'+rows.map(c=>'<button class="catalogrow" data-practice="revision" data-id="'+esc(c.id)+'"><span class="tile sage">'+icon("clock",22)+'</span><span class="rowbody"><strong>'+esc(c.name)+'</strong><small>'+esc(subjectBy(c.subject)?.name||"")+' · '+c.due+' due for review</small>'+bar(c.m)+'</span><span class="chev">›</span></button>').join("")+'</div>':'<section class="panel"><h2>You are all caught up</h2><p>No chapter has a review due right now. Continue with fresh practice instead.</p><button class="primary" data-action="start">Start practice</button></section>');
}

function chapterPicker(mode,subject,minutes){
  const rows=weekChapters().filter(c=>(!subject||c.subject===subject) && (mode==='rescue'?c.seen||c.fresh:c.fresh||c.due));
  const focus=new Set(chapterFocus(weekChapters()).map(c=>c.id));
  rows.sort((a,b)=>Number(focus.has(b.id))-Number(focus.has(a.id))||a.name.localeCompare(b.name));
  modal('Choose one chapter',rows.map(c=>'<button class="focusrow" data-session-chapter="'+esc(c.id)+'" data-mode="'+esc(mode)+'" data-minutes="'+Number(minutes||10)+'"><span>'+esc(c.name)+'<small>'+esc(subjectBy(c.subject)?.name)+(focus.has(c.id)?' · Weekly focus':'')+'</small></span></button>').join('')||'<p>No eligible chapters in this scope.</p>');
}

function outlineImport(){
  importPreview=null;
  modal('Import syllabus','<p>Upload an Excel or CSV file using Subject, Chapter, Topic and Marks. Chapter must match the Chapter column used in the question bank. Topic and Marks are optional syllabus details; repeat the chapter for each topic. Older templates using Deck are also accepted as Chapter.</p><button class="textbtn" data-outline-template>Download template</button>'+
   (examState.role==='super'?'<label class="field">Assign to exam<select id="outline-exam"><option value="">Shared catalogue</option>'+examOptions(examState.exams,examState.active)+'</select></label>':'')+
   '<label class="field">Syllabus file<input id="outline-file" type="file" accept=".xlsx,.xls,.csv"></label><p id="outline-preview" role="status"></p><button class="primary" disabled data-outline-save>Import rows</button>');
}
function parseOutline(grid){
  const headers=(grid.shift()||[]).map(x=>String(x).trim().toLowerCase());
  const s=headers.indexOf('subject'),
        hasChapter=headers.includes('chapter'),
        hasDeck=headers.includes('deck'),
        c=hasChapter?headers.indexOf('chapter'):headers.indexOf('deck'),
        d=(hasChapter && hasDeck)?headers.indexOf('deck'):-1,
        t=headers.indexOf('topic');
  if(s<0||c<0)throw Error('Include Subject and Chapter column headers. (Legacy Deck is also accepted.)');
  const m=headers.indexOf('marks'),rows=[],weights=new Map();
  grid.forEach((r,i)=>{
    if(!r.some(x=>String(x??'').trim()))return;
    const [subject,chapter,topic]=[s,c,t].map(k=>k>=0?String(r[k]??'').trim():'');
    const deck=d>=0?String(r[d]??'').trim():'';
    if(!subject||!chapter||[subject,chapter,deck,topic].some(v=>v.length>120))throw Error('Check subject, chapter, deck and topic on row '+(i+2)+'.');
    const raw=m>=0?String(r[m]??'').trim():'',marks=raw===''?null:Number(raw);
    if(marks!==null && (!Number.isFinite(marks)||marks<0||marks>10000))throw Error('Invalid marks on row '+(i+2)+'.');
    const key=JSON.stringify([subject,chapter,(topic||chapter).toLowerCase()]);
    if(marks!==null && weights.has(key)&&weights.get(key)!==marks)throw Error('Conflicting marks on row '+(i+2)+'.');
    if(marks!==null)weights.set(key,marks);
    rows.push({subject,chapter,deck,topic,marks});
  });
  if(!rows.length||rows.length>5000)throw Error('Upload 1 to 5000 syllabus rows.');
  return rows;
}
document.addEventListener('change',async e=>{
  const el=e.target;
  if(el.dataset.topicMarks){
    if(busy||!el.validity.valid){render();return;}
    await run(async()=>{try{await rpc('topic_marks',{topic_id:el.dataset.topicMarks,exam_marks:el.value===''?null:Number(el.value)});await refreshHome();}finally{render();}});return;
  }
  if(el.id==='daily-minutes'||el.dataset.rateTopic){
    const minutes=el.id==='daily-minutes'?Number(el.value):null,rating=el.dataset.rateTopic?Number(el.value):null;
    if(busy|| (minutes!==null&&(!Number.isInteger(minutes)||minutes<10||minutes>480)) || rating===0){render();return;}
    await run(async()=>{try{await rpc('study_preference',{topic_id:el.dataset.rateTopic||null,rating,minutes});await refreshHome();}finally{render();}});return;
  }
  if(el.id==='outline-subject'){outlineSubject=el.value;expandedChapter='';render();}
  if(el.dataset.reading){
    const checked=el.checked;
    if(busy){el.checked=!checked;return;}
    await run(async()=>{try{await rpc('syllabus_edit',{op:checked?'read':'unread',cid:el.dataset.id,topic_id:el.dataset.reading});await refreshHome();render();}catch(err){el.checked=!checked;throw err;}});
  }
  if(el.id==='outline-file'){
    const file=el.files[0];importPreview=null;$('[data-outline-save]').disabled=true;
    if(!file)return;
    try{
      await loadExcel();const wb=XLSX.read(await file.arrayBuffer(),{type:'array'});
      const rows=parseOutline(XLSX.utils.sheet_to_json(wb.Sheets[wb.SheetNames[0]],{header:1,defval:''}));
      if(!el.isConnected||el.files[0]!==file)return;
      const decks=new Set(rows.map(r=>JSON.stringify([r.subject,r.chapter]))).size;
      importPreview=rows;$('#outline-preview').textContent=rows.length+' rows · '+decks+(decks===1?' deck':' decks');
      $('[data-outline-save]').disabled=false;
    }catch(err){if(el.isConnected && el.files[0]===file)$('#outline-preview').textContent=err.message;}
  }
});
async function syllabusClick(b){
  const v=b.dataset;
  if('outlineImport' in v)outlineImport();
  else if('outlineTemplate' in v){
    await loadExcel();const book=XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(book,XLSX.utils.aoa_to_sheet([['Subject','Chapter','Topic','Marks'],['Industrial Engineering','Linear Programming','Duality',4],['Industrial Engineering','Linear Programming','Sensitivity analysis',6]]),'Syllabus');
    XLSX.writeFile(book,'Quiz_Loop_Syllabus.xlsx');
  }else if('outlineSave' in v){
    if(!importPreview)return true;
    const n=await rpc('import_outline',{items:importPreview,target_exam:examState.role==='super'?($('#outline-exam').value||null):examState.active});
    await refreshHome();dlg.close();render();toast(n+' syllabus rows imported.');
  }else if(v.focusOp){
    await rpc('syllabus_edit',{op:v.focusOp,cid:v.id});await refreshHome();render();
  }else if(v.expand){expandedChapter=expandedChapter===v.expand?'':v.expand;render();}
  else if(v.outlineOpen){expandedChapter=v.outlineOpen;outlineSubject=chapterBy(expandedChapter)?.subject;render();$('#syllabus-list').scrollIntoView();}
  else if(v.sessionChapter){
    const cid=v.sessionChapter;
    if(v.mode==='timed')await previewPlan(Number(v.minutes),cid);
    else if(['quick','rescue'].includes(v.mode))await shortSession(v.mode,cid);
    else{await start('chapter',cid,v.mode==='paperless');dlg.close();}
  }else return false;
  return true;
}
