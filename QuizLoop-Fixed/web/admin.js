const sections = [
  ["syllabus","Syllabus management","book"],
  ["catalogue","Catalogue","layers"],["questions","Add question","book"],["import","Excel import & export","matrix"],
  ["review","Review queue","check"],["users","Users","user"],["exams","Exams","calendar"]
];
let browseSubject="", pendingNodes=null;
const selectedChapters=new Set();
const columnFilters={subject:"",chapter:""};
const noun=k=>k;
const nodes=k=>data[k+"s"];
const node=(k,id)=>nodes(k).find(x=>x.id===id);
function uiButton(label,attrs,style="outline") {
  return '<button type="button" class="'+style+'" '+attrs+'>'+esc(label)+'</button>';
}
function adminLink(slug,label,style="outline") {return uiButton(label,'data-path="Admin/'+slug+'"',style);}
function adminWorkspace() {
  const allowed=sections.filter(([key])=>examState.role==="super" || ["syllabus","questions","import","catalogue"].includes(key));
  const slug=location.hash.split("/")[1] || "";
  const entry=allowed.find(([key])=>key===slug);
  if(!entry) return '<h1>Administration</h1>'+examBanner()+'<div class="admin-launch">'+allowed.map(([key,title,symbol])=>
    '<button class="work-card" data-path="Admin/'+key+'"><span class="tile sage">'+icon(symbol)+'</span><strong>'+title+
    '</strong><span class="chev">›</span></button>').join("")+'</div>';
  let body="";
  if(slug==="syllabus") body=syllabusManagement();
  if(slug==="catalogue") body=catalogueEditor();
  if(slug==="questions" || slug==="import") {adminMode=slug==="import"?"Excel import":"Question";if(slug==="import")loadExcel().catch(e=>toast(e.message));body=admin();}
  if(slug==="users") body=accountManagement();
  if(slug==="exams") body=examManagement();
  if(slug==="review") body=reviewQueue();
  const nav='<nav class="work-nav" aria-label="Admin sections">'+allowed.map(([key,title,symbol])=>
    '<button data-path="Admin/'+key+'" '+(key===slug?'aria-current="page"':'')+'>'+icon(symbol,16)+esc(title)+'</button>').join("")+'</nav>';
  return back("Admin","Administration")+nav+'<h1>'+entry[1]+'</h1>'+examBanner()+body;
}
function syllabusManagement(){
  const chapterCount=data.chapters.length;
  const subjectCount=data.subjects.length;
  const topicCount=weekly.topics.length;
  return '<section class="panel stack"><div><h2>Manage the exam syllabus</h2><p>Import the syllabus from an Excel or CSV file. Syllabus import creates or matches subjects and chapters and updates optional topic names and marks. It does not delete existing questions or practice history.</p></div>'+ 
    '<div class="admin-stats"><div><strong>'+subjectCount+'</strong><small>Subjects</small></div><div><strong>'+chapterCount+'</strong><small>Chapters</small></div><div><strong>'+topicCount+'</strong><small>Topic entries</small></div></div>'+ 
    '<div class="row"><button class="primary" data-outline-import>Import syllabus</button><button class="outline" data-outline-template>Download template</button></div>'+ 
    '<p class="muted">Use Catalogue to add, rename, move or merge subjects and chapters. Questions are organised directly under chapters. Use the Chapter column in the syllabus template so it matches the question bank; legacy Deck headings are still accepted.</p></section>';
}

function reviewQueue(){
  const rows=new Map(studyTools.flags.map(q=>[q.id,{prompt:q.prompt,flags:q.flags,reports:[]}]));
  for(const report of studyTools.reports){
    if(!rows.has(report.qid))rows.set(report.qid,{prompt:report.prompt,flags:0,reports:[]});
    rows.get(report.qid).reports.push(report);
  }
  if(!rows.size)return '<p class="panel muted">No flagged questions or open error reports.</p>';
  return '<section><input type="search" class="findstudy" data-admin-filter placeholder="Find question or report" aria-label="Find question or report">'+
    [...rows.entries()].map(([id,q])=>'<article class="exam-card" data-filter-item><h3>'+math(q.prompt)+'</h3>'+
      (q.flags?'<p>'+q.flags+(q.flags===1?' flag':' flags')+' '+uiButton("Review flag",'data-edit-flag="'+esc(id)+'"',"mini")+'</p>':'')+
      q.reports.map(r=>'<div class="report-note"><span>'+esc(r.note)+'</span>'+
        uiButton("Review report",'data-edit-report="'+esc(r.id)+'"',"mini")+'</div>').join("")+'</article>').join("")+'</section>';
}
function namePath(kind,id) {
  const x=node(kind,id);
  if(!x) return "";
  if(kind==="subject") return x.name;
  return namePath("subject",x.subject)+" / "+x.name;
}
function nodeAction(kind,id,op,label) {
  return uiButton(label,'data-node-action="'+op+'" data-kind="'+kind+'" data-id="'+esc(id)+'"',"mini");
}
function catalogueEditor() {
  const owner=examState.role==="super";
  const subject=node("subject",browseSubject)||data.subjects[0];
  browseSubject=subject?.id||"";
  const chapters=data.chapters.filter(c=>c.subject===browseSubject);
  for(const id of selectedChapters) if(!node("chapter",id)) selectedChapters.delete(id);
  function column(kind,items,title,canAdd){
    return '<section class="node-column"><header><h2>'+title+' <small>'+items.length+'</small></h2>'+
      (canAdd?nodeAction(kind,"","add","+ Add"):"")+'</header><input type="search" class="column-search" placeholder="Find '+title.toLowerCase()+'" aria-label="Find '+title.toLowerCase()+'" data-column-filter="'+kind+'" value="'+esc(columnFilters[kind])+'"><div class="card-list" data-scroll-kind="'+kind+'">'+items.map(x=>{
        const active=x.id===browseSubject ;
        const contents=kind==="chapter"?uiButton(x.name,'data-path="'+route("chapter",x.id)+'"',"node-name"):uiButton(x.name,'data-browse="'+kind+'" data-id="'+esc(x.id)+'"',"node-name");
        return '<article class="node-card'+(active?' chosen':'')+'" data-node="'+kind+'" data-id="'+esc(x.id)+'"'+
          (x.name.toLowerCase().includes(columnFilters[kind].toLowerCase())?'':' hidden')+(owner && kind!=="subject"?' draggable="true"':'')+'><div class="node-title">'+
          (owner && kind==="chapter"?'<input type="checkbox" aria-label="Select '+esc(x.name)+' for merge" data-select-chapter="'+esc(x.id)+'" '+(selectedChapters.has(x.id)?"checked":"")+'>':'')+
          contents+'</div>'+(owner?'<div class="node-actions">'+nodeAction(kind,x.id,"rename","Edit")+
          (kind!=="subject"?nodeAction(kind,x.id,"move","Move"):"")+nodeAction(kind,x.id,"merge","Merge")+
          nodeAction(kind,x.id,"delete","Delete")+'</div>':'')+'</article>';
      }).join("")+(items.length?'':'<p class="muted">No '+title.toLowerCase()+' here.</p>')+'</div></section>';
  }
  return (owner?'<div class="selection-bar"><span>'+selectedChapters.size+' chapters selected</span>'+
    uiButton("Merge selected",'data-bulk-merge '+(selectedChapters.size<2?"disabled":""))+
    (selectedChapters.size?uiButton("Clear",'data-clear-selection',"mini"):"")+'</div>':'')+
    '<div class="catalogue-board">'+column("subject",data.subjects,"Subjects",owner)+column("chapter",chapters,"Chapters",!!subject)+'</div>';
}
function destinationChoices(mode,kind,sources) {
  pendingNodes={mode,kind,sources};
  const target=mode==="merge"?kind:"subject";
  const choices=nodes(target).filter(x=>{
    if(mode==="merge")return sources.length>1?sources.includes(x.id):!sources.includes(x.id);
    return x.id!==(node(kind,sources[0]).subject);
  });
  const rows=choices.map(x=>uiButton(namePath(target,x.id),'data-destination="'+esc(x.id)+'" data-filter-item',"destination")).join("");
  modal(mode==="merge"?"Choose the "+noun(kind)+" to keep":"Choose destination "+noun(target),
    '<input type="search" class="findstudy" data-admin-filter aria-label="Filter destinations" placeholder="Find destination">'+
    '<div class="destination-list">'+(rows || '<p>No matching destinations.</p>')+'</div>');
}
async function applyCatalogue(mode,kind,sources,dest) {
  const target=mode==="merge"?kind:"subject";
  const label=namePath(target,dest);
  const verb=mode==="merge"?"Merge":"Move";
  if(!confirm(verb+" "+(sources.length===1?namePath(kind,sources[0]):sources.length+" selected chapters")+" into "+label+"? Questions and practice history follow the destination. Its exam mappings determine visibility."))return;
  await rpc("catalogue",{op:mode,kind,sources,dest});
  selectedChapters.clear();pendingNodes=null;
  await reloadAdmin();toast(mode==="merge"?"Merge complete.":"Move complete.");
}
function nodeForm(kind,id,op) {
  const parent=kind==="chapter"?namePath("subject",browseSubject):"";
  modal((op==="add"?"Add ":"Edit ")+noun(kind),'<form id="node-form"><input type="hidden" name="kind" value="'+kind+
    '"><input type="hidden" name="src" value="'+esc(id)+'">'+(op==="add" && parent?'<p>'+esc(parent)+'</p>':'')+
    '<label class="field">Name<input required autofocus name="label" value="'+esc(id?node(kind,id).name:"")+'"></label>'+(id && kind==="chapter"?'<label class="field">Chapter weightage<input type="number" name="weightage" min="0" max="100000" step="any" value="'+esc(node(kind,id).weightage??1)+'"></label>':'')+'<button class="primary">Save</button></form>' );
}
async function reloadAdmin(){
  await Promise.all([refresh(),refreshTools(),rpc("exam_state").then(v=>examState=v)]);
  if(dlg.open)dlg.close();render();
}
async function adminClick(b) {
  const v=b.dataset;
  if("offset" in v){questionOffset=Number(v.offset);await showQuestionPage();}
  else if(v.browse){if(v.browse==="subject"){browseSubject=v.id;}render();}
  else if(v.editExisting)await openReport(v.editExisting,true,true);
  else if(v.editFlag)await openReport(v.editFlag,true);
  else if("bulkMerge" in v)destinationChoices("merge","chapter",[...selectedChapters]);
  else if("clearSelection" in v){selectedChapters.clear();render();}
  else if(v.destination && pendingNodes){const {mode,kind,sources}=pendingNodes;await applyCatalogue(mode,kind,sources,v.destination);}
  else if(v.nodeAction==="move" || v.nodeAction==="merge")destinationChoices(v.nodeAction,v.kind,[v.id]);
  else if(v.nodeAction==="rename" || v.nodeAction==="add")nodeForm(v.kind,v.id,v.nodeAction);
  else if(v.nodeAction==="delete" || v.deleteQuestion){
    const kind=v.kind||"question",src=v.id||v.deleteQuestion;
    if(confirm('Delete “'+(kind==="question"?editing.q.prompt:namePath(kind,src))+'” and its questions and practice history for all learners?')){
      await rpc("manage",{op:"delete",kind,src});await reloadAdmin();
    }
  }else if(v.reset){
    if(confirm("Reset your review schedule for this chapter? Attempt history is kept.")){await rpc("reset_chapter",{cid:v.reset});await refresh();render();}
  }else if(await accessClick(v))return true;
  else return false;
  return true;
}
async function adminSubmit(id,f) {
  if(id!=="node-form")return false;
  if(f.src)await rpc("manage",{op:"rename",kind:f.kind,src:f.src,label:f.label,changes:f.weightage==null?null:{weightage:Number(f.weightage)}});
  else {
    const item={subject:f.kind==="subject"?f.label:subjectBy(browseSubject).name};
    if(f.kind==="chapter")item.chapter=f.label;
    await rpc("import",{items:[item]});
  }
  await reloadAdmin();return true;
}
document.addEventListener("change",e=>{
  const id=e.target.dataset.selectChapter;
  if(id){if(e.target.checked)selectedChapters.add(id);else selectedChapters.delete(id);render();}
});
document.addEventListener("input",e=>{
  const kind=e.target.dataset.columnFilter;
  if(kind){
    columnFilters[kind]=e.target.value.trim();
    for(const row of e.target.closest(".node-column").querySelectorAll(".node-card"))
      row.hidden=!node(kind,row.dataset.id).name.toLowerCase().includes(columnFilters[kind].toLowerCase());
    return;
  }
  if(!e.target.hasAttribute("data-admin-filter"))return;
  const scope=e.target.closest("dialog,section")||app;
  for(const row of scope.querySelectorAll("[data-filter-item]"))
    row.hidden=!row.textContent.toLowerCase().includes(e.target.value.trim().toLowerCase());
});
let dragging=null;
document.addEventListener("dragstart",e=>{
  const el=e.target.closest('[draggable="true"]');if(!el)return;
  dragging={kind:el.dataset.node||"map",id:el.dataset.id};
  e.dataTransfer.setData("text/plain",dragging.id);e.dataTransfer.effectAllowed="move";
});
function dropTarget(e){
  if(!dragging)return null;
  if(dragging.kind==="map")return e.target.closest("[data-exam-drop]");
  const t=e.target.closest("[data-node]");
  return t && (dragging.kind==="chapter" && t.dataset.node==="subject")?t:null;
}
document.addEventListener("dragover",e=>{const t=dropTarget(e);if(t){e.preventDefault();t.classList.add("drag-over");}});
document.addEventListener("dragleave",e=>e.target.closest(".drag-over")?.classList.remove("drag-over"));
document.addEventListener("dragend",()=>{dragging=null;document.querySelectorAll(".drag-over").forEach(t=>t.classList.remove("drag-over"));});
document.addEventListener("drop",e=>{
  const t=dropTarget(e);if(!t)return;
  e.preventDefault();const {kind,id}=dragging;dragging=null;t.classList.remove("drag-over");
  run(async()=>{
    if(kind==="map")await setMapping(t.dataset.examDrop,id,true);
    else await applyCatalogue("move",kind,[id],t.dataset.id);
  });
});
