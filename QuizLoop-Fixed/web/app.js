const $ = (s) => document.querySelector(s),
  app = $("#app"),
  dlg = $("#dialog");
const esc = (s) =>
  String(s ?? "").replace(
    /[&<>"']/g,
    (c) =>
      ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[
        c
      ],
  );
const paths = {
  bell:"M5 17h14l-2-3V9a5 5 0 0 0-10 0v5z M10 20q2 2 4 0",
  layers: "M3 8l9-5 9 5-9 5z M3 12l9 5 9-5 M3 16l9 5 9-5",
  home: "M3 10l9-7 9 7v10h-6v-7H9v7H3z",
  book: "M3 4q6-2 9 2 3-4 9-2v14q-6-2-9 2-3-4-9-2z M12 6v14",
  clock: "M12 3a9 9 0 1 0 .1 0 M12 7v6l4 2",
  check: "M3 12l6 6L21 6",
  chart: "M4 20V10 M11 20V4 M18 20v-7",
  calendar: "M3 6h18v15H3z M7 3v6 M17 3v6 M3 11h18",
  play: "M7 4l13 8-13 8z",
  shaft: "M3 10h18v4H3z M6 6v12 M18 6v12",
  heat: "M5 19c-5-5 6-8 1-15 M12 19c-5-5 6-8 1-15 M19 19c-5-5 6-8 1-15",
  drop: "M12 2C9 7 4 11 4 15a8 8 0 0 0 16 0c0-4-5-8-8-13z",
  matrix: "M8 3H4v18h4 M16 3h4v18h-4 M9 8h1 M14 8h1 M9 15h1 M14 15h1",
  gear: "M4 6h16 M4 12h16 M4 18h16 M8 3v6 M16 9v6 M10 15v6",
  user: "M8 8a4 4 0 1 0 8 0 4 4 0 1 0-8 0 M4 21a8 8 0 0 1 16 0",
  volume: "M3 9h4l5-5v16l-5-5H3z M16 8q5 4 0 8",
};
const icon = (n, size = 20) =>
  '<svg width="' +
  size +
  '" height="' +
  size +
  '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="' +
  paths[n] +
  '"/></svg>';
function math(text) {
  return String(text ?? "")
    .split(/(\$\$[\s\S]+?\$\$|\$[^$\n]+?\$)/g)
    .map((s) =>
      s.startsWith("$") && s.endsWith("$") && s.length > 2
        ? katex.renderToString(
            s.startsWith("$$") ? s.slice(2, -2) : s.slice(1, -1),
            {
              displayMode: s.startsWith("$$"),
              throwOnError: false,
              trust: false,
            },
          )
        : esc(s).replace(/\n/g, "<br>"),
    )
    .join("");
}
const colors = ["sage", "sand", "blue", "lilac"],
  symbols = ["shaft", "heat", "drop", "matrix"];
let db,
  user,
  data = null,
  page = "Dashboard",
  session = null,
  sound = localStorage.getItem("recall-muted") !== "1",
  ac,
  busy = false,
  adminMode = "Question",
  importRows = [],
  questionAudience = "",
  adminMessage = "",
  toastTimer;
function toast(s) {
  $("#toast").textContent = s;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => ($("#toast").textContent = ""), 4500);
}
async function rpc(name, args = {}) {
  if (name === "import") {
    const exam = examState.role === "super" ? ($("#question-audience")?.value || null) : examState.active;
    args = {items:args.items.map(item => ({...item,exam:examState.role === "super" && Object.hasOwn(item,"exam") ? item.exam : exam}))};
  }
  let { data: d, error } = await db.rpc("recall_" + name, args);
  if (error) throw Error(error.message);
  return d;
}
async function refresh() {
  data = await rpc("dashboard");
}
function available(q) {
  return !q.due || new Date(q.due) <= new Date();
}
const chapterBy = (id) => data.chapters.find((c) => c.id === id),
  subjectBy = (id) => data.subjects.find((s) => s.id === id);
function nav(p, ic, label = p) {
  return (
    '<button class="nav ' +
    (page === p ? "on" : "") +
    '" data-nav="' +
    p +
    '">' +
    icon(ic) +
    esc(label) +
    "</button>"
  );
}
function render() {
  const columns=Array.from(document.querySelectorAll("[data-scroll-kind]"),el=>[el.dataset.scrollKind,el.scrollTop]);
  document.body.classList.toggle("admin-workspace",page==="Admin" && !session);
  document.body.classList.toggle(
    "reading",
    Boolean(session || (page === "Quiz" && quiz && !quiz.finished)),
  );
  let title = session ? "Revision session"
    : page === "Dashboard" && studyLevel === "subject" ? esc(subjectBy(studyId)?.name || "Subject")
    : page === "Dashboard" && studyLevel === "chapter" ? esc(chapterBy(studyId)?.name || "Chapter")
    : ({Dashboard:"Home",Syllabus:"Subjects",Insights:"Progress"}[page] || page);
  app.innerHTML =
    '<aside class="side"><div class="brand"><span class="mark">' +
    icon("layers", 24) +
    "</span>Quiz Loop</div>" +
    nav("Dashboard", "home", "Home") +
    nav("Revision", "clock") +
    nav("Quiz", "play") +
    nav("Saved", "layers") +
    nav("Insights", "chart", "Progress") +
    (data.admin ? nav("Admin", "gear") : "") +
    '<div class="bottom"><button class="nav" data-action="sound">' +
    icon("volume") +
    "Sound " +
    (sound ? "on" : "off") +
    '</button></div></aside><div class="shell"><header class="top"><div><span class="mobilebrand mark">' +
    icon("layers", 18) +
    "</span>Quiz Loop <span>/</span> <strong>" +
    title +
    '</strong></div><div class="account-actions"><button data-inbox aria-label="Question corrections, '+(studyTools.unread||0)+' unread" title="Question corrections">' + icon("bell",18) + (studyTools.unread?'<b>'+studyTools.unread+'</b>':'') + '</button><button data-action="account"  class="row"><span class="avatar">' +
    icon("user", 17) +
    "</span>" +
    "My account" +
    '</button></div></header><main class="wrap" id="main"></main></div>';
  $("#main").innerHTML = session
    ? review()
    : page === "Admin" && data.admin
      ? adminWorkspace()
      : page === "Syllabus" ? syllabusPage()
      : page === "Revision" ? revisionPage()
      : page === "Quiz"
        ? quizView()
        : page === "Saved"
          ? collectionView()
          : page === "Dashboard" && studyLevel !== "root"
            ? studyLibrary()
            : page === "Insights"
              ? insights()
              : dashboard();
  if (!session && page!=="Admin" && !(page==="Quiz" && quiz && !quiz.finished))
    $("#main").insertAdjacentHTML("afterbegin",examBanner());
  for(const [kind,position] of columns){
    const el=document.querySelector('[data-scroll-kind="'+kind+'"]');
    if(el)el.scrollTop=position;
  }
  watchFigures();
  showQuestionPage();
  loadLearningReport();
}
function dashboard() {
  const m = metrics(), fresh = m.total - m.seen, due = m.ready - fresh;
  const focus = typeof weekChapters === "function" && typeof chapterFocus === "function" ? chapterFocus(weekChapters()) : [];
  const blocks = focus.length && typeof remainingBlocks === "function" ? remainingBlocks(focus).filter(b => b.day === goal?.today) : [];
  const planHtml = focus.length
    ? '<section class="panel" id="today-plan"><div class="between"><h2>Today’s study focus</h2><button class="textbtn" data-plan-minutes="15">Timed mini-plan</button></div>' +
      (blocks.length
        ? blocks.map(b =>
            '<div class="focusrow"><span><strong>' + esc(b.c.name) + '</strong><small>' +
            esc(subjectBy(b.c.subject)?.name || "") + ' · ' + b.minutes + ' min' +
            (b.reading ? ' · Read: ' + esc(b.reading) : '') +
            (b.due || b.fresh ? ' · ' + [b.due ? b.due + ' due' : '', b.fresh ? b.fresh + ' new' : ''].filter(Boolean).join(', ') : '') +
            '</small></span><button class="primary" data-practice="chapter" data-id="' + esc(b.c.id) + '" ' +
            ((b.c.fresh + b.c.due) ? '' : 'disabled') + '>Practise</button></div>'
          ).join("")
        : focus.slice(0, 2).map(c =>
            '<div class="focusrow"><span><strong>' + esc(c.name) + '</strong><small>' +
            esc(subjectBy(c.subject)?.name || "") + ' · ' + c.due + ' due · ' + c.fresh + ' new</small></span>' +
            '<button class="primary" data-practice="chapter" data-id="' + esc(c.id) + '" ' +
            ((c.fresh + c.due) ? '' : 'disabled') + '>Practise</button></div>'
          ).join("")
      ) + '</section>'
    : '';
  return (
    '<div class="intro"><h1>Today</h1><small>' +
    esc(
      new Date().toLocaleDateString(undefined, {
        weekday: "short",
        month: "short",
        day: "numeric",
      }),
    ) +
    '</small></div><section class="today"><h2>Daily practice</h2><p>' +
    due +
    " due for review · " +
    fresh +
    ' new questions' + (goal?.target ? ' · ' + goal.done + '/' + goal.target + ' today' : '') + '</p><div class="practice-actions"><button class="light" data-action="start" ' +
    (m.ready ? "" : "disabled") +
    ">" +
    icon("play", 16) +
    (m.ready ? "Start practice" : "All caught up") +
    '</button> <button class="outline" data-action="start" data-paperless ' + (m.ready ? "" : "disabled") + '>No pen &amp; paper</button> <button class="light" data-path="Revision">Review due questions</button></div></section>' +
    (goal ? goalCard() : '') +
    planHtml +
    '<div class="sectionhead"><h2>Your subjects</h2></div><p class="progress-key">Coverage · ✓ learned · ◐ in progress · ○ new</p><input class="findstudy" id="library-search" type="search" aria-label="Search subjects and chapters" placeholder="Search subjects and chapters" value="' +
    esc(librarySearch) + '"><div id="matches">' + matchingRows() + '</div>' +
    (goal ? rhythmCard() : '')
  );
}
function shuffle(xs) {
  for (let i = xs.length - 1; i > 0; i--) {
    let j = Math.floor(Math.random() * (i + 1));
    [xs[i], xs[j]] = [xs[j], xs[i]];
  }
  return xs;
}
async function start(level, id, paperless=false) {
  // Start immediately at the current scope: Home = all, subject page = subject,
  // chapter page = chapter. Chapter selection is reserved for explicit planners.
  session = { paperless,level: level || "all", id: id || null, idx: 0, hits: 0 };
  try { await loadCard(); } catch (e) { session = null; throw e; }
}
async function loadCard() {
  const s = session, midnight = new Date();
  midnight.setHours(0,0,0,0);
  const card = s.limit && s.idx>=s.limit || s.until && Date.now()>=s.until ? null :
    await (s.preload || peekCard(s,midnight.toISOString()));
  s.preload=null;
  if (session !== s) return;
  s.card = card;
  s.result = null;
  if (card) {
    s.order = shuffle(Object.keys(card.choices));
    s.token = crypto.randomUUID();
    s.pending = null; s.activeMs=0; s.clockStart=document.hidden?null:performance.now();
  }
  if(document.body.classList.contains("reading") && $("#main")) {$("#main").innerHTML=review();watchFigures();}
  else render();
  scrollTo(0, 0);
}
function review() {
  let s = session;
  if(!s.card && s.paperless && !s.idx)return '<section class="panel narrow"><h1>No pen &amp; paper</h1><p>No eligible theory or mental-math questions are ready in this scope.</p><button class="outline" data-action="end">Return to study</button></section>';
  if (!s.card)
    return (
      '<div class="narrow panel stack"><span class="tile sage">' +
      icon("check") +
      "</span><h1>Session complete</h1><p>" +
      s.hits +
      " correct out of " +
      s.idx +
      '. Your next reviews are scheduled.</p><button class="primary" data-action="end">Return to study</button></div>'
    );
  let q = s.card,
    r = s.result,
    d = chapterBy(q.chapter);
  return (
    '<div class="narrow"><div class="intro"><h2>' +
    esc(d?.name) +
    '</h2><button class="outline" data-action="end">End session</button></div><section class="panel"><div class="between"><small>Question ' +
    (s.idx + 1) + (s.paperless?" · No pen &amp; paper":"") + (s.plan ? " of up to "+s.plan.cards.length+" · "+s.plan.minutes+" min plan" : "") +
    '</small><button class="textbtn" data-action="sound">Sound ' +
    (sound ? "on" : "off") +
    '</button></div><div class="q">' +
    math(q.prompt) + figureMarkup(q.figure,q.id) +
    '</div><div class="choices">' +
    s.order
      .map(
        (k, i) =>
          '<button class="option ' +
          (r ? (k === r.answer ? "good" : k === s.pick ? "bad" : "") : "") +
          '" data-pick="' +
          esc(k) +
          '" ' +
          (r || (s.pending && s.pending !== k) ? "disabled" : "") +
          '><span class="letter">' +
          String.fromCharCode(65 + i) +
          "</span><span>" +
          math(q.choices[k]) +
          "</span>" +
          (r && k === r.answer ? icon("check") : "") +
          "</button>",
      )
      .join("") +
    "</div>" +
    feedbackBlock(s) +
    questionTools(q.id) + '<small class="shortcuts">1–4 or A–D · Enter for next · S to save · F to flag</small>' +
    "</section></div>"
  );
}
function feedbackBlock(s){
  const r=s.result,q=s.card;
  return (r
      ? '<div class="feedback" role="status"><b>' +
        (s.pick === r.answer
          ? "Correct"
          : "Incorrect · Correct answer highlighted") +
        "</b><p>" +
        math(r.explanation) + (r.concept?'<small class="muted">'+esc(r.concept)+'</small>':'') + figureMarkup(r.solution_figure,q.id) +
        '</p></div><button class="primary" data-action="next">Next question' +
        "</button>"
      : "");
}
function beep() {
  if (!sound || !ac) return;
  [660, 880].forEach((f, i) => {
    let o = ac.createOscillator(),
      g = ac.createGain(),
      t = ac.currentTime + i * 0.09;
    o.frequency.value = f;
    o.connect(g);
    g.connect(ac.destination);
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(0.075, t + 0.012);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.14);
    o.start(t);
    o.stop(t + 0.15);
  });
}
async function answer(key) {
  let s = session;
  if (!s || s.result || s.pending && s.pending!==key) return;
  if (sound) {
    try {
      if (!ac) ac = new AudioContext();
      ac.resume().catch(()=>{});
    } catch {}
  }
  s.pending = key;
  stopAnswerClock(s);
  const r = await rpc(s.card.early?"rescue_answer":"timed_answer", {
    ...(s.card.early?{expected_at:s.card.answered_at}:{}),
    elapsed: Math.round(s.activeMs/1000),
    qid: s.card.id,
    picked: key,
    attempt: s.token,
  });
  if(session!==s)return;
  s.pick = key;
  s.result = r;
  if (key === r.answer) {
    s.hits++;
    beep();
  }
  for(const button of document.querySelectorAll("[data-pick]")){
    button.disabled=true;
    if(button.dataset.pick===r.answer)button.classList.add("good");
    else if(button.dataset.pick===key)button.classList.add("bad");
  }
  const fragment=document.createElement("template");
  fragment.innerHTML=feedbackBlock(s);
  const target=$(".choices");
  target.after(fragment.content.querySelector(".feedback"),fragment.content.querySelector('[data-action="next"]'));
  watchFigures();
  if(!s.limit || s.idx+1<s.limit){
    const midnight=new Date();midnight.setHours(0,0,0,0);
    const pending=peekCard(s,midnight.toISOString());
    s.preload=pending;
    pending.then(card=>{if(session===s && card?.figure)cachedFigure(card.figure.key,card.id,null).catch(()=>{});},
      ()=>{if(s.preload===pending)s.preload=null;});
  }
  afterFeedback(s);
}
function peekCard(s,day_start){
  return s.plan ? plannedCard(s,day_start) : rpc("next",{scope:(s.paperless?"paperless_":"")+s.level,item:s.id,day_start});
}
let excelScript;
function loadExcel(){
  if(window.XLSX)return Promise.resolve();
  if(excelScript)return excelScript;
  return excelScript=new Promise((resolve,reject)=>{
    const tag=document.createElement("script");tag.src="vendor/xlsx.js";
    tag.onload=resolve;tag.onerror=()=>{excelScript=null;tag.remove();reject(Error("Could not load Excel tools."));};
    document.head.append(tag);
  });
}
const headers = [
  "Subject",
  "Chapter",
  "Question",
  "Option A",
  "Option B",
  "Option C",
  "Option D",
  "Explanation","Concept","Question type","Deck",
];
const field = (label, name, extra = "") =>
  '<label class="field">' +
  label +
  '<input name="' +
  name +
  '" ' +
  extra +
  "></label>";
function admin() {
  const importing = adminMode === "Excel import";
  const datalist = (id, items) =>
    '<datalist id="' +
    id +
    '">' +
    [...new Set(items.map((x) => x.name))]
      .map((x) => '<option value="' + esc(x) + '"></option>')
      .join("") +
    "</datalist>";
  return (
    '<div class="panel task-panel">' +
    (examState.role === "super" ? '<label class="field">Question audience<select id="question-audience"><option value="">All exams mapped to the subject</option>' +
      examOptions(examState.exams, questionAudience) + '</select></label>' : "") +
    (importing
      ? '<div class="stack"><p>Enter the correct answer under Option A. Options C and D are optional. Question type: <strong>Theory or Concept</strong>, <strong>Mental Math</strong>, or <strong>Needs pen and Paper</strong>. Leave it blank for automatic classification. No pen &amp; paper practice includes Theory/Concept and Mental Math questions only. An optional Exam column sets the audience for each row.</p><button class="outline" data-action="template">Download Excel template</button><label class="field">Select workbook<input type="file" id="workbook" accept=".xlsx,.xls,.csv"></label><p id="import-info">' +
        esc(adminMessage) +
        '</p><button class="primary" data-action="import" ' +
        (!importRows.length ? "disabled" : "") +
        ">Import questions</button></div>"
      : '<form id="editor">' +
        (examState.role === "super" ? field("Subject", "subject", 'list="subjects" required') + datalist("subjects", data.subjects) :
          '<label class="field">Subject<select required name="subject"><option value="">Choose a subject</option>' +
          data.subjects.map(s => '<option>' + esc(s.name) + '</option>').join("") + '</select></label>') +
        field("Chapter", "chapter", 'list="chapters" required') +
        datalist("chapters", []) +conceptField("")+kindField("")+
        '<label class="field">Question<textarea name="prompt" required></textarea></label><p class="muted">Type formulas between $ signs, for example $T/J = G\\theta/L$.</p><div class="grid">' +
            ["A (correct)", "B", "C (optional)", "D (optional)"]
              .map((x, i) =>
                field("Option " + x, "o" + i, i < 2 ? "required" : ""),
              )
              .join("") +
            '</div><label class="field">Explanation<textarea name="explanation"></textarea></label>' + figureFields() + '<div class="feedback" id="preview">Formula preview</div>' +
        '<button class="primary">Save ' +
        adminMode.toLowerCase() +
        "</button></form>") +
    "</div>" +
    (importing && examState.role==="super" ? '<section class="panel task-panel"><h2>Export question bank</h2><p>Includes all subjects, chapters and exam audiences. Option A contains the correct answer.</p><button class="outline" data-action="export-bank">Export all questions (.xlsx)</button><p role="status" id="export-status"></p></section>' : '')
  );
}
async function exportBank() {
  const button=$('[data-action="export-bank"]'), status=$("#export-status");
  button.disabled=true;
  let after=null;
  const questions=[];
  try {
    while(true){
      const batch=await rpc("export_questions",{after_id:after});
      for(const row of batch) questions.push(row);
      status.textContent=questions.length+" questions collected.";
      if(batch.length<500)break;
      after=batch[batch.length-1].id;
    }
    if(!questions.length){status.textContent="The question bank is empty.";return;}
    questions.sort((a,b)=>a.subject.localeCompare(b.subject)||a.chapter.localeCompare(b.chapter)||
      a.prompt.localeCompare(b.prompt)||a.id.localeCompare(b.id));
    const workbook=XLSX.utils.book_new(), perSheet=25000;
    for(let start=0;start<questions.length;start+=perSheet){
      const rows=questions.slice(start,start+perSheet).map(q=>{
        const [a,b,c="",d=""]=q.options;
        const row=[q.subject,q.chapter,q.prompt,a,b,c,d,q.explanation,q.concept || "",q.kind || "",q.deck || "",q.exam || "",q.figure?.key||"",q.figure?.caption||"",q.solution_figure?.key||"",q.solution_figure?.caption||""];
        if(row.some(value=>String(value).length>32767))
          throw Error("Excel’s cell length limit is exceeded by question "+q.id+".");
        return row;
      });
      const sheet=XLSX.utils.aoa_to_sheet([[...headers,"Exam","Figure key","Figure caption","Solution figure key","Solution figure caption"],...rows]);
      sheet["!cols"]=[26,30,80,38,38,38,38,74,30].map(wch=>({wch}));
      sheet["!autofilter"]={ref:sheet["!ref"]};
      XLSX.utils.book_append_sheet(workbook,sheet,start?"Questions "+(1+start/perSheet):"Questions");
    }
    await appendExcelFigures(workbook,questions);
    XLSX.writeFile(workbook,"Quiz_Loop_Questions_"+new Date().toISOString().slice(0,10)+".xlsx",{compression:true});
    status.textContent=questions.length+" questions exported.";
  } catch(error){status.textContent="Export failed. "+error.message;throw error;}
  finally{button.disabled=false;}
}

function template() {
  let wb = XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(
    wb,
    XLSX.utils.aoa_to_sheet([
      headers,
      [
        "Mechanical Engineering",
        "Mechanics of Solids",
        "For a uniform circular shaft, which expression gives the angle of twist?",
        "$TL/(GJ)$",
        "$GJ/(TL)$",
        "$TJ/(GL)$",
        "$GL/(TJ)$",
        "Assume linear elasticity and constant torque.",
        "",
        "Theory or Concept",
        "",
      ],
    ]),
    "Questions",
  );
  XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet([
    ["Question type", "Accepted value", "Practice behaviour"],
    ["Theory or Concept", "Theory or Concept / Conceptual / conceptual", "Included in No pen & paper practice"],
    ["Mental Math", "Mental Math / mental", "Included in No pen & paper practice"],
    ["Needs pen and Paper", "Needs pen and Paper / Written / written", "Excluded from No pen & paper practice"],
    ["Automatic", "Leave blank", "The app classifies the question automatically where possible"]
  ]), "Instructions");
  XLSX.writeFile(wb, "Quiz_Loop_Questions.xlsx");
}
function parseRows(sheet,assets) {
  let [head, ...rows] = XLSX.utils.sheet_to_json(sheet, {
    header: 1,
    defval: "",
    raw: false,
  });
  let cols = headers.map((h) =>
    (head || []).findIndex(
      (x) => String(x).trim().toLowerCase() === h.toLowerCase(),
    ),
  );
  if ([0, 1, 2, 3, 4].some((i) => cols[i] < 0))
    throw Error("Missing required headings. Use the Excel template.");
  const examCol=(head || []).findIndex(v=>String(v).trim().toLowerCase()==="exam");
  let items = [];
  rows.forEach((row, i) => {
    if (!row.some((v) => String(v).trim())) return;
    let [subject, chapter, prompt, a, b, c, d, explanation,concept,type,deck] = cols.map(
        (j) => (j >= 0 ? String(row[j] ?? "").trim() : ""),
      ),
      options = [a, b, c, d].filter(Boolean);
    if (!subject || !chapter || !prompt || !a || !b)
      throw Error("Row " + (i + 2) + " is missing a required value.");
    if (new Set(options.map((v) => v.toLowerCase())).size !== options.length)
      throw Error("Duplicate options in row " + (i + 2) + ".");
    const kindInput=type.trim().toLowerCase();
    const kindAliases={
      "theory or concept":"conceptual", "theory/concept":"conceptual", "concept":"conceptual", "conceptual":"conceptual",
      "mental math":"mental", "mental mathematics":"mental", "mental":"mental",
      "needs pen and paper":"written", "needs pen & paper":"written", "pen and paper":"written", "written":"written"
    };
    const kind=kindInput ? kindAliases[kindInput] : "";
    if(kindInput && !kind)throw Error("Row "+(i+2)+": Question type must be Theory or Concept, Mental Math, Needs pen and Paper, or blank.");
    const item={subject,chapter,deck,prompt,options,explanation,concept,kind};
    for(const [slot,prefix] of [["figure","Figure"],["solution_figure","Solution figure"]]){
      const key=row[head.indexOf(prefix+" key")];if(!key)continue;
      const asset=assets.get(key);if(!asset)throw Error("Missing figure in row "+(i+2));
      item[slot]={mime:asset.mime,data:asset.data,caption:String(row[head.indexOf(prefix+" caption")]||"")};
    }
    if(examCol>=0){
      const name=String(row[examCol]??"").trim(), exam=examState.exams.find(e=>e.name===name);
      if(name && (!exam || (examState.role!=="super" && exam.id!==examState.active)))
        throw Error("Row "+(i+2)+" references an unavailable exam: "+name);
      item.exam=exam?.id || null;
    }
    items.push(item);
  });
  if (!items.length)
    throw Error("This sheet contains no question rows.");
  return items;
}
function account() {
  dlg.innerHTML =
    '<div class="between"><h2>My account</h2><button class="outline" data-action="close">Close</button></div><p class="field">' +
    esc(user.email) +
    '</p><p class="field"><button class="outline" type="button" data-action="sound">' +
    icon("volume", 16) +
    " Sound " +
    (sound ? "on" : "off") +
    '</button></p>' + (goal?prefs():'') + (examState.role === 'user' ? enrollmentForm() : '') + '<button class="outline" data-action="logout">Sign out</button>';
  if (!dlg.open) dlg.showModal();
}
async function run(fn) {
  if (busy) return;
  busy = true;
  try {
    await fn();
  } catch (e) {
    toast(e.message || "Please try again.");
    if ($("#dialog-status")) $("#dialog-status").textContent = e.message;
    if (session?.pending && !session.result) {
      for(const option of document.querySelectorAll("[data-pick]"))option.disabled=option.dataset.pick!==session.pending;
    }
  } finally {
    busy = false;
  }
}
document.addEventListener("click", (e) => {
  let b = e.target.closest("button");
  if (!b || b.disabled || busy || (b.form && b.type === "submit")) return;
  if (b.dataset.nav) {
    if(b.dataset.nav==="Syllabus") {run(async()=>{await refreshHome();openPath("Syllabus");});return;}
    openPath(b.dataset.nav);
    return;
  }
  run(async () => {
    if(await syllabusClick(b))return;
    if(b.dataset.short)return shortSession(b.dataset.short);
    if("clearDate" in b.dataset)return setDate(null);
    if("showDate" in b.dataset){b.outerHTML=dateForm();const input=$("#goal input");input.focus();try{input.showPicker();}catch{}return;}
    if (await adminClick(b) || await loopClick(b)) return;
    if (b.dataset.path) {
      if (b.dataset.path.startsWith("Admin/")) {
        await Promise.all([refresh(),refreshTools(),rpc("exam_state").then(v=>examState=v)]);
      }
      return openPath(b.dataset.path);
    }
    if (b.dataset.practice) return start(b.dataset.practice,b.dataset.id,b.hasAttribute("data-paperless"));
    if (b.dataset.action === "end") {
      await refreshHome();
      session = null;
      render();
      return;
    }

    if(session)clearTimeout(session.timer);
    if (b.dataset.pick) return answer(b.dataset.pick);
    switch (b.dataset.action) {
      case "next":
        session.idx++;
        try {
          await loadCard();
        } catch (e) {
          session.idx--;
          throw e;
        }
        break;
      case "start":
        await start("all", null, b.hasAttribute("data-paperless"));
        break;
      case "account":
        account();
        break;
      case "close":
        dlg.close();
        break;
      case "sound":
        sound = !sound;
        localStorage.setItem("recall-muted", sound ? "0" : "1");
        if(session || dlg.open){b.innerHTML=icon("volume",16)+" Sound "+(sound?"on":"off");}else render();
        break;
      case "export-bank":
        await loadExcel();await exportBank();
        break;
      case "template":
        await loadExcel();template();
        break;
      case "import": {
        let added=0, processed=0;
        const total=importRows.length, audience=$("#question-audience"), file=$("#workbook");
        const target=audience?.value || null;
        importRows=importRows.map(row=>Object.hasOwn(row,"exam")?row:{...row,exam:target});
        if(audience)audience.disabled=true;
        file.disabled=true;
        try {
          while(importRows.length) {
            const batch=[];let bytes=0;
            for(const row of importRows.slice(0,500)){
              const size=(row.figure?.data.length||0)+(row.solution_figure?.data.length||0);
              if(batch.length && bytes+size>3000000)break;
              bytes+=size;batch.push(row);
            }
            added+=await rpc("import",{items:batch});
            processed+=batch.length;
            importRows.splice(0,batch.length);
            adminMessage=processed+" of "+total+" processed · "+added+" added · "+(processed-added)+" duplicates skipped.";
            if($("#import-info")) $("#import-info").textContent=adminMessage;
          }
        } catch(error) {
          adminMessage=processed+" rows processed. "+importRows.length+" rows remain. "+error.message;
          if($("#import-info")) $("#import-info").textContent=adminMessage;
          throw error;
        } finally {
          if(audience)audience.disabled=false;
          file.disabled=false;
        }
        await refresh();
        render();
        break;
      }
      case "logout": {
        let { error } = await db.auth.signOut();
        if (error) throw error;
        location.reload();
        break;
      }
    }
  });
});
document.addEventListener("input", (e) => {
  if(e.target.matches('#editor [name="subject"]')){
    const subject=data.subjects.find(x=>x.name===e.target.value.trim());
    $("#chapters").innerHTML=data.chapters.filter(c=>c.subject===subject?.id)
      .map(c=>'<option value="'+esc(c.name)+'"></option>').join("");
  }
  if (e.target.closest("#editor") && $("#preview")) {
    let f = new FormData($("#editor"));
    $("#preview").innerHTML =
      ["prompt", "o0", "o1", "o2", "o3", "explanation"]
        .map((k) => f.get(k))
        .filter(Boolean)
        .map((x) => "<p>" + math(x) + "</p>")
        .join("") || "Formula preview";
  }
});
document.addEventListener("change", async (e) => {
  if (e.target.id === "question-audience") questionAudience = e.target.value;
  if (e.target.id === "mode") {
    adminMode = e.target.value;
    render();
  }
  if (e.target.id === "workbook") {
    let file = e.target.files[0];
    importRows = [];
    adminMessage = "";
    if (file) {
      try {
        await loadExcel();
        const wb=XLSX.read(await file.arrayBuffer(),{type:"array"});
        const [first,...rest]=wb.SheetNames;
        const sheets=[first,...rest.filter(name=>/^Questions [2-9]$|^Questions [1-9]\d+$/.test(name))];
        const parsed=[],assets=excelAssets(wb);
        for(const name of sheets){
          try {for(const row of parseRows(wb.Sheets[name],assets)) parsed.push(row);}
          catch(error){throw Error(name+" · "+error.message);}
        }
        importRows=parsed;
        adminMessage =
          importRows.length +
          " valid rows · First question: " +
          importRows[0].prompt;
      } catch (err) {
        adminMessage = err.message;
      }
    }
    render();
  }
});
document.addEventListener("submit", (e) => {
  e.preventDefault();
  let f = Object.fromEntries(new FormData(e.target)),
    id = e.target.id,
    action = e.submitter?.value;
  run(async () => {
    if (await examSubmit(id,e.target,f) || await adminSubmit(id, f) || await loopSubmit(id, e.target, f)) return;
    if (id === "auth") {
      let resp =
        action === "signup"
          ? await db.auth.signUp(f)
          : await db.auth.signInWithPassword(f);
      if (resp.error) throw resp.error;
      if (!resp.data.session) {
        $("#dialog-status").textContent =
          "Check your email to confirm your account, then sign in.";
        return;
      }
      location.reload();
    } else if (id === "editor") {
      let item = {
        ...f, ...await readFigures(e.target),
        options: [f.o0, f.o1, f.o2, f.o3]
          .map((x) => (x || "").trim())
          .filter(Boolean),
      };
      let n = await rpc("import", { items: [item] });
      toast(
        adminMode === "Question"
          ? n
            ? "Question saved."
            : "This question already exists."
          : "Saved.",
      );
      await refresh();
      render();
    }
  });
});
async function boot() {
  const config = window.RECALL_CONFIG;
  if (!config?.url || !config?.key)
    throw Error(
      "Supabase configuration missing. Check the Vercel environment variables and redeploy.",
    );
  db = supabase.createClient(config.url, config.key);
  const { data: auth, error } = await db.auth.getSession();
  if (error) throw error;
  user = auth.session?.user;
  if (!user) {
    app.innerHTML =
      '<main class="wrap narrow"><section class="panel stack"><span class="mark">' +
      icon("layers") +
      '</span><h1>Quiz Loop</h1><p>Sign in to review your subjects and track your progress.</p><form id="auth">' +
      field("Email", "email", 'type="email" required autocomplete="email"') +
      field(
        "Password",
        "password",
        'type="password" required minlength="6" autocomplete="current-password"',
      ) +
      '<div class="row"><button class="primary" value="login">Sign in</button><button class="outline" value="signup">Create account</button></div></form><p role="status" id="dialog-status"></p></section></main>';
    return;
  }
  db.auth.onAuthStateChange((event, current) => {
    if (
      event === "SIGNED_OUT" ||
      (current?.user && current.user.id !== user.id)
    )
      location.reload();
  });
  examState = await rpc("exam_state");
  if (!await rpc("access")) {
    app.innerHTML = '<main class="wrap narrow"><section class="panel stack"><h1>Exam enrollment</h1><p>' + esc(user.email) + '</p>' + enrollmentForm() + '<button class="primary" onclick="location.reload()">Check approval</button><button class="outline" data-action="logout">Sign out</button></section></main>';
    return;
  }
  await Promise.all([refreshHome(),syncQuiz()]);
  readPath();
  render();await deepLink();
}
boot().catch((e) => {
  app.innerHTML =
    '<main class="panel narrow stack"><h2>Workspace unavailable</h2><p>' +
    esc(e.message) +
    '</p><button class="outline" id="retry">Retry</button></main>';
  $("#retry").onclick = () => location.reload();
});
document.addEventListener("visibilitychange",async ()=>{
  if(document.hidden || !user || !data || session || busy || dlg.open || !["Dashboard","Syllabus"].includes(page))return;
  try{
    await refreshHome();
    if(!session && !busy && !dlg.open && page==="Syllabus"){render();return;}
    if(session || busy || dlg.open || page!=="Dashboard" || studyLevel!=="root")return;
    const fresh=document.createElement("template");fresh.innerHTML=dashboard();
    for(const selector of [".today","#matches"]){
      const old=$(selector),updated=fresh.content.querySelector(selector);
      if(old && updated && !old.contains(document.activeElement) && !old.isEqualNode(updated))old.replaceWith(updated);
    }
  }catch(err){toast(err.message);}
});
if("serviceWorker" in navigator)navigator.serviceWorker.register("/sw.js",{updateViaCache:"none"}).then(reg=>reg.update()).catch(()=>{});
