begin;
create schema if not exists recall;
revoke all on schema recall from public, anon, authenticated;
create table if not exists recall.admins(user_id uuid primary key references auth.users on delete cascade);
create table if not exists recall.subjects(id uuid primary key default gen_random_uuid(), name text unique not null);
create table if not exists recall.chapters(id uuid primary key default gen_random_uuid(), subject uuid not null references recall.subjects, name text not null, unique(subject,name));
create table if not exists recall.decks(id uuid primary key default gen_random_uuid(), chapter uuid not null references recall.chapters, name text not null, unique(chapter,name));
create table if not exists recall.questions(id uuid primary key default gen_random_uuid(), deck uuid not null references recall.decks, prompt text not null, choices jsonb not null, answer text not null, explanation text not null default '');
alter table recall.questions add column if not exists chapter uuid references recall.chapters;
update recall.questions q set chapter=d.chapter from recall.decks d where q.deck=d.id and q.chapter is null;
alter table recall.questions alter column chapter set not null, alter column deck drop not null;
create table if not exists recall.progress(user_id uuid references auth.users on delete cascade, question uuid references recall.questions, stage integer not null, due timestamptz not null, primary key(user_id,question));
create table if not exists recall.attempts(user_id uuid references auth.users on delete cascade, token uuid, question uuid references recall.questions, choice text not null, correct boolean not null, at timestamptz default now(),primary key(user_id,token));
create index if not exists recall_history on recall.attempts(user_id,at);
create table if not exists recall.approved_users(user_id uuid primary key references auth.users on delete cascade);
create table if not exists recall.super_admin (
 singleton boolean primary key default true check(singleton),
 user_id uuid unique not null references auth.users on delete cascade
);
-- A single legacy administrator is an unambiguous owner. Otherwise bootstrap explicitly.
insert into recall.super_admin(user_id)
select user_id from recall.admins where (select count(*) from recall.admins)=1
on conflict do nothing;
create table if not exists recall.exams(id uuid primary key default gen_random_uuid(),name text not null unique check(trim(name)<>''));
create table if not exists recall.exam_subjects(exam uuid references recall.exams on delete cascade,
 subject uuid references recall.subjects on delete cascade,primary key(exam,subject));
create table if not exists recall.exam_admins(user_id uuid references auth.users on delete cascade,
 exam uuid references recall.exams on delete cascade,primary key(user_id,exam));
create table if not exists recall.exam_accounts(user_id uuid primary key references auth.users on delete cascade,
 enrolled uuid references recall.exams, requested uuid references recall.exams, active_admin_exam uuid references recall.exams);
alter table recall.exam_accounts add column if not exists suspended boolean not null default false;
create table if not exists recall.learner_exams(user_id uuid references auth.users on delete cascade,
 exam uuid references recall.exams on delete cascade,primary key(user_id,exam));
insert into recall.learner_exams select user_id,enrolled from recall.exam_accounts where enrolled is not null on conflict do nothing;
create or replace function recall.is_suspended() returns boolean language sql stable set search_path='' as $$
 select exists(select from recall.exam_accounts where user_id=auth.uid() and suspended)
$$;
alter table recall.questions add column if not exists exam uuid references recall.exams;
create or replace function recall.is_owner() returns boolean language sql stable set search_path='' as $$
 select exists(select from recall.super_admin where user_id=auth.uid())
$$;
create or replace function recall.is_exam_admin() returns boolean language sql stable set search_path='' as $$
 select not recall.is_suspended() and exists(select from recall.exam_admins where user_id=auth.uid())
$$;
create or replace function recall.current_exam() returns uuid language sql stable set search_path='' as $$
 select case when recall.is_suspended() then null when recall.is_exam_admin() then
 (select e.exam from recall.exam_admins e left join recall.exam_accounts a using(user_id)
 where e.user_id=auth.uid() order by (e.exam=a.active_admin_exam) desc nulls last,e.exam limit 1)
 else (select e.exam from recall.learner_exams e left join recall.exam_accounts a using(user_id)
 where e.user_id=auth.uid() order by (e.exam=a.enrolled) desc nulls last,e.exam limit 1) end
$$;
create table if not exists recall.figures(key text primary key,mime text not null,bytes bytea not null);
alter table recall.questions add column if not exists figure jsonb, add column if not exists solution_figure jsonb;
alter table recall.attempts add column if not exists seconds integer;
create or replace function recall.store_figure(input jsonb,previous jsonb default null) returns jsonb language plpgsql set search_path='' as $$
declare raw bytea; digest text; mime text:=input->>'mime'; caption text:=trim(coalesce(input->>'caption',''));
begin
 if input is null or input='null'::jsonb then return null; end if;
 if length(caption)>400 then raise exception 'Limit figure captions to 400 characters'; end if;
 if input->>'data' is null then
  if previous is null or input->>'key' is distinct from previous->>'key' then raise exception 'Upload the figure file'; end if;
  digest:=previous->>'key';
 else
  if length(input->>'data')>1398104 then raise exception 'Figures must be at most 1 MiB'; end if;
  raw:=decode(input->>'data','base64');
  if octet_length(raw) not between 12 and 1048576 or not coalesce(
   (mime='image/png' and substr(raw,1,8)=decode('89504e470d0a1a0a','hex')) or
   (mime='image/jpeg' and substr(raw,1,3)=decode('ffd8ff','hex')) or
   (mime='image/webp' and substr(raw,1,4)=convert_to('RIFF','UTF8') and substr(raw,9,4)=convert_to('WEBP','UTF8')),false)
   then raise exception 'Choose a PNG, JPEG or WebP figure up to 1 MiB'; end if;
  digest:=encode(sha256(raw),'hex');
  insert into recall.figures values(digest,mime,raw) on conflict(key) do nothing;
 end if;
 return jsonb_build_object('key',digest,'caption',caption);
end $$;

create or replace view recall.visible_subjects as
 select s.* from recall.subjects s where (select recall.is_owner()) or exists
 (select from recall.exam_subjects m where m.exam=(select recall.current_exam()) and m.subject=s.id);
create or replace view recall.visible_chapters as
 select c.* from recall.chapters c join recall.visible_subjects s on s.id=c.subject;
create or replace view recall.visible_decks as
 select d.* from recall.decks d join recall.visible_chapters c on c.id=d.chapter;
create or replace view recall.visible_questions as
 select q.* from recall.questions q join recall.visible_chapters c on c.id=q.chapter
 where q.exam is null or q.exam=(select recall.current_exam()) or (select recall.is_owner());
-- The same prompt may be authored independently for different exams.
drop index if exists recall.recall_unique_question;
drop index if exists recall.recall_chapter_question;
-- Retain legacy question IDs (including identical prompts), so attempts, flags and quizzes survive.
drop index if exists recall.recall_question_shared_deck;
drop index if exists recall.recall_question_shared_chapter;
drop index if exists recall.recall_question_exam_deck;
drop index if exists recall.recall_question_exam_chapter;
update recall.questions set deck=null where deck is not null;
create index if not exists recall_chapter_prompt on recall.questions(chapter,md5(prompt));
create or replace function public.recall_access() returns boolean language sql stable security definer set search_path='' as $$
 select recall.is_owner() or recall.is_exam_admin() or (recall.current_exam() is not null and exists(select from recall.approved_users where user_id=auth.uid()))
$$;
create or replace function recall.require_access() returns void language plpgsql stable set search_path='' as $$
begin
 if not public.recall_access() then raise exception 'Administrator approval required' using errcode='42501'; end if;
end $$;
create index if not exists recall_question_chapter on recall.questions(chapter,id);
create index if not exists recall_question_deck on recall.questions(deck,id);
create index if not exists recall_user_schedule on recall.progress(user_id,stage,due,question);
create index if not exists recall_user_due on recall.progress(user_id,due,question);
create or replace function public.recall_dashboard() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform recall.require_access();
 return jsonb_build_object('chapterQuestions',true,'admin',(recall.is_owner() or recall.is_exam_admin()),
 'subjects',coalesce((select jsonb_agg(s order by name) from recall.visible_subjects s),'[]'),
 'chapters',coalesce((select jsonb_agg(c order by name) from recall.visible_chapters c),'[]'),
 'legacyDecks',coalesce((select jsonb_object_agg(id,chapter) from recall.visible_decks),'{}'),
 'groups',coalesce((select jsonb_agg(g) from (
 select c.subject,q.chapter,count(*) total,count(p.question) seen,count(*) filter(where p.stage=0) missed,
 count(*) filter(where p.stage>=3) learned,count(*) filter(where p.due is null or p.due<=now()) ready
 from recall.visible_questions q join recall.visible_chapters c on c.id=q.chapter
 left join recall.progress p on p.question=q.id and p.user_id=auth.uid() group by c.subject,q.chapter) g),'[]'));
end $$;
create or replace function public.recall_page(scope text,item uuid,page_offset int) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform recall.require_access();
 return coalesce((select jsonb_agg(r order by id) from (
 select q.id,q.prompt,q.deck,p.stage,p.due from recall.visible_questions q left join recall.progress p on p.question=q.id and p.user_id=auth.uid()
 where (scope='chapter' and q.chapter=item) or (scope='deck' and q.deck=item) order by q.id limit 40 offset greatest(0,page_offset)) r),'[]');
end $$;
create or replace function public.recall_next(scope text,item uuid,day_start timestamptz) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare slot int; preferred text; bucket text; candidate uuid; result jsonb;
begin
 perform recall.require_access();
 select (count(*) % 10)::int+1 into slot from recall.attempts where user_id=auth.uid() and at>=day_start;
 preferred:=(array['new','wrong','new','correct','new','wrong','new','new','wrong','new'])[slot];
 -- Usually the preferred bucket provides the card on the first lookup.
 for bucket in select unnest(array[preferred,'review','new']) loop
  if bucket='new' and scope='revision' then continue; end if;
  if bucket='new' then
   select q.id into candidate from recall.visible_questions q join recall.visible_chapters c on c.id=q.chapter
   where (scope='all' or (scope='subject' and c.subject=item) or (scope in ('chapter','revision') and q.chapter=item)
    or (scope='deck' and q.deck=item) or (scope='question' and q.id=item))
    and not exists(select from recall.progress p where p.user_id=auth.uid() and p.question=q.id)
   order by q.id limit 1;
  else
   select p.question into candidate from recall.progress p join recall.visible_questions q on q.id=p.question
   join recall.visible_chapters c on c.id=q.chapter
   where p.user_id=auth.uid() and p.due<=now() and
    (bucket='review' or (bucket='wrong' and p.stage=0) or (bucket='correct' and p.stage>0))
    and (scope='all' or (scope='subject' and c.subject=item) or (scope in ('chapter','revision') and q.chapter=item)
    or (scope='deck' and q.deck=item) or (scope='question' and q.id=item))
   order by p.due,p.question limit 1;
  end if;
  exit when candidate is not null;
 end loop;
 select jsonb_build_object('id',q.id,'prompt',q.prompt,'choices',q.choices,'figure',q.figure,'deck',q.deck,'chapter',q.chapter)
 into result from recall.visible_questions q where q.id=candidate;
 return result;
end $$;
create or replace function public.recall_card(qid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform recall.require_access();
 return (select jsonb_build_object('id',id,'prompt',prompt,'choices',choices,'figure',figure) from recall.visible_questions where id=qid);
end $$;
create or replace function public.recall_answer(qid uuid,picked text,attempt uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); q recall.questions; p recall.progress; prior recall.attempts; s int; next_due timestamptz;
begin
 perform recall.require_access();
 if not exists(select from recall.visible_questions where id=qid) then raise exception 'Question unavailable'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 select * into strict q from recall.questions where id=qid for share;
 if not q.choices ? picked then raise exception 'Unknown option'; end if;
 select * into prior from recall.attempts where user_id=u and token=attempt;
 if found then
  if prior.question<>qid or prior.choice<>picked then raise exception 'Attempt mismatch'; end if;
 else
  select * into p from recall.progress where user_id=u and question=qid;
  if p.due>now() then raise exception 'Already reviewed on another device. End this session and restart practice.'; end if;
  s:=case when picked=q.answer then least(coalesce(p.stage,0)+1,6) else 0 end;
  next_due:=now()+case when s=0 then interval '10 minutes' else make_interval(days=>(array[1,3,7,14,30,60])[s]) end;
  insert into recall.progress(user_id,question,stage,due) values(u,qid,s,next_due)
   on conflict(user_id,question) do update set stage=excluded.stage,due=excluded.due;
  insert into recall.attempts(user_id,token,question,choice,correct) values(u,attempt,qid,picked,q.answer=picked);
 end if;
 return jsonb_build_object('answer',q.answer,'explanation',q.explanation,'solution_figure',q.solution_figure);
end $$;
drop function if exists public.recall_reset(uuid);
create or replace function public.recall_reset_chapter(cid uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 perform recall.require_access();
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,0));
 if not exists(select from recall.visible_questions where chapter=cid) or exists(select from recall.visible_questions q where chapter=cid
 and not exists(select from recall.progress p where p.user_id=auth.uid() and p.question=q.id)) then raise exception 'Attempt every question before resetting this chapter'; end if;
 delete from recall.progress p using recall.visible_questions q where p.question=q.id and q.chapter=cid and p.user_id=auth.uid();
end $$;
create or replace function public.recall_import(items jsonb) returns integer language plpgsql security definer set search_path='' as $$
declare owner boolean:=recall.is_owner(); current_id uuid:=recall.current_exam(); shared boolean; fig jsonb; solution jsonb; r jsonb; sid uuid; cid uuid; did uuid; opts jsonb; keyid text; a jsonb; oid text; added int:=0; countrow int; val text;
begin
if not owner and not recall.is_exam_admin() then raise exception 'Administrator access required'; end if;
if jsonb_typeof(items)<>'array' or jsonb_array_length(items)>1000 then raise exception 'Use up to 1000 rows per import'; end if;
for r in select value from jsonb_array_elements(items) loop
 if coalesce(trim(r->>'subject'),'')='' then raise exception 'Subject required'; end if;
 if owner then
 insert into recall.subjects(name) values(trim(r->>'subject')) on conflict(name) do update set name=excluded.name returning id into sid;
 else
  if (r->>'exam')::uuid is distinct from current_id then raise exception 'Active exam changed. Reload the page before adding questions'; end if;
  select id into sid from recall.visible_subjects where name=trim(r->>'subject');
  if sid is null then raise exception 'Choose a subject mapped to the selected exam'; end if;
  select exists(select from recall.exam_subjects where subject=sid and exam<>current_id) into shared;
  if shared and not exists(select from recall.chapters where subject=sid and name=trim(r->>'chapter')) then
   raise exception 'Ask the super admin to create the chapter for this shared subject'; end if;
 end if;
 if owner and r->>'exam' is not null and not exists(select from recall.exam_subjects where subject=sid and exam=(r->>'exam')::uuid) then
  raise exception 'Map this subject to the selected exam before importing questions'; end if;
 if coalesce(trim(r->>'chapter'),'')='' then continue; end if;
 insert into recall.chapters(subject,name) values(sid,trim(r->>'chapter')) on conflict(subject,name) do update set name=excluded.name returning id into cid;
 if coalesce(trim(r->>'prompt'),'')='' then continue; end if;
 a:=r->'options';
 if a is null or jsonb_typeof(a)<>'array' or jsonb_array_length(a) not between 2 and 4 then raise exception 'Provide two to four answers'; end if;
 if (select count(distinct lower(trim(value))) from jsonb_array_elements_text(a))<>jsonb_array_length(a) then raise exception 'Options must be distinct'; end if;
 opts:='{}';keyid:=null;
 for val in select value from jsonb_array_elements_text(a) loop
 if coalesce(trim(val),'')='' then raise exception 'Empty option'; end if;
 oid:=gen_random_uuid()::text; keyid:=coalesce(keyid,oid);opts:=opts||jsonb_build_object(oid,trim(val));
 end loop;
 fig:=recall.store_figure(r->'figure'); solution:=recall.store_figure(r->'solution_figure');
 -- The chapter upsert above serializes imports for this chapter. Keep same-prompt variants.
 if exists(select from recall.questions q where q.chapter=cid and md5(q.prompt)=md5(trim(r->>'prompt'))
  and q.prompt=trim(r->>'prompt') and q.exam is not distinct from (case when owner then (r->>'exam')::uuid else current_id end)
  and q.figure is not distinct from fig and q.solution_figure is not distinct from solution and q.explanation=coalesce(r->>'explanation','') and q.choices->>q.answer=opts->>keyid
  and (select array_agg(value order by value) from jsonb_each_text(q.choices))=
      (select array_agg(value order by value) from jsonb_each_text(opts))) then continue; end if;
 insert into recall.questions(exam,chapter,prompt,choices,answer,explanation,figure,solution_figure) values(case when owner then (r->>'exam')::uuid else current_id end,cid,trim(r->>'prompt'),opts,keyid,coalesce(r->>'explanation',''),fig,solution) on conflict do nothing;
 get diagnostics countrow=row_count; added:=added+countrow;
end loop;
return added;
end $$;
revoke all on function public.recall_dashboard(), public.recall_card(uuid), public.recall_answer(uuid,text,uuid), public.recall_import(jsonb) from public,anon;
grant execute on function public.recall_dashboard(), public.recall_card(uuid), public.recall_answer(uuid,text,uuid), public.recall_import(jsonb) to authenticated;
create table if not exists recall.marks (
  user_id uuid references auth.users on delete cascade,
  question uuid references recall.questions on delete cascade,
  kind text check(kind in ('saved','flagged')),
  primary key(user_id,question,kind)
);
create table if not exists recall.reports (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users on delete cascade,
  question uuid not null references recall.questions on delete cascade, note text not null,
  created timestamptz not null default now(), resolved timestamptz
);
create unique index if not exists recall_open_report on recall.reports(user_id,question) where resolved is null;
create index if not exists recall_attempt_history on recall.attempts(user_id,question,at desc);
alter table recall.questions add column if not exists revision int not null default 1;
create table if not exists recall.quizzes (
  user_id uuid primary key references auth.users on delete cascade, id uuid not null, deadline timestamptz not null,
  cards jsonb not null, picks jsonb not null default '{}', finished boolean not null default false
);
alter table recall.quizzes add column if not exists exam uuid references recall.exams;
alter table recall.quizzes add column if not exists started_at timestamptz;
alter table recall.quizzes add column if not exists finished_at timestamptz;
do $$ begin
 if exists(select from pg_constraint where conrelid='recall.quizzes'::regclass and contype='p' and cardinality(conkey)=1) then
  alter table recall.quizzes drop constraint quizzes_pkey, add primary key(user_id,id);
 end if;
end $$;
create index if not exists recall_runs_exam on recall.quizzes(user_id,exam,started_at desc);
alter table recall.progress add column if not exists cycle_start timestamptz;
-- Earlier resets have no timestamp. Only the latest recorded streak is certain.
update recall.progress p set cycle_start=coalesce((select min(at) from (
 select at from recall.attempts a where a.user_id=p.user_id and a.question=p.question
 order by at desc,token desc limit greatest(p.stage,1)) recent),now()) where cycle_start is null;
alter table recall.progress alter column cycle_start set default now();
create table if not exists recall.key_changes(question uuid not null,
 revision int,prior_choices jsonb not null,answer text not null,primary key(question,revision));
create table if not exists recall.notifications(id uuid primary key default gen_random_uuid(),
 user_id uuid references auth.users on delete cascade,question uuid references recall.questions on delete cascade,
 revision int not null,key_changed boolean not null,created timestamptz default now(),seen boolean default false,
 unique(user_id,question,revision));
create index if not exists recall_user_notifications on recall.notifications(user_id,created desc);
create or replace function recall.after_correction() returns trigger language plpgsql set search_path='' as $$
begin
 if (old.prompt,old.choices,old.answer,old.explanation,old.figure,old.solution_figure) is not distinct from
    (new.prompt,new.choices,new.answer,new.explanation,new.figure,new.solution_figure) then return new; end if;
 insert into recall.notifications(user_id,question,revision,key_changed)
 select user_id,new.id,new.revision,new.answer<>old.answer from recall.marks where question=new.id and kind='flagged'
 on conflict do nothing;
 delete from recall.marks where question=new.id and kind='flagged';
 if old.answer=new.answer then return new; end if;
 insert into recall.key_changes values(new.id,new.revision,old.choices,new.answer);
 with changed as (
  update recall.attempts set correct=(choice=new.answer) where question=new.id and correct<>(choice=new.answer)
  returning user_id,at
 ), affected as (
  select distinct p.user_id,p.cycle_start from changed a join recall.progress p on p.user_id=a.user_id
   and p.question=new.id and a.at>=p.cycle_start
 ), ordered as (
  select a.user_id,a.at,sum((a.choice<>new.answer)::int) over(partition by a.user_id order by a.at desc,a.token desc) misses
  from recall.attempts a join affected f on f.user_id=a.user_id and a.at>=f.cycle_start where a.question=new.id
 ), scores as (
  select user_id,least(6,count(*) filter(where misses=0))::int stage,max(at) last_at from ordered group by user_id
 )
 update recall.progress p set stage=s.stage,due=s.last_at+case when s.stage=0 then interval '10 minutes'
 else make_interval(days=>(array[1,3,7,14,30,60])[s.stage]) end from scores s where p.user_id=s.user_id and p.question=new.id;
 return new;
end $$;
drop trigger if exists recall_corrected on recall.questions;
create trigger recall_corrected after update of prompt,choices,answer,explanation,figure,solution_figure on recall.questions
 for each row execute function recall.after_correction();
create or replace function recall.graded_cards(cards jsonb) returns jsonb language sql stable set search_path='' as $$
 select coalesce(jsonb_agg(case when k.answer is null then c else c||jsonb_build_object('answer',k.answer,'regraded',true) end order by pos),'[]')
 from jsonb_array_elements(cards) with ordinality x(c,pos) left join lateral
 (select answer from recall.key_changes where question=(c->>'id')::uuid and revision>coalesce((c->>'revision')::int,0)
 and prior_choices=c->'choices' order by revision desc limit 1) k on true
$$;
create or replace function public.recall_notifications(mark_read boolean default false) returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 perform recall.require_access();
 select coalesce(jsonb_agg(r order by created desc),'[]') into result from (
 select n.id,q.prompt,q.choices->>q.answer answer,q.explanation,n.key_changed,n.created,n.seen
 from recall.notifications n join recall.visible_questions q on q.id=n.question where n.user_id=auth.uid()
 order by n.seen,n.created desc limit 50)r;
 if mark_read then update recall.notifications set seen=true where user_id=auth.uid()
 and id in(select (value->>'id')::uuid from jsonb_array_elements(result)); end if;
 return result;
end $$;

create or replace function public.recall_tools() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare admin boolean:=recall.is_owner();
begin
 perform recall.require_access();
 return jsonb_build_object('unread',(select count(*) from recall.notifications n join recall.visible_questions q on q.id=n.question where n.user_id=auth.uid() and not n.seen),'marks',coalesce((select jsonb_agg(jsonb_build_object('id',m.question,'kind',m.kind,'prompt',q.prompt,'chapter',q.chapter,'due',p.due,'stage',p.stage))
 from recall.marks m join recall.visible_questions q on q.id=m.question left join recall.progress p on p.question=q.id and p.user_id=m.user_id where m.user_id=auth.uid()),'[]'),
 'reports',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'qid',r.question,'note',r.note,'prompt',q.prompt) order by r.created)
 from recall.reports r join recall.visible_questions q on q.id=r.question where admin and r.resolved is null),'[]'),
 'flags',coalesce((select jsonb_agg(f) from (select q.id,q.prompt,count(*) flags from recall.visible_questions q join recall.marks m on m.question=q.id
 where admin and m.kind='flagged' group by q.id,q.prompt order by count(*) desc,q.id) f),'[]'),
 'pending',coalesce((select jsonb_agg(jsonb_build_object('id',u.id,'email',u.email) order by u.created_at) from auth.users u
 where admin and not exists(select from recall.admins where user_id=u.id) and not exists(select from recall.approved_users where user_id=u.id)),'[]'));
end $$;
create or replace function public.recall_mark(qid uuid,kind text,enabled boolean) returns void language plpgsql security definer set search_path='' as $$
begin
perform recall.require_access();
 if not exists(select from recall.visible_questions where id=qid) then raise exception 'Question unavailable'; end if;
if enabled then insert into recall.marks values(auth.uid(),qid,kind) on conflict do nothing;
else delete from recall.marks m where m.user_id=auth.uid() and m.question=qid and m.kind=$2; end if;
end $$;
create or replace function public.recall_report(qid uuid,note text) returns void language plpgsql security definer set search_path='' as $$
begin
perform recall.require_access();
 if not exists(select from recall.visible_questions where id=qid) then raise exception 'Question unavailable'; end if;
if coalesce(length(trim(note)),0) not between 1 and 1000 then raise exception 'Describe the issue in 1–1000 characters'; end if;
insert into recall.reports(user_id,question,note) values(auth.uid(),qid,trim(note))
on conflict(user_id,question) where resolved is null do update set note=excluded.note;
end $$;
create or replace function public.recall_reference(qid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
perform recall.require_access();
 if not exists(select from recall.visible_questions where id=qid) then raise exception 'Question unavailable'; end if;
if not exists(select from recall.marks where user_id=auth.uid() and question=qid)
and not recall.is_owner() then raise exception 'Save or flag this question first'; end if;
return (select to_jsonb(q) from recall.questions q where id=qid);
end $$;
create or replace function public.recall_resolve(rid uuid, changes jsonb) returns void language plpgsql security definer set search_path='' as $$
declare r recall.reports; q recall.questions; opts jsonb;
begin
if not recall.is_owner() then raise exception 'Administrator access required';end if;
select * into strict r from recall.reports where id=rid for update;
if r.resolved is not null then return;end if;
if changes is not null then
 select * into strict q from recall.questions where id=r.question for update;
 if (changes->>'revision')::int is distinct from q.revision then raise exception 'Question changed. Reopen the report.';end if;
 opts:=changes->'choices';
 if jsonb_typeof(opts) is distinct from 'object' or coalesce(trim(changes->>'prompt'),'')='' or not coalesce(opts ? (changes->>'answer'),false) then raise exception 'Invalid question or key'; end if;
 if (select array_agg(k order by k) from jsonb_object_keys(opts) k) is distinct from (select array_agg(k order by k) from jsonb_object_keys(q.choices) k)
 or exists(select from jsonb_each_text(opts) where coalesce(trim(value),'')='')
 or (select count(distinct lower(trim(value)))<>count(*) from jsonb_each_text(opts)) then raise exception 'Supply distinct choices for every option';end if;
 update recall.questions set prompt=trim(changes->>'prompt'),choices=opts,answer=changes->>'answer',explanation=coalesce(changes->>'explanation',''),figure=case when changes?'figure' then recall.store_figure(changes->'figure',q.figure) else q.figure end,
 solution_figure=case when changes?'solution_figure' then recall.store_figure(changes->'solution_figure',q.solution_figure) else q.solution_figure end,
 revision=revision+1 where id=q.id;
end if;
update recall.reports set resolved=now() where id=rid;
end $$;
create or replace function public.recall_quiz(op text, run_id uuid default null, subjects uuid[] default null, quantity int default null, minutes int default null, qid text default null, picked text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); quiz recall.quizzes; bank jsonb; card jsonb; t timestamptz;
begin
perform recall.require_access();
perform pg_advisory_xact_lock(hashtextextended(u::text,0));t:=clock_timestamp();
select * into quiz from recall.quizzes where user_id=u and (exam is not distinct from recall.current_exam() or started_at is null)
 order by started_at desc nulls last limit 1;
if not recall.is_owner() and exists(select from jsonb_array_elements(quiz.cards) cardrow where not exists
 (select from recall.visible_questions v where v.id=(cardrow->>'id')::uuid)) then quiz:=null; end if;
if op='start' and quiz.id is distinct from run_id then
 if quiz.id is not null and quiz.deadline>t and not quiz.finished then raise exception 'Resume the current quiz first';end if;
 if run_id is null or coalesce(quantity,0) not between 1 and 100 or coalesce(minutes,0) not between 1 and 180 or coalesce(cardinality(subjects),0)=0 then raise exception 'Choose subjects, 1–100 questions and 1–180 minutes';end if;
 select jsonb_agg(to_jsonb(z)-'position'-'subject' order by random()) into bank from (
 select q.id,q.prompt,q.choices,q.answer,q.revision,q.explanation,q.figure,q.solution_figure,c.name chapter_name,c.subject,row_number() over(partition by c.subject order by random()) position
 from recall.visible_questions q join recall.visible_chapters c on c.id=q.chapter where c.subject=any(subjects)
 order by position,random() limit quantity) z;
 if coalesce(jsonb_array_length(bank),0)<>quantity then raise exception 'Too few questions in the selected subjects';end if;
 insert into recall.quizzes(user_id,id,deadline,cards,picks,finished,started_at,exam)
 values(u,run_id,t+make_interval(mins=>minutes),bank,'{}',false,t,recall.current_exam()) returning * into quiz;
elsif op not in ('state','start','pick','finish') then raise exception 'Unknown quiz action';
end if;
if quiz.id is null then return null;end if;
if op in ('pick','finish') and quiz.id is distinct from run_id then raise exception 'Quiz has changed. Reload.';end if;
if op='pick' and quiz.deadline>t and not quiz.finished then
 select value into strict card from jsonb_array_elements(quiz.cards) where value->>'id'=qid;
 if not coalesce((card->'choices') ? picked,false) then raise exception 'Invalid answer';end if;
 quiz.picks:=quiz.picks||jsonb_build_object(qid,picked);
 update recall.quizzes set picks=quiz.picks where user_id=u and id=quiz.id;
end if;
if op='finish' or quiz.deadline<=t then
 if not quiz.finished then update recall.quizzes set finished=true,finished_at=least(t,deadline) where user_id=u and id=quiz.id;end if;quiz.finished:=true;
end if;
if quiz.finished then quiz.cards:=recall.graded_cards(quiz.cards);end if;
return jsonb_build_object('id',quiz.id,'deadline',quiz.deadline,'now',t,'finished',quiz.finished,'picks',quiz.picks,'cards',
 (select jsonb_agg(case when quiz.finished then value else value-'answer'-'explanation'-'solution_figure' end order by ord) from jsonb_array_elements(quiz.cards) with ordinality a(value,ord)));
end $$;
revoke all on function public.recall_tools(),public.recall_mark(uuid,text,boolean),public.recall_report(uuid,text),public.recall_reference(uuid),public.recall_resolve(uuid,jsonb),public.recall_quiz(text,uuid,uuid[],int,int,text,text) from public,anon;
grant execute on function public.recall_tools(),public.recall_mark(uuid,text,boolean),public.recall_report(uuid,text),public.recall_reference(uuid),public.recall_resolve(uuid,jsonb),public.recall_quiz(text,uuid,uuid[],int,int,text,text) to authenticated;

create or replace function recall.merge_node(kind text,src uuid,dest uuid) returns void language plpgsql set search_path='' as $$
declare child record; matched uuid;
begin
 if src=dest or dest is null then raise exception 'Choose a different destination'; end if;
 if kind='subject' then
  if (select array_agg(exam order by exam) from recall.exam_subjects where subject=src) is distinct from
     (select array_agg(exam order by exam) from recall.exam_subjects where subject=dest) then
   raise exception 'Align exam mappings before merging these subjects'; end if;
  perform id from recall.subjects where id=dest; if not found then raise exception 'Destination missing'; end if;
  for child in select * from recall.chapters where subject=src loop
   select id into matched from recall.chapters where subject=dest and name=child.name;
   if matched is null then update recall.chapters set subject=dest where id=child.id;
   else perform recall.merge_node('chapter',child.id,matched); end if;
  end loop;
  delete from recall.subjects where id=src;
 elsif kind='chapter' then
  perform id from recall.chapters where id=dest; if not found then raise exception 'Destination missing'; end if;
  for child in select * from recall.decks where chapter=src loop
   select id into matched from recall.decks where chapter=dest and name=child.name;
   if matched is null then update recall.decks set chapter=dest where id=child.id;
   else perform recall.merge_node('deck',child.id,matched); end if;
  end loop;
  update recall.questions set chapter=dest where chapter=src;
  delete from recall.chapters where id=src;
 elsif kind='deck' then
  select chapter into strict matched from recall.decks where id=dest;
  update recall.questions set deck=dest,chapter=matched where deck=src;
  delete from recall.decks where id=src;
 end if;
end $$;
create or replace function public.recall_manage(op text,kind text,src uuid,dest uuid default null,label text default null,changes jsonb default null)
returns void language plpgsql security definer set search_path='' as $$
#variable_conflict use_column
declare dest_check uuid; relation_name text; ids uuid[]; q recall.questions; opts jsonb;
begin
 if not recall.is_owner() then raise exception 'Administrator access required'; end if;
 if op='approve' then
  insert into recall.approved_users values(src) on conflict do nothing; return;
 end if;
 relation_name:=case kind when 'subject' then 'subjects' when 'chapter' then 'chapters' when 'question' then 'questions' end;
 if relation_name is null then raise exception 'Unknown item type'; end if;
 lock table recall.subjects,recall.chapters,recall.decks,recall.questions in share row exclusive mode;
 execute format('select id from recall.%I where id=$1',relation_name) into strict dest_check using src;
 if op='rename' and kind<>'question' and nullif(trim(label),'') is not null then
  execute format('update recall.%I set name=$1 where id=$2',relation_name) using trim(label),src;
 elsif op='merge' and kind<>'question' then
  perform recall.merge_node(kind,src,dest);
 elsif op='edit' and kind='question' then
  select * into strict q from recall.questions where id=src;
  if (changes->>'revision')::int is distinct from q.revision then raise exception 'Question changed. Reopen it before editing.'; end if;
  opts:=changes->'choices';
  if jsonb_typeof(opts) is distinct from 'object' or coalesce(trim(changes->>'prompt'),'')='' or not coalesce(opts ? (changes->>'answer'),false)
   or (select array_agg(k order by k) from jsonb_object_keys(opts) k) is distinct from (select array_agg(k order by k) from jsonb_object_keys(q.choices) k)
   or exists(select from jsonb_each_text(opts) where coalesce(trim(value),'')='')
   or (select count(distinct lower(trim(value)))<>count(*) from jsonb_each_text(opts)) then raise exception 'Supply a prompt, distinct choices and a valid correct option'; end if;
  update recall.questions set prompt=trim(changes->>'prompt'),choices=opts,answer=changes->>'answer',explanation=coalesce(changes->>'explanation',''),figure=case when changes?'figure' then recall.store_figure(changes->'figure',q.figure) else q.figure end,
 solution_figure=case when changes?'solution_figure' then recall.store_figure(changes->'solution_figure',q.solution_figure) else q.solution_figure end,revision=revision+1 where id=src;
  delete from recall.marks where kind='flagged' and question=src;
 elsif op='delete' then
  select array_agg(b.id) into ids from recall.questions b join recall.chapters c on c.id=b.chapter where case kind
   when 'subject' then c.subject=src when 'chapter' then b.chapter=src when 'deck' then b.deck=src else b.id=src end;
  delete from recall.progress where question=any(ids);
  delete from recall.attempts where question=any(ids);
  delete from recall.questions where id=any(ids);
  if kind in ('chapter','subject') then delete from recall.decks where chapter in
   (select id from recall.chapters where case when kind='chapter' then id=src else subject=src end); end if;
  if kind='subject' then delete from recall.chapters where subject=src; end if;
  if kind<>'question' then execute format('delete from recall.%I where id=$1',relation_name) using src; end if;
 else raise exception 'Invalid operation'; end if;
exception when unique_violation then raise exception 'Duplicate name or question prompt in the destination. Resolve the conflict and retry. No changes were made.';
end $$;
revoke all on function public.recall_access(),public.recall_manage(text,text,uuid,uuid,text,jsonb),public.recall_page(text,uuid,int),public.recall_next(text,uuid,timestamptz),public.recall_reset_chapter(uuid) from public,anon;
grant execute on function public.recall_access(),public.recall_manage(text,text,uuid,uuid,text,jsonb),public.recall_page(text,uuid,int),public.recall_next(text,uuid,timestamptz),public.recall_reset_chapter(uuid) to authenticated;

create or replace function public.recall_exam_state() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare owner boolean:=recall.is_owner(); administrator boolean:=recall.is_exam_admin();
begin
 if auth.uid() is null then raise exception 'Sign in first'; end if;
 return jsonb_build_object('role',case when owner then 'super' when administrator then 'admin' else 'user' end,
 'suspended',recall.is_suspended(),'active',recall.current_exam(),'requested',(select requested from recall.exam_accounts where user_id=auth.uid()),
 'exams',coalesce((select jsonb_agg(e order by name) from recall.exams e),'[]'),
 'assigned',case when administrator then coalesce((select jsonb_agg(exam) from recall.exam_admins where user_id=auth.uid()),'[]')
 else coalesce((select jsonb_agg(exam) from recall.learner_exams where user_id=auth.uid()),'[]') end,
 'links',case when owner then coalesce((select jsonb_agg(m) from recall.exam_subjects m),'[]') else '[]'::jsonb end,
 'accounts',case when owner then coalesce((select jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'enrolled',a.enrolled,'suspended',coalesce(a.suspended,false),
 'approved',exists(select from recall.approved_users where user_id=u.id) and
 (exists(select from recall.learner_exams where user_id=u.id) or exists(select from recall.exam_admins where user_id=u.id)),
 'learnerExams',coalesce((select jsonb_agg(exam) from recall.learner_exams where user_id=u.id),'[]'),
 'requested',a.requested,'adminExams',coalesce((select jsonb_agg(exam) from recall.exam_admins where user_id=u.id),'[]')) order by u.email)
 from auth.users u left join recall.exam_accounts a on a.user_id=u.id where u.id<>auth.uid()),'[]') else '[]'::jsonb end);
end $$;
create or replace function public.recall_exam_update(op text,eid uuid default null,target uuid default null,ids uuid[] default '{}',label text default null)
returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
 if u is null then raise exception 'Sign in first'; end if;
 if recall.is_suspended() then raise exception 'Account suspended'; end if;
 if op='request' then
  if eid is null then raise exception 'Select an exam'; end if;
  insert into recall.exam_accounts(user_id,requested) values(u,eid) on conflict(user_id) do update set requested=excluded.requested;
 elsif op='switch' then
  perform id from auth.users where id=u for update;
  if recall.is_exam_admin() and exists(select from recall.exam_admins where user_id=u and exam=eid) then
   insert into recall.exam_accounts(user_id,active_admin_exam) values(u,eid) on conflict(user_id) do update set active_admin_exam=excluded.active_admin_exam;
  elsif public.recall_access() and exists(select from recall.learner_exams where user_id=u and exam=eid) then
   update recall.exam_accounts set enrolled=eid where user_id=u;
  else raise exception 'Exam is outside your assignment'; end if;
 else
  if not recall.is_owner() then raise exception 'Super admin required'; end if;
  if op='create' then
   insert into recall.exams(name) values(trim(label));
  elsif op in ('link','unlink') then
   perform id from recall.exams where id=eid for update;
   if not found then raise exception 'Unknown exam'; end if;
   if op='link' then insert into recall.exam_subjects values(eid,target) on conflict do nothing;
   else delete from recall.exam_subjects where exam=eid and subject=target; end if;
  elsif op in ('suspend','restore') then
   if target=u then raise exception 'Super admin has global access'; end if;
   perform id from auth.users where id=target for update;
   insert into recall.exam_accounts(user_id,suspended) values(target,op='suspend') on conflict(user_id) do update set suspended=excluded.suspended;
  elsif op='subjects' then
   perform id from recall.exams where id=eid for update;
   if not found then raise exception 'Unknown exam'; end if;
   delete from recall.exam_subjects where exam=eid;
   insert into recall.exam_subjects select eid,s from (select distinct unnest(ids) s) t;
  elsif op in ('access','learners') then
   if target=u then raise exception 'Super admin has global access'; end if;
   perform id from auth.users where id=target for update;
   if not found then raise exception 'Unknown account'; end if;
   if eid is not null and coalesce(cardinality(ids),0)>0 then raise exception 'Choose learner or exam admin access'; end if;
   delete from recall.exam_admins where user_id=target;
   delete from recall.learner_exams where user_id=target;
   if op='learners' then
    if coalesce(cardinality(ids),0)=0 then raise exception 'Select an exam'; end if;
    insert into recall.learner_exams select target,e from (select distinct unnest(ids) e) t;
    select exam into eid from recall.learner_exams where user_id=target order by (exam=(select enrolled from recall.exam_accounts where user_id=target)) desc nulls last,exam limit 1;
   elsif eid is not null then insert into recall.learner_exams values(target,eid);
   else insert into recall.exam_admins select target,e from (select distinct unnest(ids) e) t; end if;
   insert into recall.exam_accounts(user_id,enrolled) values(target,eid) on conflict(user_id) do update
    set enrolled=excluded.enrolled,requested=null,active_admin_exam=null;
   if eid is not null or coalesce(cardinality(ids),0)>0 then insert into recall.approved_users values(target) on conflict do nothing;
   else delete from recall.approved_users where user_id=target; end if;
  else raise exception 'Unknown exam action'; end if;
 end if;
end $$;
revoke all on function public.recall_exam_state(),public.recall_exam_update(text,uuid,uuid,uuid[],text) from public,anon;
grant execute on function public.recall_exam_state(),public.recall_exam_update(text,uuid,uuid,uuid[],text) to authenticated;

create or replace function public.recall_catalogue(op text,kind text,sources uuid[],dest uuid,topic_name text default null)
returns void language plpgsql security definer set search_path='' as $$
declare source_id uuid; destination_subject uuid; topic uuid; tbl text; found_count int;
begin
 if not recall.is_owner() then raise exception 'Super admin required'; end if;
 lock table recall.subjects,recall.chapters,recall.decks,recall.questions in share row exclusive mode;
 tbl:=case kind when 'subject' then 'subjects' when 'chapter' then 'chapters' end;
 if tbl is null or coalesce(cardinality(sources),0)=0 then raise exception 'Select catalogue items'; end if;
 execute format('select count(*) from recall.%I where id=any($1)',tbl) into found_count using sources;
 if found_count<>cardinality(sources) then raise exception 'Selection has changed. Refresh the catalogue.'; end if;
 if op='merge' then
  execute format('select count(*) from recall.%I where id=$1',tbl) into found_count using dest;
  if found_count<>1 then raise exception 'Choose a destination'; end if;
  foreach source_id in array sources loop
   if source_id<>dest then perform recall.merge_node(kind,source_id,dest); end if;
  end loop;
 elsif op='move' and kind='chapter' then
  select id into strict destination_subject from recall.subjects where id=dest;
  update recall.chapters set subject=dest where id=any(sources);
 else raise exception 'Invalid catalogue action'; end if;
 if kind in ('chapter','deck') then
  if exists(select from recall.questions q join recall.chapters c on c.id=q.chapter where q.exam is not null
   and (case when op='merge' then (kind='deck' and q.deck=dest) or (kind='chapter' and q.chapter=dest)
        else (kind='deck' and q.deck=any(sources)) or (kind='chapter' and q.chapter=any(sources)) end)
   and not exists(select from recall.exam_subjects m where m.subject=c.subject and m.exam=q.exam)) then
   raise exception 'Map the destination subject to the exams used by these questions first'; end if;
 end if;
exception when unique_violation then raise exception 'A name or question already exists in the destination. The entire change was rolled back.';
end $$;
revoke all on function public.recall_catalogue(text,text,uuid[],uuid,text) from public,anon;
grant execute on function public.recall_catalogue(text,text,uuid[],uuid,text) to authenticated;

create or replace function public.recall_export_questions(after_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not recall.is_owner() then raise exception 'Super admin required'; end if;
 return coalesce((select jsonb_agg(to_jsonb(rows) order by id) from (
  select q.id,s.name subject,c.name chapter,q.prompt,q.explanation,q.figure,q.solution_figure,e.name exam,
    jsonb_build_array(q.choices->>q.answer) || coalesce((select jsonb_agg(value order by key)
     from jsonb_each_text(q.choices) where key<>q.answer),'[]'::jsonb) options
  from recall.questions q join recall.chapters c on c.id=q.chapter join recall.subjects s on s.id=c.subject
  left join recall.exams e on e.id=q.exam where after_id is null or q.id>after_id order by q.id limit 500
 ) rows),'[]'::jsonb);
end $$;
revoke all on function public.recall_export_questions(uuid) from public,anon;
grant execute on function public.recall_export_questions(uuid) to authenticated;
create or replace function public.recall_quiz_history(page_offset int default 0) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform recall.require_access();
 return coalesce((select jsonb_agg(to_jsonb(z) order by z.ended desc,z.id) from (
 select r.id,coalesce(e.name,case when r.started_at is null then 'Earlier quiz' else 'General practice' end) exam,
 coalesce(r.finished_at,r.deadline) ended,r.finished_at is null and r.started_at is null estimated,
 jsonb_array_length(r.cards) total,(select count(*) from jsonb_object_keys(r.picks)) answered,
 exists(select from jsonb_array_elements(g.cards)c where c->>'regraded'='true') regraded,
 (select count(*) from jsonb_array_elements(g.cards)c where r.picks->>(c->>'id')=c->>'answer') correct,
 (select jsonb_agg(t order by chapter) from (
 select coalesce(c->>'chapter_name','Earlier questions') chapter,count(*) total,
 count(*) filter(where r.picks->>(c->>'id')=c->>'answer') correct from jsonb_array_elements(g.cards)c group by 1)t) chapters
 from (select * from recall.quizzes where user_id=auth.uid() and (finished or deadline<=now()) and
 (exam is not distinct from recall.current_exam() or started_at is null) order by coalesce(finished_at,deadline) desc,id
 limit 20 offset greatest(page_offset,0))r left join recall.exams e on e.id=r.exam
 cross join lateral(select recall.graded_cards(r.cards) cards)g
 )z),'[]'::jsonb);
end $$;
create or replace function public.recall_learning_report(zone_name text default 'UTC') returns jsonb language plpgsql stable security definer set search_path='' as $$
declare today date:=(now() at time zone zone_name)::date;
begin
 perform recall.require_access();
 return (with recent as materialized(
 select a.question,a.correct,a.at,q.chapter,(a.at at time zone zone_name)::date as day,
 exists(select from recall.attempts prev where prev.user_id=a.user_id and prev.question=a.question and prev.at<a.at) reviewed
 from recall.attempts a join recall.visible_questions q on q.id=a.question where a.user_id=auth.uid()
 and a.at>=((today-29)::timestamp at time zone zone_name)
 ), chapters as (
 select chapter,count(*) filter(where reviewed) reviews,count(*) filter(where reviewed and correct) hits from recent group by chapter
 ), repeated as(select chapter,count(*) n from(select chapter,question from recent group by chapter,question having count(*) filter(where not correct)>=2)x group by chapter)
 select jsonb_build_object('days',coalesce((select jsonb_agg(t order by day) from(select day,count(*) attempts,count(*) filter(where correct) correct,
 count(*) filter(where reviewed) reviews,count(*) filter(where reviewed and correct) hits from recent group by day)t),'[]'),
 'chapters',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'due',coalesce(d.n,0),'repeat',coalesce(r.n,0),'reviews',coalesce(h.reviews,0),'hits',coalesce(h.hits,0)))
 from recall.visible_chapters c left join chapters h on h.chapter=c.id left join repeated r on r.chapter=c.id
 left join (select q.chapter,count(*) n from recall.progress p join recall.visible_questions q on q.id=p.question
 where p.user_id=auth.uid() and p.due<=now() group by q.chapter)d on d.chapter=c.id),'[]')));
end $$;
revoke all on function public.recall_notifications(boolean),public.recall_learning_report(text),public.recall_quiz_history(int) from public,anon;
grant execute on function public.recall_notifications(boolean),public.recall_learning_report(text),public.recall_quiz_history(int) to authenticated;

create or replace function public.recall_figure(asset text,qid uuid default null,run_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform recall.require_access();
 if not recall.is_owner() and not exists(
  select from recall.visible_questions q where q.id=qid and (q.figure->>'key'=asset or
   (q.solution_figure->>'key'=asset and (exists(select from recall.attempts where user_id=auth.uid() and question=qid)
    or exists(select from recall.marks where user_id=auth.uid() and question=qid)))))
 and not exists(select from recall.quizzes z cross join lateral jsonb_array_elements(z.cards)c
  where z.user_id=auth.uid() and z.id=run_id and (z.exam is not distinct from recall.current_exam() or z.started_at is null)
  and exists(select from recall.visible_questions v where v.id=qid) and c->>'id'=qid::text
  and (c->'figure'->>'key'=asset or ((z.finished or z.deadline<=now()) and c->'solution_figure'->>'key'=asset))) then
  raise exception 'Figure unavailable'; end if;
 return (select jsonb_build_object('mime',mime,'data',replace(encode(bytes,'base64'),chr(10),'')) from recall.figures where key=asset);
end $$;
create or replace function public.recall_timed_answer(qid uuid,picked text,attempt uuid,elapsed int) returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 result:=public.recall_answer(qid,picked,attempt);
 if elapsed between 3 and 600 then update recall.attempts set seconds=elapsed where user_id=auth.uid() and token=attempt and seconds is null;end if;
 return result;
end $$;
create or replace function public.recall_plan(minutes int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=auth.uid(); pace int; samples int; capacity int; cards jsonb;
begin
 perform recall.require_access();
 if minutes is null or minutes not between 5 and 60 then raise exception 'Choose 5 to 60 minutes';end if;
 select count(*),round(percentile_cont(0.5) within group(order by seconds))::int into samples,pace from
 (select a.seconds from recall.attempts a join recall.visible_questions q on q.id=a.question
 where a.user_id=u and seconds is not null order by at desc limit 40)t;
 pace:=case when samples<5 then 90 else greatest(25,least(600,pace+15)) end;
 capacity:=minutes*60/pace;
 with misses as (
 select question,count(*) n from recall.attempts where user_id=u and not correct and at>=now()-interval '30 days' group by question
 ), due as (
 select q.id,q.chapter,case when coalesce(m.n,0)>=2 then 'repeat' else 'review' end kind,
 row_number() over(order by (coalesce(m.n,0)>=2) desc,(p.stage=0) desc,p.due,q.id) rn
 from recall.progress p join recall.visible_questions q on q.id=p.question left join misses m on m.question=q.id
 where p.user_id=u and p.due<=now() order by rn limit capacity
 ), fresh as (
 select q.id,q.chapter,'new'::text kind,row_number() over(order by q.id) rn from recall.visible_questions q where not exists
 (select from recall.progress p where p.question=q.id and p.user_id=u) order by q.id limit capacity
 ), mixed as (
 select id,chapter,kind,rn+((rn-1)/4) position from due union all select id,chapter,kind,rn*5 position from fresh
 )
 select coalesce(jsonb_agg(to_jsonb(t)-'position' order by position),'[]') into cards from
 (select * from mixed order by position limit capacity)t;
 return jsonb_build_object('cards',cards,'minutes',minutes,'seconds',pace,'samples',samples,'exam',recall.current_exam());
end $$;
revoke all on function public.recall_figure(text,uuid,uuid),public.recall_timed_answer(uuid,text,uuid,int),public.recall_plan(int) from public,anon;
grant execute on function public.recall_figure(text,uuid,uuid),public.recall_timed_answer(uuid,text,uuid,int),public.recall_plan(int) to authenticated;

commit;
