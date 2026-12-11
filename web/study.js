let studyLevel = "root",
  studyId = "",
  librarySearch = "";
function chapterId(q) {
  return q.chapter;
}
function readPath() {
  let [tab, level, id] = location.hash.slice(1).split("/");
  if (level === "deck") { id = data.legacyDecks?.[id]; level = "chapter"; }
  if (tab === "Subjects") tab = "Dashboard";
  page = [
    "Quiz",
    "Saved",
    "Insights",
    "Syllabus",
    "Dashboard",
    ...(data.admin ? ["Admin"] : []),
  ].includes(tab)
    ? tab
    : "Dashboard";
  questionOffset = 0;
  studyLevel = "root";
  studyId = "";
  if (
    page === "Dashboard" &&
    { subject: subjectBy, chapter: chapterBy }[level]?.(id)
  ) {
    studyLevel = level;
    studyId = id;
  }
}
function openPath(path) {
  session = null;
  if (location.hash.slice(1) === path) {
    readPath();
    render();
  } else location.hash = path;
  scrollTo(0, 0);
}
window.addEventListener("hashchange", () => {
  if (!user || !data) return;
  session = null;
  readPath();
  render();
  scrollTo(0, 0);
});
const route = (level, id) => "Dashboard/" + level + "/" + id;
function metrics(level, id) {
  const m = { total: 0, seen: 0, learned: 0, ready: 0, missed: 0 };
  for (const group of data.groups) {
    if (level && group[level] !== id) continue;
    for (const key of Object.keys(m)) m[key] += group[key];
  }
  m.pct = m.total ? Math.floor(100 * m.learned / m.total) : 0;
  return m;
}
function bar(m) {
  const learning = m.seen - m.learned;
  const label = m.learned + " learned, " + learning + " learning, " + (m.total-m.seen) + " unattempted";
  return '<div class="mastery" role="img" aria-label="' + label + '" title="Coverage · ' + label +
    '"><span class="track"><i class="learned" style="flex:' + m.learned +
    '"></i><i class="learning" style="flex:' + learning +
    '"></i><i style="flex:' + (m.total-m.seen) + '"></i></span><b>' + coverage(m.seen,m.total) + '</b></div>';
}
function coverage(n,total){
  if(!n || !total)return "0%";
  if(n===total)return "100%";
  const pct=Math.round(n*1000/total)/10;
  return pct===0 ? "&lt;0.1%" : pct===100 ? "&gt;99.9%" : pct+"%";
}
function progressCounts(m){
  return '<span class="progress-counts">'+[[m.learned,"Learned","✓","green"],[m.seen-m.learned,"In progress","◐","red"],[m.total-m.seen,"New","○","grey"]]
   .map(([n,label,symbol,color])=>'<span class="'+color+'" title="'+label+'" aria-label="'+n+' '+label+'">'+symbol+' '+n+'</span>').join("")+'</span>';
}
function catalogueRows(level, items) {
  return items.length
    ? '<div class="catalogue">' +
        items
          .map((item, i) => {
            const m = metrics(level, item.id);
            const chapters =
              level === "subject"
                ? data.chapters.filter((c) => c.subject === item.id).length
                : 0;
            const detail =
              level === "subject"
                ? chapters + " chapter" + (chapters === 1 ? "" : "s")
                : m.ready + " ready to practise";
            return (
              '<button class="catalogrow" data-path="' +
              route(level, item.id) +
              '"><span class="tile ' +
              colors[i % 4] +
              '">' +
              icon(
                level === "subject"
                  ? i % 2
                    ? "matrix"
                    : "gear"
                  : level === "chapter"
                    ? "book"
                    : "layers",
                23,
              ) +
              '</span><span class="rowbody"><strong>' +
              esc(item.name) +
              "</strong><small>" +
              detail +
              "</small>" +
              bar(m) + progressCounts(m) +
              '</span><span class="chev" aria-hidden="true">›</span></button>'
            );
          })
          .join("") +
        "</div>"
    : '<p class="panel muted">No ' +
        { subject: "subjects", chapter: "chapters" }[level] +
        " yet.</p>";
}
function back(path, label) {
  return (
    '<button class="back" data-path="' +
    esc(path) +
    '">‹ &nbsp;' +
    esc(label) +
    "</button>"
  );
}
function matchingRows() {
  const needle = librarySearch.trim().toLowerCase();
  if (!needle) return catalogueRows("subject", data.subjects);
  const groups = [
    ["subject", data.subjects],
    ["chapter", data.chapters],
  ];
  return (
    groups
      .map(([type, items]) => {
        const found = items.filter((x) =>
          x.name.toLowerCase().includes(needle),
        );
        return found.length
          ? '<h2 class="subheading">' +
              { subject: "Subjects", chapter: "Chapters" }[
                type
              ] +
              "</h2>" +
              catalogueRows(type, found)
          : "";
      })
      .join("") ||
    '<p class="panel muted">No matching subjects or chapters.</p>'
  );
}
document.addEventListener("input", (event) => {
  if (event.target.id === "library-search") {
    librarySearch = event.target.value;
    document.querySelector("#matches").innerHTML = matchingRows();
  }
});
function studyLibrary() {
  const level = studyLevel,
    id = studyId,
    obj = { subject: subjectBy, chapter: chapterBy }[level](id);
  const parent = level === "chapter" ? subjectBy(obj.subject) : null;
  const m = metrics(level, id);
  let result =
    back(
      parent
        ? route("subject", parent.id)
        : "Dashboard",
      parent?.name || "Subjects",
    ) +
    '<section class="studyhead"><small>' +
    esc(level) +
    "</small><h1>" +
    esc(obj.name) +
    "</h1>" +
    bar(m) + progressCounts(m) +
    '<button class="primary" data-practice="' +
    level +
    '" data-id="' +
    esc(id) +
    '" ' +
    (m.ready ? "" : "disabled") +
    ">" +
    icon("play", 15) +
    (m.ready
      ? "Practise " + level + " · " + m.ready + " ready"
      : "No questions due") +
    '</button> <button class="outline" data-paperless data-practice="'+level+'" data-id="'+esc(id)+'">No pen &amp; paper</button></section>';
  if (level === "subject")
    return (
      result +
      '<h2 class="subheading">Chapters</h2>' +
      catalogueRows(
        "chapter",
        data.chapters.filter((c) => c.subject === id),
      )
    );
  if (m.total && m.seen === m.total)
    result += '<button class="outline" data-reset="' + esc(id) + '">Reset chapter progress</button>';
  return result + '<h2 class="subheading">Questions</h2><div id="question-page">Loading questions…</div>';
}
let questionOffset = 0;
async function showQuestionPage() {
  const el = $("#question-page");
  if (!el) return;
  const offset = questionOffset, level = studyLevel, id = studyId;
  try {
    const rows = await rpc("page", { scope: level, item: id, page_offset: offset });
    if (!el.isConnected || offset !== questionOffset) return;
    el.innerHTML = rows.map((q,i) => {
      const status = !q.due ? "Unattempted" : q.learned ? "Learned" : "Learning";
      return '<button class="qrow" data-practice="question" data-id="' + esc(q.id) +
        '" ' + (available(q) ? "" : "disabled") + '><span class="qnumber ' + status.toLowerCase() +
        '" aria-label="' + status + '">' + (offset+i+1) + '</span><span><strong>' + math(q.prompt) +
        '</strong><small>' + status + '</small></span></button>' + (examState.role==='super'?uiButton('Edit question','data-edit-existing="'+esc(q.id)+'"','mini'):'');
    }).join("") || '<p class="muted">No questions here yet.</p>';
    if (offset) el.innerHTML += '<button class="outline" data-offset="' + (offset-40) + '">Previous</button> ';
    if (offset+rows.length < metrics(level,id).total)
      el.innerHTML += '<button class="outline" data-offset="' + (offset+40) + '">Next page</button>';
  } catch (error) { el.textContent = error.message; }
}
function subjectAssessment(m) {
  if (!m.seen) return "Not started";
  if (m.seen < Math.min(5, m.total)) return "Early practice";
  const recall = (m.seen - m.missed) / m.seen;
  if (recall <= 0.7) return "Needs attention";
  if (m.learned / m.total >= 0.7 && recall >= 0.8) return "Strong";
  return "Building mastery";
}
function insights() {
  const subjects = data.subjects.map(item => ({item, m:metrics("subject",item.id)}))
    .filter(({m}) => m.total > 0);
  let html = '<h1>Learning insights</h1>'+goalCard()+rhythmCard()+'<div id="learning-report" aria-live="polite">Loading progress…</div>';
  if (!subjects.length) return html + '<p class="panel muted">Add questions to a subject to see its progress here.</p>';
  const percent = (n,d) => Math.round(100*n/d) + "%";
  const guidance = {
    "Needs attention": "Revisit these subjects first. At least 30% of attempted questions were incorrect on their latest attempt.",
    "Strong": "At least 70% of the subject is learned, and at least 80% of attempted questions were correct on their latest attempt.",
    "Building mastery": "Keep up the spaced reviews. Three consecutive correct answers move a question into learned.",
    "Early practice": "Attempt five distinct questions, or the whole subject if it has fewer, to get a strength assessment.",
    "Not started": "Start practising to establish a baseline."
  };
  for (const [status, note] of Object.entries(guidance)) {
    const rows = subjects.filter(({m}) => subjectAssessment(m) === status);
    if (!rows.length) continue;
    rows.sort((a,b) => {
      if (status === "Needs attention") return b.m.missed/b.m.seen - a.m.missed/a.m.seen || a.item.name.localeCompare(b.item.name);
      return b.m.learned/b.m.total - a.m.learned/a.m.total || a.item.name.localeCompare(b.item.name);
    });
    html += '<section><h2 class="subheading">' + status + '</h2><p class="insightnote">' + note + '</p>';
    for (const {item,m} of rows) {
      const detail = m.seen ? m.pct + '% learned · ' + m.seen + ' of ' + m.total + ' attempted' +
        ' · Latest answers correct: ' + percent(m.seen-m.missed,m.seen) : m.total + ' questions available';
      html += '<button class="focusrow" data-path="' + route("subject",item.id) +
        '"><span><strong>' + esc(item.name) + '</strong><small>' + detail +
        '</small></span><span class="chev" aria-hidden="true">›</span></button>';
    }
    html += '</section>';
  }
  return html;
}
async function loadLearningReport(){
  const el=$("#learning-report");
  if(!el)return;
  try{
    const report=await rpc("learning_report",{zone_name:Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC"});
    if(!el.isConnected)return;
    const rate=(hits,n)=>n?Math.round(100*hits/n)+"%":"—";
    const sum=(rows,k)=>rows.reduce((n,r)=>n+r[k],0);
    const days=new Map(report.days.map(d=>[d.day,d]));
    const localKey=d=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,"0"),String(d.getDate()).padStart(2,"0")].join("-");
    const fortnight=Array.from({length:14},(_,i)=>{
      const d=new Date();d.setDate(d.getDate()-13+i);
      return {date:d,...(days.get(localKey(d))||{attempts:0,correct:0,reviews:0,hits:0})};
    });
    const week=fortnight.slice(7),previous=fortnight.slice(0,7),total=metrics();
    const priority=c=>Number(c.repeat>0)*2+Number(c.reviews>=3 && c.hits/c.reviews<0.7);
    const due=report.chapters.filter(c=>c.due>0).sort((a,b)=>priority(b)-priority(a)||b.repeat-a.repeat||b.due-a.due);
    let next='<h2>Revise next</h2><button class="textbtn" data-plan-minutes="10">Defeated this week: '+report.defeated+' · Still stubborn: '+report.stubborn+'</button>';
    const rescueCount=garden.reduce((sum,c)=>sum+c.fading+c.wilting,0);
    if(rescueCount)next+='<button class="outline" data-short="rescue">Review fading questions</button>';
    for(const c of report.concepts)next+='<button class="focusrow" data-practice="revision" data-id="'+esc(c.chapter)+'"><span>'+esc(c.concept)+' · '+c.weak+' of '+c.sample+' questions weak<small>'+esc(chapterBy(c.chapter)?.name)+'</small></span></button>';
    next+=due.length?due.slice(0,3).map(c=>{
      const chapter=chapterBy(c.id),m=metrics("chapter",c.id);
      return '<article class="revision-row"><div><small>'+esc(subjectBy(chapter?.subject)?.name)+'</small><strong>'+esc(chapter?.name)+'</strong><small>'+
        c.due+' due · '+m.seen+'/'+m.total+' attempted'+(c.repeat?' · '+c.repeat+' repeatedly missed':'')+
        (c.reviews?' · '+rate(c.hits,c.reviews)+' on '+c.reviews+' later attempts':'')+
        '</small></div><button class="outline" data-practice="revision" data-id="'+esc(c.id)+'">Revise</button></article>';
    }).join(""):'<p class="muted">No scheduled reviews are due. You can practise new questions from the dashboard.</p>';
    const max=Math.max(1,...week.map(d=>d.attempts));
    const bars=week.map(d=>'<div title="'+esc(d.date.toLocaleDateString())+'"><b>'+d.attempts+'</b><i style="height:'+Math.round(43*d.attempts/max)+'px"></i><small>'+esc(d.date.toLocaleDateString(undefined,{weekday:"short"}))+'</small></div>').join("");
    el.innerHTML='<section class="panel">'+next+'</section><section class="panel"><h2>Practice this week</h2><div class="study-week">'+bars+'</div><p>'+
      sum(week,"attempts")+' attempts · '+rate(sum(week,"correct"),sum(week,"attempts"))+' correct · '+week.filter(d=>d.attempts>=3).length+' active days</p><small>Previous 7 days · '+
      sum(previous,"attempts")+' attempts · '+rate(sum(previous,"correct"),sum(previous,"attempts"))+' correct</small></section>'+
      '<section class="panel"><h2>Retention and coverage</h2><p>Last 30 days · '+rate(sum(report.days,"hits"),sum(report.days,"reviews"))+
      ' correct across '+sum(report.days,"reviews")+' repeat attempts.</p><small>'+coverage(total.seen,total.total)+' attempted · '+total.learned+' learned of '+total.total+' questions · '+sum(due,"due")+' reviews due</small></section>';
  }catch(error){if(el.isConnected)el.textContent=error.message;}
}
