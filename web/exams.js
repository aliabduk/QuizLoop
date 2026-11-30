let examState, selectedMapping = "", selectedAccount = "", editingRole = "";
const examOptions = (rows, current) => rows.map(e =>
  '<option value="' + esc(e.id) + '"' + (e.id === current ? ' selected' : '') + '>' + esc(e.name) + '</option>').join('');
const examName = id => examState.exams.find(e => e.id === id)?.name || '';
function enrollmentForm() {
  const requested = examState.requested;
  return (requested ? '<p role="status">Awaiting approval for <strong>' + esc(examName(requested)) + '</strong>.</p>' : '') +
    (examState.exams.length ? '<form id="request-exam"><label class="field">Exam<select name="eid" required>' +
    '<option value="">Choose an exam</option>' + examOptions(examState.exams, requested || examState.active) +
    '</select></label><button class="primary">Request enrollment</button></form>' :
    '<p>The super admin has not created any exams yet.</p>');
}
function examBanner() {
  if (examState.role === 'super') return '';
  if (examState.role === 'user') return '<p class="exam-context">Exam · <strong>' + esc(examName(examState.active)) + '</strong></p>';
  return '<label class="field exam-context">Active exam<select id="active-admin-exam">' +
    examOptions(examState.exams.filter(e => examState.assigned.includes(e.id)),examState.active) + '</select></label>';
}
function checkboxes(rows, selected, fieldName) {
  return rows.map(r => '<label class="tick"><input type="checkbox" name="' + fieldName + '" value="' +
    esc(r.id) + '"' + (selected.includes(r.id) ? ' checked' : '') + '>' + esc(r.name) + '</label>').join('');
}
function examManagement() {
  const exams = examState.exams;
  const eid = exams.find(e => e.id === selectedMapping)?.id || exams[0]?.id;
  return '<section class="panel"><h2>Exams</h2><form id="create-exam">' +
    '<label class="field">New exam name<input name="label" required maxlength="160"></label><button class="primary">Create exam</button></form></section>' +
    (eid ? '<section class="panel"><h2>Subjects assigned to an exam</h2><label class="field">Exam<select id="mapping-exam">' +
    examOptions(exams,eid) + '</select></label><form id="map-subjects"><input type="hidden" name="eid" value="' + esc(eid) +
    '"><fieldset><legend>Subjects</legend>' + (checkboxes(data.subjects,examState.links.filter(m=>m.exam===eid).map(m=>m.subject),'subjects') ||
    '<p>Create a subject in Question bank first.</p>') + '</fieldset><button class="primary">Save subject assignments</button></form></section>' : '');
}
function accountManagement() {
  const accounts = examState.accounts;
  if (!accounts.length) return '<section class="panel"><h2>Accounts</h2><p>No other accounts yet.</p></section>';
  const sorted = [...accounts].sort((a,b)=>Number(Boolean(b.requested))-Number(Boolean(a.requested)));
  const a = sorted.find(u=>u.id===selectedAccount) || sorted[0];
  const role = editingRole || (a.adminExams.length ? 'admin' : 'user');
  const rows = sorted.map(u=>({id:u.id,name:(u.email || u.id) + (u.requested ? ' · Requested ' + examName(u.requested) : '')}));
  return '<section class="panel"><h2>Accounts and enrollment</h2><label class="field">Account<select id="exam-account">' +
    examOptions(rows,a.id) + '</select></label><p>Current access · ' + esc(a.adminExams.length ? 'Admin — ' + a.adminExams.map(examName).join(', ') :
    examName(a.enrolled) || 'Awaiting assignment') + '</p>' +
    (a.requested ? '<p>Requested exam · <strong>' + esc(examName(a.requested)) + '</strong></p>' : '') +
    '<form id="grant-exams"><input type="hidden" name="target" value="' + esc(a.id) + '"><label class="field">Role<select name="role" id="exam-role">' +
    examOptions([{id:'user',name:'User'},{id:'admin',name:'Exam admin'}],role) + '</select></label>' +
    (role==='admin' ? '<fieldset><legend>Exams this admin can manage</legend>' + checkboxes(examState.exams,a.adminExams,'grants') +
      '</fieldset>' : '<label class="field">Assigned exam<select name="eid" required><option value="">Choose an exam</option>' +
      examOptions(examState.exams,a.requested || a.enrolled) + '</select></label>') +
    '<button class="primary">Approve and save access</button></form>' +
    (a.enrolled || a.adminExams.length || a.requested ? '<button class="textbtn" data-revoke="' + esc(a.id) + '">Clear access and request</button>' : '') + '</section>';
}
async function reloadExams() {
  examState = await rpc('exam_state');
  editingRole = '';
  await reloadAdmin();
}
async function examSubmit(id, form, f) {
  const fields = new FormData(form);
  if (id==='request-exam') {
    await rpc('exam_update',{op:'request',eid:f.eid});
    location.reload();
  } else if (id==='create-exam') {
    await rpc('exam_update',{op:'create',label:f.label.trim()});
    examState = await rpc('exam_state');
    selectedMapping = examState.exams.find(e=>e.name===f.label.trim())?.id || '';
    render();
  } else if (id==='map-subjects') {
    await rpc('exam_update',{op:'subjects',eid:f.eid,ids:fields.getAll('subjects')});
    await reloadExams(); toast('Subject assignments saved.');
  } else if (id==='grant-exams') {
    const ids = fields.getAll('grants');
    if (f.role==='admin' && !ids.length) throw Error('Choose at least one exam.');
    await rpc('exam_update',{op:'access',target:f.target,eid:f.eid || null,ids});
    selectedAccount=f.target;
    await reloadExams(); toast('Account access saved.');
  } else return false;
  return true;
}
document.addEventListener('change',e=>{
  const {id,value} = e.target;
  if (id==='mapping-exam') selectedMapping=value;
  else if (id==='exam-account') { selectedAccount=value; editingRole=''; }
  else if (id==='exam-role') editingRole=value;
  else if (id==='active-admin-exam') {
    run(async()=>{await rpc('exam_update',{op:'switch',eid:value}); location.reload();});
    return;
  } else return;
  render();
});
