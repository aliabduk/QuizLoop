let studyTools = { marks: [], reports: [] },
  quiz = null,
  quizIndex = 0,
  quizSetup = false,
  clockOffset = 0,
  collection = "saved",
  editing = null,
  requestId = null;
const mobileView = matchMedia("(max-width: 680px)");
mobileView.addEventListener("change", () => {
  if (user && data && !session && !document.activeElement?.matches("input,textarea,select")) render();
});
async function refreshTools() {
  studyTools = await rpc("tools");
}
const marked = (id, kind) =>
  studyTools.marks.some((m) => m.id === id && m.kind === kind);
function questionTools(id) {
  return (
    '<div class="qtools">' +
    [
      ["saved", "Save", "Saved"],
      ["flagged", "Flag", "Flagged"],
    ]
      .map(
        ([kind, off, on]) =>
          '<button data-mark="' +
          kind +
          '" data-id="' +
          esc(id) +
          '" aria-pressed="' +
          marked(id, kind) +
          '">' +
          (marked(id, kind) ? on : off) +
          "</button>",
      )
      .join("") +
    '<button data-report="' +
    esc(id) +
    '">Report error</button></div>'
  );
}
let savedSearch="", savedChapter="", savedLimit=30;
function savedList(){
  const term=savedSearch.trim().toLowerCase();
  const rows=studyTools.marks.filter(q=>q.kind===collection && (!savedChapter || q.chapter===savedChapter) &&
    [q.prompt,chapterBy(q.chapter)?.name,subjectBy(chapterBy(q.chapter)?.subject)?.name].some(x=>x?.toLowerCase().includes(term)));
  rows.sort((a,b)=>Number(available(b))-Number(available(a)) || a.prompt.localeCompare(b.prompt));
  if(!rows.length)return '<p class="panel muted">'+(term||savedChapter?'No matching questions.':'Questions you '+(collection==='saved'?'save':'flag')+' during practice will appear here.')+'</p>';
  return rows.slice(0,savedLimit).map(q=>{
    const c=chapterBy(q.chapter),status=!q.due?"New":q.learned?"Learned":"In progress";
    return '<article class="saved-card"><small>'+esc(subjectBy(c?.subject)?.name)+' / '+esc(c?.name)+(q.concept?' · '+esc(q.concept):'')+(q.stubborn?' · Stubborn':'')+'</small>'+
      '<button class="saved-prompt" data-reference="'+esc(q.id)+'">'+math(q.prompt)+'</button><footer><span>'+status+'</span>'+
      (available(q)?'<button class="mini" data-practice="question" data-id="'+esc(q.id)+'">Practise</button>':'')+
      '<button class="mini" data-reference="'+esc(q.id)+'">View answer</button><button class="mini" data-mark="'+collection+'" data-id="'+esc(q.id)+'" aria-label="Remove from '+collection+' questions">Remove</button></footer></article>';
  }).join("")+(rows.length>savedLimit?'<button class="outline" data-more-saved>Show more</button>':'');
}
function collectionView() {
  const markedChapters=new Set(studyTools.marks.filter(m=>m.kind===collection).map(q=>q.chapter));
  if(!markedChapters.has(savedChapter))savedChapter="";
  return '<h1>Saved questions</h1><div class="tabs">'+["saved","flagged"].map(k=>
    '<button data-collection="'+k+'" aria-pressed="'+(collection===k)+'">'+(k==="saved"?"Saved":"Flagged")+' · '+
    studyTools.marks.filter(m=>m.kind===k).length+'</button>').join("")+'</div>'+
    '<div class="saved-filters"><input type="search" id="saved-search" aria-label="Search saved questions" placeholder="Search questions" value="'+esc(savedSearch)+'">'+
    '<select id="saved-chapter" aria-label="Filter by chapter"><option value="">All chapters</option>'+
    data.chapters.filter(c=>markedChapters.has(c.id)).map(c=>'<option value="'+esc(c.id)+'" '+(savedChapter===c.id?'selected':'')+'>'+esc(subjectBy(c.subject)?.name)+' / '+esc(c.name)+'</option>').join("")+
    '</select></div><div id="saved-results">'+savedList()+'</div>';
}
document.addEventListener("input",e=>{if(e.target.id==="saved-search"){savedSearch=e.target.value;savedLimit=30;$("#saved-results").innerHTML=savedList();}});
document.addEventListener("change",e=>{if(e.target.id==="saved-chapter"){savedChapter=e.target.value;savedLimit=30;$("#saved-results").innerHTML=savedList();}});

function modal(title, body) {
  dlg.innerHTML =
    '<div class="between"><h2>' +
    esc(title) +
    '</h2><button class="outline" data-action="close">Close</button></div>' +
    body;
  if (!dlg.open) dlg.showModal();
  watchFigures();
}
async function openReport(id, flagged = false, ordinary = false) {
  const r = flagged ? null : studyTools.reports.find((x) => x.id === id);
  const q = await rpc("reference", { qid: flagged ? id : r.qid });
  editing = { r, q };
  modal(
    ordinary ? "Edit question" : flagged ? "Edit flagged question" : "Review report",
    '<p class="feedback">' +
      esc(ordinary ? "Update the question, answer or figures." : r?.note || "Flagged for administrator review") +
      '</p><form id="correct"><label class="field">Question<textarea required name="prompt">' +
      esc(q.prompt) +
      "</textarea></label>" +
      conceptField(q.concept)+kindField(q.kind)+Object.entries(q.choices)
        .map(
          ([k, v], i) =>
            '<label class="field">Option ' +
            String.fromCharCode(65 + i) +
            '<input required name="' +
            esc(k) +
            '" value="' +
            esc(v) +
            '"></label>',
        )
        .join("") +
      '<label class="field">Correct option<select name="answer">' +
      Object.keys(q.choices)
        .map(
          (k, i) =>
            '<option value="' +
            esc(k) +
            '" ' +
            (q.answer === k ? "selected" : "") +
            ">Option " +
            String.fromCharCode(65 + i) +
            "</option>",
        )
        .join("") +
      '</select></label><label class="field">Explanation<textarea name="explanation">' +
      esc(q.explanation) +
      '</textarea></label>' + figureFields(q) + '<button class="primary">' + (ordinary ? 'Save changes' : 'Save correction and resolve') + '</button></form><button class="textbtn" data-dismiss-report="' +
      esc(id) +
      (flagged ? '" hidden></button><button class="outline" data-delete-question="' + esc(q.id) + '">Delete question</button>' : '">Resolve without editing</button>'),
  );
  await fillConcepts(q.chapter);
}
function acceptQuiz(value) {
  quiz = value;
  if (!quiz) return;
  clockOffset = Date.parse(quiz.now) - Date.now();
  quizIndex = Math.min(quizIndex, quiz.cards.length - 1);
}
async function syncQuiz() {
  acceptQuiz(await rpc("quiz", { op: "state" }));
}
function remaining() {
  return Math.max(
    0,
    Math.ceil((Date.parse(quiz.deadline) - Date.now() - clockOffset) / 1000),
  );
}
function clock() {
  let n = remaining();
  return Math.floor(n / 60) + ":" + String(n % 60).padStart(2, "0");
}
let nextSync = 0;
setInterval(async () => {
  const label = document.querySelector("#quiz-clock");
  if (!label || !quiz || quiz.finished) return;
  label.textContent = clock();
  if (!remaining() && !busy && Date.now() > nextSync) {
    nextSync = Date.now() + 5000;
    await run(async () => {
      await syncQuiz();
      if(quiz?.finished)await refreshHome();
      render();
    });
  }
}, 500);
function quizView() {
  if (!quiz || (quiz.finished && quizSetup)) {
    const activeSubjects = data.subjects.filter(s => metrics("subject", s.id).total > 0);
    const activeChapters = data.chapters.filter(c => metrics("chapter", c.id).total > 0);
    return (
      '<div class="intro"><h1>Timed quiz</h1><button class="outline" data-quiz-history="0">History</button></div><form class="panel stack narrow" id="new-quiz"><fieldset><legend>Subjects</legend>' +
      (activeSubjects.length ? activeSubjects
        .map(
          (s) =>
            '<label class="tick"><input type="checkbox" name="subject" value="' +
            esc(s.id) +
            '" checked>' +
            esc(s.name) +
            ' <small>(' + metrics("subject", s.id).total + ')</small></label>',
        )
        .join("") : '<p class="muted">No subjects with questions yet.</p>') +
      '</fieldset>' +
      (activeChapters.length > 1
        ? '<details class="quiz-chapters"><summary>Filter specific chapters (optional)</summary><div class="quiz-chapter-list">' +
          activeChapters.map(c =>
            '<label class="tick" data-quiz-ch-sub="' + esc(c.subject) + '"><input type="checkbox" name="chapter" value="' +
            esc(c.id) + '">' + esc(subjectBy(c.subject)?.name || "") + ' · ' + esc(c.name) +
            ' <small>(' + metrics("chapter", c.id).total + ')</small></label>'
          ).join("") + '</div></details>'
        : '') +
      '<div class="grid"><label class="field">Questions<input type="number" min="1" max="100" required name="quantity" value="' +
      Math.max(1, Math.min(10, metrics().total)) +
      '"></label><label class="field">Minutes<input type="number" min="1" max="180" required name="minutes" value="10"></label></div><small id="pool">' +
      metrics().total +
      ' questions available</small><p><button class="primary" ' +
      (metrics().total ? "" : "disabled") +
      ">Start timed quiz</button></p></form>"
    );
  }
  if (quiz.finished) {
    let hits = quiz.cards.filter((c) => quiz.picks[c.id] === c.answer).length,
      n = Object.keys(quiz.picks).length;
    return (
      '<div class="intro"><h1>Quiz results</h1><button class="outline" data-quiz-history="0">History</button><button class="primary" data-new-quiz>New quiz</button></div><div class="panel"><h2>' +
      hits +
      " / " +
      quiz.cards.length +
      " correct</h2><p>" +
      (n - hits) +
      " incorrect · " +
      (quiz.cards.length - n) +
      " unanswered</p></div>" +
      quiz.cards
        .map(
          (c, i) =>
            '<article class="panel stack"><strong>' +
            (i + 1) +
            ". " +
            math(c.prompt) + figureMarkup(c.figure,c.id,quiz.id) +
            "</strong><p>Your answer · " +
            (quiz.picks[c.id]
              ? math(c.choices[quiz.picks[c.id]])
              : "Unanswered") +
            "</p><p>Correct · " +
            math(c.choices[c.answer]) +
            "</p><small>" +
            math(c.explanation) + figureMarkup(c.solution_figure,c.id,quiz.id) +
            "</small></article>",
        )
        .join("")
    );
  }
  const c = quiz.cards[quizIndex],
    order = Object.keys(c.choices).sort(
      (a, b) => optionRank(c.id + a) - optionRank(c.id + b),
    );
  return (
    '<section class="panel narrow"><div class="between"><small>Question ' +
    (quizIndex + 1) +
    " of " +
    quiz.cards.length +
    '</small><button class="textbtn" data-nav="Dashboard">Leave quiz</button><strong id="quiz-clock">' +
    clock() +
    '</strong></div><div class="q">' +
    math(c.prompt) + figureMarkup(c.figure,c.id,quiz.id) +
    '</div><div class="choices">' +
    order
      .map(
        (k, i) =>
          '<button class="option" data-quiz-pick="' +
          esc(k) +
          '" aria-pressed="' +
          (quiz.picks[c.id] === k) +
          '"><span class="letter">' +
          String.fromCharCode(65 + i) +
          "</span>" +
          math(c.choices[k]) +
          "</button>",
      )
      .join("") +
    '</div><div class="between"><button class="outline" data-step="-1" ' +
    (!quizIndex ? "disabled" : "") +
    ">Previous</button>" +
    (quizIndex < quiz.cards.length - 1
      ? '<button class="primary" data-step="1">Next</button>'
      : '<button class="primary" data-finish-quiz>Finish quiz</button>') +
    "</div></section>"
  );
}
function optionRank(text) {
  let hash = 2166136261;
  for (const c of quiz.id + text)
    hash = Math.imul(hash ^ c.charCodeAt(0), 16777619);
  return hash >>> 0;
}
document.addEventListener("change", (e) => {
  if (!e.target.closest("#new-quiz")) return;
  const fd = new FormData(e.target.form);
  const subIds = new Set(fd.getAll("subject"));
  for (const row of e.target.form.querySelectorAll("[data-quiz-ch-sub]")) {
    const visible = subIds.has(row.dataset.quizChSub);
    row.hidden = !visible;
    if (!visible) row.querySelector("input").checked = false;
  }
  const chIds = new FormData(e.target.form).getAll("chapter");
  const total = chIds.length
    ? chIds.reduce((n, id) => n + metrics("chapter", id).total, 0)
    : [...subIds].reduce((n, id) => n + metrics("subject", id).total, 0);
  $("#pool").textContent = total + " questions available";
});
async function loopClick(b) {
  const v = b.dataset;
  if(v.planMinutes)await previewPlan(Number(v.planMinutes));
  else if("startPlan" in v)await startPlan();
  else if ("moreSaved" in v){savedLimit+=30;$("#saved-results").innerHTML=savedList();}
  else if ("inbox" in v){
    const notes=await rpc("notifications",{mark_read:true});
    await refreshTools();render();
    modal("Question corrections",notes.map(n=>'<article class="saved-card"><small>'+new Date(n.created).toLocaleDateString()+' · '+(n.key_changed?'Answer key corrected':'Question updated')+'</small><p>'+math(n.prompt)+'</p><b>Current answer</b><p>'+math(n.answer)+'</p>'+math(n.explanation)+'</article>').join("")||'<p>No corrections to your flagged questions yet.</p>');
  }else if ("quizHistory" in v)await showQuizHistory(Number(v.quizHistory)||0);
  else if (v.mark) {
    const enabled = !marked(v.id, v.mark);
    const old=studyTools.marks;
    const card=session?.card || editing?.q || old.find(q=>q.id===v.id);
    studyTools.marks=enabled?[...old,{...card,id:v.id,kind:v.mark}]:old.filter(m=>m.id!==v.id || m.kind!==v.mark);
    function update(){
      if(session || dlg.open){const tools=b.closest(".qtools");if(tools)tools.outerHTML=questionTools(v.id);}
      else if($("#saved-results"))$("#saved-results").innerHTML=savedList();
    }
    update();
    try{await rpc("mark",{qid:v.id,kind:v.mark,enabled});}
    catch(err){studyTools.marks=old;if(session || dlg.open){const tools=document.querySelector(".qtools");if(tools)tools.outerHTML=questionTools(v.id);}else update();throw err;}
  } else if (v.report)
    modal(
      "Report a question",
      '<form id="report-error"><input type="hidden" name="qid" value="' +
        esc(v.report) +
        '"><label class="field">What needs correcting?<textarea name="note" required maxlength="1000" placeholder="Describe the error or suggest a correction"></textarea></label><button class="primary">Send report</button></form>',
    );
  else if (v.collection) {
    collection = v.collection;savedLimit=30;savedChapter="";
    render();
  } else if (v.reference) {
    const q = await rpc("reference", { qid: v.reference });
    modal(
      "Question reference",
      '<div class="q">' +
        math(q.prompt) + figureMarkup(q.figure,q.id) +
        "</div><p><b>Correct answer</b></p><p>" +
        math(q.choices[q.answer]) +
        "</p><p>" +
        math(q.explanation) + figureMarkup(q.solution_figure,q.id) +
        "</p>" +
        questionTools(q.id),
    );
  } else if (v.editReport) await openReport(v.editReport);
  else if (v.dismissReport) {
    await rpc("resolve", { rid: v.dismissReport, changes: null });
    await refreshTools();
    dlg.close();
    render();
  } else if ("newQuiz" in v) {
    quizSetup = true;
    requestId = null;
    render();
  } else if (v.step) {
    quizIndex += Number(v.step);
    $("#main").innerHTML=quizView();watchFigures();
  } else if (v.quizPick) {
    acceptQuiz(
      await rpc("quiz", {
        op: "pick",
        run_id: quiz.id,
        qid: quiz.cards[quizIndex].id,
        picked: v.quizPick,
      }),
    );
    if(quiz.finished){await refreshHome();render();}
    else for(const option of document.querySelectorAll("[data-quiz-pick]"))option.setAttribute("aria-pressed",String(option===b));
  } else if ("finishQuiz" in v) {
    modal(
      "Finish quiz?",
      '<p class="field">' +
        Object.keys(quiz.picks).length +
        " of " +
        quiz.cards.length +
        ' answered.</p><button class="primary" data-confirm-finish>Submit quiz</button>',
    );
  } else if ("confirmFinish" in v) {
    acceptQuiz(await rpc("quiz", { op: "finish", run_id: quiz.id }));
    await refreshHome();
    dlg.close();
    render();
  } else return false;
  return true;
}
async function loopSubmit(id, form, f) {
  if(id==="plan-budget"){await previewPlan(Number(f.minutes));return true;}
  if (id === "report-error") {
    await rpc("report", { qid: f.qid, note: f.note });
    await refreshTools();
    dlg.close();
    toast("Report sent to the question bank administrator.");
  } else if (id === "correct") {
    const { r, q } = editing;
    const changes = {
        prompt: f.prompt,
        concept:f.concept,kind:f.kind,explanation: f.explanation,
        answer: f.answer,
        choices: Object.fromEntries(
          Object.keys(q.choices).map((k) => [k, f[k]]),
        ),
        revision: q.revision, ...await readFigures(form,q),
    };
    if (r) await rpc("resolve", {rid:r.id, changes});
    else await rpc("manage", {op:"edit",kind:"question",src:q.id,changes});
    dlg.close();
    await Promise.all([refresh(), refreshTools()]);
    render();
    toast("Correction saved.");
  } else if (id === "new-quiz") {
    const fd = new FormData(form);
    const subjects = fd.getAll("subject");
    const chapters = fd.getAll("chapter");
    if (!subjects.length && !chapters.length) throw Error("Select at least one subject or chapter.");
    if(!requestId)requestId=crypto.randomUUID();
    acceptQuiz(
      await rpc("quiz", {
        op: "start",
        run_id: requestId,
        subjects,
        chapters: chapters.length ? chapters : null,
        quantity: Number(f.quantity),
        minutes: Number(f.minutes),
      }),
    );
    quizIndex = 0;
    quizSetup = false;
    requestId = null;
    render();
  } else return false;
  return true;
}
async function showQuizHistory(offset){
  const rows=await rpc("quiz_history",{page_offset:offset});
  modal("Timed-quiz history",rows.map(r=>{
    const accuracy=r.answered?Math.round(100*r.correct/r.answered)+"%":"—";
    return '<article class="saved-card"><small>'+esc(r.exam)+' · '+(r.estimated?'Deadline ':'')+esc(new Date(r.ended).toLocaleString())+'</small>'+(r.regraded?'<small>Updated for a corrected answer key</small>':'')+
      '<h3>'+r.correct+' / '+r.total+' correct</h3><p>'+accuracy+' accuracy on answered questions · '+(r.total-r.answered)+' unanswered</p>'+
      r.chapters.map(c=>'<small>'+esc(c.chapter)+' · '+c.correct+' / '+c.total+'</small>').join("")+'</article>';
  }).join("")+(rows.length?'':'<p>No completed quizzes here.</p>')+
  (offset?'<button class="outline" data-quiz-history="'+(offset-20)+'">Newer</button> ':'')+
  (rows.length===20?'<button class="outline" data-quiz-history="'+(offset+20)+'">Older</button>':''));
}
