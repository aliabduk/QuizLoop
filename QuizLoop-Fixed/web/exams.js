let examState;
const examOptions = (rows, current) => rows.map(e =>
  '<option value="' + esc(e.id) + '"' + (e.id === current ? ' selected' : '') + '>' + esc(e.name) + '</option>').join('');
const examName = id => examState.exams.find(e => e.id === id)?.name || '';
function enrollmentForm() {
  if(examState.suspended)return '<p>Your account is suspended. Contact the super admin to restore access.</p>';
  const requested = examState.requested;
  return (requested ? '<p role="status">Awaiting approval for <strong>' + esc(examName(requested)) + '</strong>.</p>' : '') +
    (examState.exams.length ? '<form id="request-exam"><label class="field">Exam<select name="eid" required>' +
    '<option value="">Choose an exam</option>' + examOptions(examState.exams, requested || examState.active) +
    '</select></label><button class="primary">Request enrollment</button></form>' :
    '<p>The super admin has not created any exams yet.</p>');
}
function examBanner() {
  if (examState.role === 'super') return '';
  return '<label class="field exam-context">Active exam<select id="active-admin-exam">' +
    examOptions(examState.exams.filter(e => examState.assigned.includes(e.id)),examState.active) + '</select></label>';
}
function checkboxes(rows, selected, fieldName) {
  return rows.map(r => '<label class="tick"><input type="checkbox" name="' + fieldName + '" value="' +
    esc(r.id) + '"' + (selected.includes(r.id) ? ' checked' : '') + '>' + esc(r.name) + '</label>').join('');
}
function examManagement(){
  return '<div class="mapping-board"><aside class="subject-shelf"><h2>Subjects</h2><p class="muted">Drag a subject onto an exam.</p>'+
    (data.subjects.map(s=>'<div class="subject-token" draggable="true" data-id="'+esc(s.id)+'">'+esc(s.name)+'</div>').join("") || '<p>Create subjects in Catalogue.</p>')+
    '</aside><section><header class="sectionhead"><h2>Exams</h2>'+uiButton("+ Create exam","data-new-exam","primary")+'</header>'+
    examState.exams.map(e=>{
      const subjects=examState.links.filter(l=>l.exam===e.id).map(l=>subjectBy(l.subject)).filter(Boolean);
      return '<article class="exam-card" data-exam-drop="'+esc(e.id)+'"><header><h3>'+esc(e.name)+'</h3>'+
        uiButton("Add subjects",'data-pick-subject="'+esc(e.id)+'"',"mini")+'</header><div class="subject-tags">'+
        (subjects.map(s=>'<span>'+esc(s.name)+uiButton("×",'data-unlink="'+esc(s.id)+'" data-exam="'+esc(e.id)+'" aria-label="Remove '+esc(s.name)+'"',"tag-remove")+'</span>').join("") || '<small>No subjects assigned</small>')+'</div></article>';
    }).join("")+'</section></div>';
}
async function setMapping(exam,subject,enabled){
  if(!enabled && !confirm("Remove "+subjectBy(subject).name+" from "+examName(exam)+"? Learners in this exam will lose access to this subject."))return;
  await rpc("exam_update",{op:enabled?"link":"unlink",eid:exam,target:subject});
  await reloadAdmin();
}
function accountStatus(a){
  return a.suspended?"Suspended":a.approved?"Approved":"Pending";
}
function accountManagement(){
  const rows=[...examState.accounts].sort((a,b)=>Number(Boolean(b.requested))-Number(Boolean(a.requested)));
  return '<section><input class="findstudy" type="search" data-admin-filter placeholder="Search email, role, exam or status" aria-label="Search users">'+
    '<article class="person-card" data-filter-item><div><h3>'+esc(user.email)+'</h3><p>Super admin · All exams</p></div><strong class="status approved">Approved</strong></article>'+
    rows.map(a=>{
      const role=a.adminExams.length?"Exam admin":"Learner", exams=a.adminExams.length?a.adminExams:a.learnerExams;
      const state=accountStatus(a);
      return '<article class="person-card" data-filter-item><div><h3>'+esc(a.email||a.id)+'</h3><p>'+role+' · '+
        esc(exams.map(examName).join(", ")||"No exams assigned")+'</p>'+(a.requested?'<small>Requested · '+esc(examName(a.requested))+'</small>':'')+
        '</div><strong class="status '+state.toLowerCase()+'">'+state+'</strong><div class="node-actions">'+
        uiButton(state==="Pending"?"Review":"Edit",'data-edit-account="'+esc(a.id)+'"',"mini")+
        uiButton(a.suspended?"Restore":"Suspend",'data-account-state="'+(a.suspended?"restore":"suspend")+'" data-id="'+esc(a.id)+'"',"mini")+'</div></article>';
    }).join("")+'</section>';
}
function accountEditor(id){
  const a=examState.accounts.find(x=>x.id===id), admin=a.adminExams.length>0;
  const grants=admin?a.adminExams:a.learnerExams;
  modal("Edit user",'<p>'+esc(a.email||a.id)+'</p><form id="grant-exams"><input type="hidden" name="target" value="'+esc(id)+'">'+
    '<label class="field">Role<select name="role">'+examOptions([{id:"user",name:"Learner"},{id:"admin",name:"Exam admin"}],admin?"admin":"user")+
    '</select></label><fieldset><legend>Assigned exams</legend>'+checkboxes(examState.exams,[...grants,...(a.requested?[a.requested]:[])],"grants")+
    '</fieldset>'+(a.suspended?'<p>Restore this account from Users to enable sign-in access.</p>':'')+
    '<button class="primary">Save assignments</button></form>');
}
async function accessClick(v){
  if("newExam" in v)modal("Create exam",'<form id="create-exam"><label class="field">Exam name<input autofocus required maxlength="160" name="label"></label><button class="primary">Create exam</button></form>');
  else if(v.pickSubject){
    const choices=data.subjects.filter(s=>!examState.links.some(m=>m.exam===v.pickSubject && m.subject===s.id));
    modal("Add subject to "+examName(v.pickSubject),choices.map(s=>uiButton(s.name,'data-link="'+esc(s.id)+'" data-exam="'+esc(v.pickSubject)+'"',"destination")).join("")||'<p>All available subjects are assigned.</p>');
  }else if(v.link || v.unlink)await setMapping(v.exam,v.link||v.unlink,!!v.link);
  else if(v.editAccount)accountEditor(v.editAccount);
  else if(v.accountState){
    const a=examState.accounts.find(x=>x.id===v.id);
    if(confirm((a.suspended?"Restore":"Suspend")+" access for "+(a.email||a.id)+"? Their exam assignments will be kept.")){
      await rpc("exam_update",{op:v.accountState,target:v.id});await reloadAdmin();
    }
  }else return false;
  return true;
}
async function examSubmit(id,form,f){
  if(id==="request-exam"){await rpc("exam_update",{op:"request",eid:f.eid});location.reload();}
  else if(id==="create-exam"){await rpc("exam_update",{op:"create",label:f.label.trim()});await reloadAdmin();}
  else if(id==="grant-exams"){
    const ids=new FormData(form).getAll("grants");
    if(!ids.length)throw Error("Select at least one exam, or use Suspend to pause this account.");
    await rpc("exam_update",{op:f.role==="admin"?"access":"learners",target:f.target,ids});await reloadAdmin();
  }else return false;
  return true;
}
document.addEventListener('change',e=>{
  if(e.target.id==='active-admin-exam')run(async()=>{
    const value=e.target.value;
    try {await rpc("exam_update",{op:"switch",eid:value});location.reload();}
    catch(err){e.target.value=examState.active;throw err;}
  });
});
