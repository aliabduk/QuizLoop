const figureSlots = {figure:"Question figure", solution_figure:"Solution figure"};
function figureMarkup(fig,id,run=""){
  if(!fig?.key)return "";
  return '<figure class="engineering" data-asset="'+esc(fig.key)+'" data-question="'+esc(id)+'" data-run="'+esc(run)+'"><button type="button" data-enlarge disabled aria-label="Enlarge figure"><img hidden alt="'+esc(fig.caption||"Engineering figure")+'"><span>Loading figure…</span></button><figcaption>'+esc(fig.caption)+'</figcaption></figure>';
}
const figureObserver=new IntersectionObserver(entries=>{
  for(const {target,isIntersecting} of entries){
    if(!isIntersecting)continue;
    figureObserver.unobserve(target);
    loadFigure(target);
  }
});
const imageCache=new Map(),figureRequests=new Map();
let cachedBytes=0;
async function cachedFigure(asset,qid,run_id){
  const hit=imageCache.get(asset);
  if(hit){imageCache.delete(asset);imageCache.set(asset,hit);return hit;}
  if(figureRequests.has(asset))return figureRequests.get(asset);
  const pending=rpc("figure",{asset,qid,run_id}).then(file=>{
    const url="data:"+file.mime+";base64,"+file.data;
    imageCache.set(asset,url);cachedBytes+=url.length*2;
    while(cachedBytes>20*1024*1024){const key=imageCache.keys().next().value;cachedBytes-=imageCache.get(key).length*2;imageCache.delete(key);}
    return url;
  }).finally(()=>figureRequests.delete(asset));
  figureRequests.set(asset,pending);return pending;
}
async function loadFigure(el){
  const {asset,question,run}=el.dataset, btn=el.querySelector("button"), img=btn.querySelector("img"), label=btn.querySelector("span");
  try{
    img.src=await cachedFigure(asset,question,run||null);
    await img.decode();
    img.hidden=false;label.textContent="Enlarge";btn.disabled=false;
    delete btn.dataset.retryFigure;
  }catch{
    label.textContent="Retry loading figure";btn.disabled=false;btn.dataset.retryFigure="";
  }
}
function watchFigures(){
  document.querySelectorAll(".engineering:not([data-watched])").forEach(el=>{el.dataset.watched="";figureObserver.observe(el);});
}
function figureFields(q={}){
  return Object.entries(figureSlots).map(([slot,title])=>'<fieldset class="figure-editor" data-slot="'+slot+'"><legend>'+title+'</legend>'+
    figureMarkup(q[slot],q.id)+'<label class="field">'+(q[slot]?"Replace image":"Attach image")+' · PNG, JPEG or WebP, up to 1 MiB<input type="file" accept="image/png,image/jpeg,image/webp"></label>'+
    '<img class="upload-preview" hidden alt="Selected figure"><label class="field">Caption or diagram description<input maxlength="400" data-caption value="'+esc(q[slot]?.caption)+'"></label>'+
    (q[slot]?'<label><input type="checkbox" data-clear> Remove existing figure</label>':'')+'</fieldset>').join("");
}
function imageData(file){
  if(!["image/png","image/jpeg","image/webp"].includes(file.type)||file.size>1048576)throw Error("Choose a PNG, JPEG or WebP up to 1 MiB.");
  return new Promise((resolve,reject)=>{const reader=new FileReader();reader.onerror=()=>reject(Error("Could not read image."));reader.onload=()=>resolve(reader.result);reader.readAsDataURL(file);});
}
document.addEventListener("change",async e=>{
  const field=e.target.closest("[data-slot]");
  if(!field || e.target.type!=="file")return;
  const input=e.target,img=field.querySelector(".upload-preview");
  img.hidden=true;
  if(!input.files[0])return;
  try{img.src=await imageData(input.files[0]);await img.decode();img.hidden=false;if(field.querySelector("[data-clear]"))field.querySelector("[data-clear]").checked=false;}
  catch(err){input.value="";toast(err.message);}
});
async function readFigures(form,q={}){
  const result={};
  for(const el of form.querySelectorAll("[data-slot]")){
    const slot=el.dataset.slot, file=el.querySelector('[type="file"]').files[0],caption=el.querySelector("[data-caption]").value.trim();
    if(el.querySelector("[data-clear]")?.checked)result[slot]=null;
    else if(file)result[slot]={mime:file.type,data:(await imageData(file)).split(",")[1],caption};
    else result[slot]=q[slot]?{key:q[slot].key,caption}:null;
  }
  return result;
}
document.addEventListener("click",e=>{
  const btn=e.target.closest("[data-enlarge]");
  if(!btn)return;
  if("retryFigure" in btn.dataset){btn.disabled=true;loadFigure(btn.closest("figure"));return;}
  const viewer=document.querySelector("#figure-view"),img=btn.querySelector("img");
  viewer.querySelector("img").src=img.src;viewer.querySelector("img").alt=img.alt;viewer.showModal();
});
async function appendExcelFigures(book,questions){
  const keys=new Set(questions.flatMap(q=>Object.keys(figureSlots).map(slot=>q[slot]?.key)).filter(Boolean));
  let rows=[],page=1;
  function flush(){
    XLSX.utils.book_append_sheet(book,XLSX.utils.aoa_to_sheet([["Key","MIME","Part","Data"],...rows]),page===1?"Figures":"Figures "+page);
    page++;rows=[];
  }
  for(const key of keys){
    const f=await rpc("figure",{asset:key});
    for(let i=0;i<f.data.length;i+=30000){
      rows.push([key,f.mime,1+i/30000,f.data.slice(i,i+30000)]);
      if(rows.length===25000)flush();
    }
  }
  if(rows.length)flush();
}
function excelAssets(book){
  const assets=new Map();
  for(const name of book.SheetNames.filter(n=>/^Figures(?: [0-9]+)?$/.test(n))){
    for(const [key,mime,part,data] of XLSX.utils.sheet_to_json(book.Sheets[name],{header:1}).slice(1)){
      if(!assets.has(key))assets.set(key,{mime,data:"",parts:0});
      const f=assets.get(key);
      if(++f.parts!==Number(part)||f.mime!==mime||typeof data!=="string")throw Error("Invalid figure data in "+name);
      f.data+=data;
    }
  }
  return assets;
}
