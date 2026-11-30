const sections = [
  ["catalogue","Catalogue","layers"],["questions","Add question","book"],["import","Excel upload","matrix"],
  ["review","Review queue","check"],["users","Users","user"],["exams","Exams","calendar"]
];
let browseSubject="", browseChapter="", pendingNodes=null;
const selectedDecks=new Set();
const columnFilters={subject:"",chapter:"",deck:""};
const noun=k=>k==="chapter"?"topic":k;
const nodes=k=>data[k+"s"];
const node=(k,id)=>nodes(k).find(x=>x.id===id);
function uiButton(label,attrs,style="outline") {
  return '<button type="button" class="'+style+'" '+attrs+'>'+esc(label)+'</button>';
}
function adminLink(slug,label,style="outline") {return uiButton(label,'data-path="Admin/'+slug+'"',style);}
function adminWorkspace() {
  const allowed=sections.filter(([key])=>examState.role==="super" || ["questions","import","catalogue"].includes(key));
  const slug=location.hash.split("/")[1] || "";
  const entry=allowed.find(([key])=>key===slug);
  if(!entry) return '<h1>Administration</h1>'+examBanner()+'<div class="admin-launch">'+allowed.map(([key,title,symbol])=>
    '<button class="work-card" data-path="Admin/'+key+'"><span class="tile sage">'+icon(symbol)+'</span><strong>'+title+
    '</strong><span class="chev">›</span></button>').join("")+'</div>';
  let body="";
  if(slug==="catalogue") body=catalogueEditor();
  if(slug==="questions" || slug==="import") {adminMode=slug==="import"?"Excel import":"Question";body=admin();}
  if(slug==="users") body=accountManagement();
  if(slug==="exams") body=examManagement();
  if(slug==="review") body=reviewQueue();
  const nav='<nav class="work-nav" aria-label="Admin sections">'+allowed.map(([key,title,symbol])=>
    '<button data-path="Admin/'+key+'" '+(key===slug?'aria-current="page"':'')+'>'+icon(symbol,16)+esc(title)+'</button>').join("")+'</nav>';
  return back("Admin","Administration")+nav+'<h1>'+entry[1]+'</h1>'+examBanner()+body;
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
  return namePath(kind==="deck"?"chapter":"subject",kind==="deck"?x.chapter:x.subject)+" / "+x.name;
}
function nodeAction(kind,id,op,label) {
  return uiButton(label,'data-node-action="'+op+'" data-kind="'+kind+'" data-id="'+esc(id)+'"',"mini");
}
function catalogueEditor() {
  const owner=examState.role==="super";
  const subject=node("subject",browseSubject)||data.subjects[0];
  browseSubject=subject?.id||"";
  const chapters=data.chapters.filter(c=>c.subject===browseSubject);
  const chapter=chapters.find(c=>c.id===browseChapter)||chapters[0];
  browseChapter=chapter?.id||"";
  const decks=data.decks.filter(d=>d.chapter===browseChapter);
  for(const id of selectedDecks) if(!node("deck",id)) selectedDecks.delete(id);
  function column(kind,items,title,canAdd){
    return '<section class="node-column"><header><h2>'+title+' <small>'+items.length+'</small></h2>'+
      (canAdd?nodeAction(kind,"","add","+ Add"):"")+'</header><input type="search" class="column-search" placeholder="Find '+title.toLowerCase()+'" aria-label="Find '+title.toLowerCase()+'" data-column-filter="'+kind+'" value="'+esc(columnFilters[kind])+'"><div class="card-list" data-scroll-kind="'+kind+'">'+items.map(x=>{
        const active=x.id===browseSubject || x.id===browseChapter;
        const contents=kind==="deck"?esc(x.name):uiButton(x.name,'data-browse="'+kind+'" data-id="'+esc(x.id)+'"',"node-name");
        return '<article class="node-card'+(active?' chosen':'')+'" data-node="'+kind+'" data-id="'+esc(x.id)+'"'+
          (x.name.toLowerCase().includes(columnFilters[kind].toLowerCase())?'':' hidden')+(owner && kind!=="subject"?' draggable="true"':'')+'><div class="node-title">'+
          (owner && kind==="deck"?'<input type="checkbox" aria-label="Select '+esc(x.name)+' for merge" data-select-deck="'+esc(x.id)+'" '+(selectedDecks.has(x.id)?"checked":"")+'>':'')+
          contents+'</div>'+(owner?'<div class="node-actions">'+nodeAction(kind,x.id,"rename","Edit")+
          (kind!=="subject"?nodeAction(kind,x.id,"move","Move"):"")+nodeAction(kind,x.id,"merge","Merge")+
          nodeAction(kind,x.id,"delete","Delete")+'</div>':'')+'</article>';
      }).join("")+(items.length?'':'<p class="muted">No '+title.toLowerCase()+' here.</p>')+'</div></section>';
  }
  return (owner?'<div class="selection-bar"><span>'+selectedDecks.size+' decks selected</span>'+
    uiButton("Merge selected",'data-bulk-merge '+(selectedDecks.size<2?"disabled":""))+
    (selectedDecks.size?uiButton("Clear",'data-clear-selection',"mini"):"")+'</div>':'')+
    '<div class="catalogue-board">'+column("subject",data.subjects,"Subjects",owner)+column("chapter",chapters,"Topics",!!subject)+
    column("deck",decks,"Decks",!!chapter)+'</div>';
}
function destinationChoices(mode,kind,sources,within="") {
  pendingNodes={mode,kind,sources};
  const target=mode==="merge"?kind:kind==="chapter"?"subject":"chapter";
  const choices=nodes(target).filter(x=>{
    if(within && x.subject!==within)return false;
    if(mode==="merge")return sources.length>1?sources.includes(x.id):!sources.includes(x.id);
    return x.id!==(kind==="deck"?node(kind,sources[0]).chapter:node(kind,sources[0]).subject);
  });
  const rows=choices.map(x=>uiButton(namePath(target,x.id),'data-destination="'+esc(x.id)+'" data-filter-item',"destination")).join("");
  const create=mode==="move" && kind==="deck" && within?'<form id="move-new-topic"><input type="hidden" name="subject" value="'+esc(within)+'"><label class="field">New topic in '+esc(subjectBy(within).name)+'<input required name="name"></label><button class="outline">Create topic and move deck</button></form>':"";
  modal(mode==="merge"?"Choose the "+noun(kind)+" to keep":"Choose destination "+noun(target),
    '<input type="search" class="findstudy" data-admin-filter aria-label="Filter destinations" placeholder="Find destination">'+
    '<div class="destination-list">'+(rows || '<p>No matching destinations.</p>')+'</div>'+create);
}
async function applyCatalogue(mode,kind,sources,dest,topicName=null) {
  const target=mode==="merge"?kind:kind==="chapter" || topicName?"subject":"chapter";
  const label=topicName?namePath(target,dest)+" / "+topicName:namePath(target,dest);
  const verb=mode==="merge"?"Merge":"Move";
  if(!confirm(verb+" "+(sources.length===1?namePath(kind,sources[0]):sources.length+" selected decks")+" into "+label+"? Questions and practice history follow the destination. Its exam mappings determine visibility."))return;
  await rpc("catalogue",{op:mode,kind,sources,dest,topic_name:topicName});
  selectedDecks.clear();pendingNodes=null;
  await reloadAdmin();toast(mode==="merge"?"Merge complete.":"Move complete.");
}
function nodeForm(kind,id,op) {
  const parent=kind==="chapter"?namePath("subject",browseSubject):kind==="deck"?namePath("chapter",browseChapter):"";
  modal((op==="add"?"Add ":"Edit ")+noun(kind),'<form id="node-form"><input type="hidden" name="kind" value="'+kind+
    '"><input type="hidden" name="src" value="'+esc(id)+'">'+(op==="add" && parent?'<p>'+esc(parent)+'</p>':'')+
    '<label class="field">Name<input required autofocus name="label" value="'+esc(id?node(kind,id).name:"")+'"></label><button class="primary">Save</button></form>');
}
async function reloadAdmin(){
  await Promise.all([refresh(),refreshTools(),rpc("exam_state").then(v=>examState=v)]);
  if(dlg.open)dlg.close();render();
}
async function adminClick(b) {
  const v=b.dataset;
  if("offset" in v){questionOffset=Number(v.offset);await showQuestionPage();}
  else if(v.browse){if(v.browse==="subject"){browseSubject=v.id;browseChapter="";}else browseChapter=v.id;render();}
  else if(v.editFlag)await openReport(v.editFlag,true);
  else if("bulkMerge" in v)destinationChoices("merge","deck",[...selectedDecks]);
  else if("clearSelection" in v){selectedDecks.clear();render();}
  else if(v.destination && pendingNodes){const {mode,kind,sources}=pendingNodes;await applyCatalogue(mode,kind,sources,v.destination);}
  else if(v.nodeAction==="move" || v.nodeAction==="merge")destinationChoices(v.nodeAction,v.kind,[v.id]);
  else if(v.nodeAction==="rename" || v.nodeAction==="add")nodeForm(v.kind,v.id,v.nodeAction);
  else if(v.nodeAction==="delete" || v.deleteQuestion){
    const kind=v.kind||"question",src=v.id||v.deleteQuestion;
    if(confirm('Delete “'+(kind==="question"?editing.q.prompt:namePath(kind,src))+'” and its questions and practice history for all learners?')){
      await rpc("manage",{op:"delete",kind,src});await reloadAdmin();
    }
  }else if(v.reset){
    if(confirm("Reset your review schedule for this deck? Attempt history is kept.")){await rpc("reset",{did:v.reset});await refresh();render();}
  }else if(await accessClick(v))return true;
  else return false;
  return true;
}
async function adminSubmit(id,f) {
  if(id==="move-new-topic"){await applyCatalogue("move","deck",pendingNodes.sources,f.subject,f.name.trim());return true;}
  if(id!=="node-form")return false;
  if(f.src)await rpc("manage",{op:"rename",kind:f.kind,src:f.src,label:f.label});
  else {
    const item={subject:f.kind==="subject"?f.label:subjectBy(browseSubject).name};
    if(f.kind!=="subject")item.chapter=f.kind==="chapter"?f.label:chapterBy(browseChapter).name;
    if(f.kind==="deck")item.deck=f.label;
    await rpc("import",{items:[item]});
  }
  await reloadAdmin();return true;
}
document.addEventListener("change",e=>{
  const id=e.target.dataset.selectDeck;
  if(id){if(e.target.checked)selectedDecks.add(id);else selectedDecks.delete(id);render();}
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
  return t && (dragging.kind==="deck" && ["chapter","subject"].includes(t.dataset.node) || dragging.kind==="chapter" && t.dataset.node==="subject")?t:null;
}
document.addEventListener("dragover",e=>{const t=dropTarget(e);if(t){e.preventDefault();t.classList.add("drag-over");}});
document.addEventListener("dragleave",e=>e.target.closest(".drag-over")?.classList.remove("drag-over"));
document.addEventListener("dragend",()=>{dragging=null;document.querySelectorAll(".drag-over").forEach(t=>t.classList.remove("drag-over"));});
document.addEventListener("drop",e=>{
  const t=dropTarget(e);if(!t)return;
  e.preventDefault();const {kind,id}=dragging;dragging=null;t.classList.remove("drag-over");
  run(async()=>{
    if(kind==="map")await setMapping(t.dataset.examDrop,id,true);
    else if(kind==="deck" && t.dataset.node==="subject")destinationChoices("move",kind,[id],t.dataset.id);
    else await applyCatalogue("move",kind,[id],t.dataset.id);
  });
});
