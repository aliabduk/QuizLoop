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

alter table recall.questions add column if not exists revision int not null default 1;
alter table recall.progress add column if not exists cycle_start timestamptz;
-- An unassigned super administrator has a personal catalogue workspace.
create or replace function recall.exam_key() returns uuid language sql stable set search_path='' as $$
 select coalesce(recall.current_exam(),'00000000-0000-0000-0000-000000000000'::uuid)
$$;
alter table recall.questions add column if not exists concept text check(concept=btrim(concept) and length(concept) between 1 and 120),
 add column if not exists concept_key text generated always as (lower(concept)) stored;
alter table recall.chapters add column if not exists weightage numeric default 1 check(weightage between 0 and 100000);
create table if not exists recall.exam_dates(user_id uuid references auth.users on delete cascade,exam uuid,exam_date date not null,primary key(user_id,exam));
create table if not exists recall.learner_settings(user_id uuid primary key references auth.users on delete cascade, weekly_goal int not null default 4 check(weekly_goal between 3 and 7), remind_time time, remind_enabled boolean not null default false,push jsonb,zone text not null default 'UTC',auto_advance boolean not null default false,reminder_exam uuid);
create table if not exists recall.readiness_daily(user_id uuid references auth.users on delete cascade,exam uuid,day date,score numeric,primary key(user_id,exam,day));
alter table recall.progress add column if not exists exam_key uuid,add column if not exists strength numeric,add column if not exists lapses int not null default 0,
 add column if not exists last_wrong_at timestamptz,add column if not exists consecutive_correct int not null default 0,
 add column if not exists answered_at timestamptz,add column if not exists normal_due timestamptz,
 add column if not exists defeated_at timestamptz;
alter table recall.readiness_daily add column if not exists target int;
alter table recall.attempts add column if not exists exam_key uuid,add column if not exists celebration text,add column if not exists gap_days int;
create or replace function recall.legacy_exam(u uuid,qid uuid) returns uuid language sql stable set search_path='' as $$
 select coalesce(q.exam,(select a.enrolled from recall.exam_accounts a join recall.exam_subjects m on m.exam=a.enrolled where a.user_id=u and m.subject=c.subject),
 (select m.exam from recall.exam_subjects m join recall.learner_exams e using(exam) where e.user_id=u and m.subject=c.subject order by m.exam limit 1),
 (select m.exam from recall.exam_subjects m join recall.exam_admins a using(exam) left join recall.exam_accounts ac on ac.user_id=a.user_id where a.user_id=u and m.subject=c.subject order by (ac.active_admin_exam=m.exam) desc nulls last,m.exam limit 1),
 '00000000-0000-0000-0000-000000000000'::uuid) from recall.questions q join recall.chapters c on c.id=q.chapter where q.id=qid
$$;
update recall.attempts set exam_key=recall.legacy_exam(user_id,question) where exam_key is null;
update recall.progress p set exam_key=recall.legacy_exam(user_id,question),strength=stage,consecutive_correct=stage,normal_due=due,
 answered_at=coalesce((select max(at) from recall.attempts a where a.user_id=p.user_id and a.question=p.question),due-case when stage=0 then interval '10 minutes' else make_interval(days=>(array[1,3,7,14,30,60])[least(6,greatest(1,stage))]) end),
 last_wrong_at=(select max(at) from recall.attempts a where a.user_id=p.user_id and a.question=p.question and not correct),
 lapses=(select count(*) from recall.attempts a where a.user_id=p.user_id and a.question=p.question and not correct) where exam_key is null;
alter table recall.attempts alter column exam_key set not null,alter column exam_key set default recall.exam_key();
alter table recall.progress alter column exam_key set not null,alter column exam_key set default recall.exam_key(),alter column strength set default 0,alter column strength set not null;
do $$ begin
 if exists(select from pg_constraint where conrelid='recall.progress'::regclass and contype='p' and cardinality(conkey)=2) then
 alter table recall.progress drop constraint progress_pkey,add primary key(user_id,exam_key,question);end if;
end $$;
create index if not exists recall_clipped_due on recall.progress(user_id,exam_key,due) where due<>normal_due;
create index if not exists recall_exam_due on recall.progress(user_id,exam_key,due);
create index if not exists recall_exam_time on recall.attempts(user_id,exam_key,at desc) include(question,correct,seconds);
create index if not exists recall_exam_card_history on recall.attempts(user_id,exam_key,question,at desc) include(correct);
create or replace view recall.my_progress as select * from recall.progress where user_id=(select auth.uid()) and exam_key=(select recall.exam_key());
create or replace view recall.my_attempts as select * from recall.attempts where user_id=(select auth.uid()) and exam_key=(select recall.exam_key());
create or replace function recall.days_left() returns int language sql stable set search_path='' as $$
 select d.exam_date-(now() at time zone coalesce(s.zone,'UTC'))::date from recall.exam_dates d left join recall.learner_settings s using(user_id)
 where d.user_id=auth.uid() and d.exam=recall.exam_key()
$$;
create or replace function recall.interval_cap(d int) returns interval language sql immutable strict set search_path='' as $$
 select make_interval(days=>greatest(1,floor(case when d<=14 then d/3.0 else d*0.4 end)::int))
$$;
create or replace function recall.adjust_due(batch_size int) returns void language sql set search_path='' as $$
 with cutoff as (select now()+recall.interval_cap(recall.days_left()) cap),
 batch as (select p.question,p.due previous,p.normal_due normal,least(p.normal_due,c.cap) target from recall.my_progress p cross join cutoff c
 where p.normal_due is not null and (p.due>c.cap or (c.cap is null and p.due<>p.normal_due)) order by p.due desc limit batch_size)
 update recall.my_progress p set due=b.target from batch b where p.question=b.question and p.due=b.previous and p.normal_due=b.normal
$$;
create or replace function public.recall_set_exam_date(exam_date date) returns void language plpgsql security definer set search_path='' as $$
begin
 perform recall.require_access();
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,0));
 if exam_date is not null and exam_date not between current_date-1 and current_date+3650 then raise exception 'Choose a date within ten years';end if;
 if exam_date is null then delete from recall.exam_dates where user_id=auth.uid() and exam=recall.exam_key();
 else insert into recall.exam_dates values(auth.uid(),recall.exam_key(),exam_date) on conflict(user_id,exam) do update set exam_date=excluded.exam_date;end if;
 update recall.readiness_daily set target=null where user_id=auth.uid() and exam=recall.exam_key() and day=(now() at time zone coalesce((select zone from recall.learner_settings where user_id=auth.uid()),'UTC'))::date;
 perform recall.adjust_due(1000);
end $$;

alter table recall.questions add column if not exists shuffle_key text generated always as (md5(id::text)) stored;
create index if not exists recall_chapter_concept_order on recall.questions(chapter,concept_key,shuffle_key);
alter table recall.questions add column if not exists kind text check(kind in ('conceptual','mental','written'));
create or replace function recall.paperless_question(kind text,prompt text,choices jsonb) returns boolean language sql immutable set search_path='' as $$
 select case when kind is not null then kind in ('conceptual','mental') else
 prompt ~* '\m(which|what|why|define|definition|statement|property|principle|describes|meaning|purpose|known as|refers to|is called|is classified|is defined|is an example|is a measure)\M'
 and prompt !~* '(\m(compute|evaluate|estimate|find|calculate|calculating|determine|solve|derive|plot|sketch|draw|twice|half|double|triple|given)\M|[0-9=])'
 and not exists(select from jsonb_each_text(choices) v where v.value ~ '[0-9=]')
 end
$$;
alter table recall.questions add column if not exists paperless boolean generated always as (recall.paperless_question(kind,prompt,choices)) stored;
create index if not exists recall_paperless_chapter on recall.questions(chapter,shuffle_key) where paperless;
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
create or replace view recall.freshness as
 select p.*,q.chapter,q.concept_key, greatest(0,least(1,extract(epoch from p.due-now())/
 nullif(extract(epoch from p.due-p.answered_at),0))) fraction,
 (p.stage>=3 and p.consecutive_correct>=3) learned,
 (p.consecutive_correct<3 and bad.question is not null) stubborn
 from recall.my_progress p join recall.visible_questions q on q.id=p.question left join
 (select question from recall.my_attempts where at>=now()-interval '60 days' and not correct group by question having count(*)>=3) bad using(question);

-- One small tally per chapter and audience, maintained with question changes.
create table if not exists recall.chapter_sizes(chapter uuid not null,audience uuid not null,n bigint not null,primary key(chapter,audience));
lock table recall.questions in share row exclusive mode;
delete from recall.chapter_sizes;
insert into recall.chapter_sizes select chapter,coalesce(exam,'00000000-0000-0000-0000-000000000000'::uuid),count(*) from recall.questions group by 1,2;
create or replace function recall.count_question() returns trigger language plpgsql set search_path='' as $$
declare shared constant uuid:='00000000-0000-0000-0000-000000000000';
begin
 if tg_op='UPDATE' and (old.chapter,old.exam) is not distinct from (new.chapter,new.exam) then return null;end if;
 if tg_op<>'INSERT' then update recall.chapter_sizes set n=n-1 where chapter=old.chapter and audience=coalesce(old.exam,shared);
 delete from recall.chapter_sizes where chapter=old.chapter and audience=coalesce(old.exam,shared) and n=0;end if;
 if tg_op<>'DELETE' then insert into recall.chapter_sizes values(new.chapter,coalesce(new.exam,shared),1)
 on conflict(chapter,audience) do update set n=recall.chapter_sizes.n+1;end if;
 return null;
end $$;
drop trigger if exists recall_count_question on recall.questions;
create trigger recall_count_question after insert or delete or update of chapter,exam on recall.questions for each row execute function recall.count_question();
create or replace view recall.visible_sizes as select c.id chapter,c.subject,c.weightage,coalesce(sum(z.n),0)::bigint total
 from recall.visible_chapters c left join recall.chapter_sizes z on z.chapter=c.id and ((select recall.is_owner()) or
 z.audience='00000000-0000-0000-0000-000000000000'::uuid or z.audience=(select recall.exam_key()))
 group by c.id,c.subject,c.weightage;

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
 select c.subject,c.chapter,c.total,coalesce(p.seen,0) seen,coalesce(p.missed,0) missed,coalesce(p.learned,0) learned,
 c.total-coalesce(p.seen,0)+coalesce(p.due,0) ready from recall.visible_sizes c left join
 (select q.chapter,count(*) seen,count(*) filter(where p.consecutive_correct=0) missed,count(*) filter(where p.stage>=3 and p.consecutive_correct>=3) learned,
 count(*) filter(where p.due<=now()) due from recall.my_progress p join recall.visible_questions q on q.id=p.question group by q.chapter)p using(chapter)
 where c.total>0) g),'[]'));
end $$;
create or replace function public.recall_page(scope text,item uuid,page_offset int) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform recall.require_access();
 return coalesce((select jsonb_agg(r order by id) from (
 select q.id,q.prompt,q.deck,p.stage,(p.stage>=3 and p.consecutive_correct>=3) learned,p.due from recall.visible_questions q left join recall.my_progress p on p.question=q.id and p.user_id=auth.uid()
 where (scope='chapter' and q.chapter=item) or (scope='deck' and q.deck=item) order by q.id limit 40 offset greatest(0,page_offset)) r),'[]');
end $$;
create or replace function public.recall_next(scope text,item uuid,day_start timestamptz) returns jsonb language plpgsql security definer set search_path='' as $$
declare paperless_only boolean:=scope in ('paperless_all','paperless_subject','paperless_chapter'); preference text; final_revision boolean:=recall.days_left()<=14;
begin
 perform recall.require_access();
 if paperless_only then scope:=substr(scope,11);end if;
 perform recall.adjust_due(100);
 select (array['new','wrong','new','correct','new','wrong','new','new','wrong','new'])[1+(count(*)%10)::int] into preference from recall.my_attempts where at>=day_start;
 return (with history as materialized (
 select q.chapter,q.concept_key,row_number() over(order by a.at desc,a.token desc) i from
 (select question,at,token from recall.my_attempts order by at desc,token desc limit 5) a join recall.questions q on q.id=a.question
 ), last_run as (select (array_agg(chapter order by i))[1] chapter,(array_agg(concept_key order by i))[1] concept,
 count(*)=5 and count(distinct chapter)=1 chapter_run,
 count(*) filter(where i<=2)=2 and count(distinct concept_key) filter(where i<=2)=1 and count(concept_key) filter(where i<=2)=2 concept_run from history),
 coverage as (select q.chapter,count(*) seen,count(*) filter(where p.consecutive_correct=0) weak
 from recall.my_progress p join recall.visible_questions q on q.id=p.question group by q.chapter),
 eligible as (
 select q.id,q.chapter,q.concept_key,q.shuffle_key,q.kind,c.weightage,p.due,p.strength,p.consecutive_correct,p.last_wrong_at,c.total,coalesce(v.seen,0) seen,coalesce(v.weak,0) weak
 from recall.visible_sizes c left join coverage v using(chapter)
 join recall.visible_questions q on q.chapter=c.chapter left join recall.my_progress p on p.question=q.id
 where (not paperless_only or q.paperless) and (scope='all' or (scope='subject' and c.subject=item) or (scope in ('chapter','revision') and q.chapter=item)
 or (scope='question' and q.id=item) or (scope='deck' and q.deck=item))
 ), missed as (select question from recall.my_attempts where not correct and at>=now()-interval '60 days' group by question having count(*)>=3),
 ranked as (select a.*,m.question is not null and a.consecutive_correct<3 stubborn,
 case when a.consecutive_correct=0 and a.last_wrong_at>=now()-interval '24 hours' then 0
 when (preference='new' and a.due is null) or (preference='wrong' and a.consecutive_correct=0) or (preference='correct' and a.consecutive_correct>0) then 1
 when a.due is not null then 2 else 3 end tier from eligible a left join missed m on m.question=a.id
 where a.due<=now() or (a.due is null and scope<>'revision')),
 pick as (select a.id from ranked a cross join last_run h order by tier,
 case when tier=0 then stubborn end desc nulls last,
 case when tier=0 then due end,
 coalesce(h.chapter_run and a.chapter=h.chapter and scope in ('subject','all'),false),
 coalesce(h.concept_run and a.concept_key=h.concept,false),
 case when final_revision then stubborn end desc nulls last,case when final_revision then strength end nulls last,
 (due is null and seen>0 and seen<total*0.6) desc,case when due is null or final_revision then coalesce(nullif(weightage,0),1) end desc,
 case when due is null then weak::numeric/greatest(seen,1) end desc,
 coalesce(a.concept_key=h.concept,false),due,case when due is null then case a.kind when 'conceptual' then 0 when 'mental' then 1 when 'written' then 2 else 1 end end,a.shuffle_key limit 1)
 select jsonb_build_object('id',q.id,'chapter',q.chapter,'prompt',q.prompt,'choices',q.choices,'figure',q.figure) from pick join recall.questions q using(id));
end $$;


create or replace function public.recall_card(qid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform recall.require_access();
 return (select jsonb_build_object('id',id,'prompt',prompt,'choices',choices,'figure',figure) from recall.visible_questions where id=qid);
end $$;
create or replace function recall.grade(qid uuid,picked text,attempt uuid,elapsed int,expected_at timestamptz,early boolean)
returns jsonb language plpgsql set search_path='' as $$
declare q recall.questions; p recall.progress; a recall.attempts; u uuid:=auth.uid(); e uuid:=recall.exam_key();
 hit boolean; score numeric; s int; streak int; med numeric; n int; misses int; hard int; line text; gap int; normal timestamptz; scheduled timestamptz;
begin
 perform recall.require_access();
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 select t.* into strict q from recall.questions t join recall.visible_questions v on v.id=t.id where v.id=qid for share of t;
 if not q.choices ? picked or picked is null or attempt is null then raise exception 'Invalid answer';end if;
 hit:=q.answer=picked;
 select * into a from recall.attempts where user_id=u and token=attempt;
 if found then
  if (a.exam_key,a.question,a.choice) is distinct from (e,qid,picked) then raise exception 'Attempt mismatch';end if;
  line:=a.celebration;gap:=a.gap_days;
 else
  select t.* into p from recall.progress t where t.question=qid and t.user_id=u and t.exam_key=e;
  if p.due>now() and not (early and expected_at is not null and p.answered_at=expected_at and p.consecutive_correct>0 and p.due-now()<=(p.due-p.answered_at)*0.25)
   then raise exception 'Already reviewed on another device, or this review is not due yet.';end if;
  select count(*) filter(where at>=now()-interval '30 days'),count(*) into misses,hard from recall.my_attempts
  where question=qid and not correct and at>=now()-interval '60 days';
  if hit then
   if elapsed between 3 and 600 then
    select count(*),percentile_cont(0.5) within group(order by seconds) into n,med from
    (select a1.seconds from recall.my_attempts a1 join recall.questions t on t.id=a1.question where t.chapter=q.chapter and a1.correct and a1.seconds between 3 and 600 order by a1.at desc limit 40) sample;
   end if;
   score:=least(6,coalesce(p.strength,0)+case when n>=8 and elapsed>med*2 then 0.5 else 1 end);
   s:=floor(score);streak:=coalesce(p.consecutive_correct,0)+1;
   normal:=now()+make_interval(days=>(array[1,1,3,7,14,30,60])[s+1]);
   gap:=floor(extract(epoch from now()-p.answered_at)/86400);
   if hard>=3 and streak=3 and p.defeated_at is null then line:='defeated';gap:=floor(extract(epoch from now()-p.last_wrong_at)/86400);
   elsif p.consecutive_correct=0 and p.last_wrong_at is not null then line:='fixed';
   elsif gap>=14 then line:='held';end if;
  else
   s:=greatest(0,(case when coalesce(p.stage,0)<2 then 0 when p.stage<4 then 1 when p.stage=4 then 2 else 3 end)-(misses>=2)::int);
   score:=s;streak:=0;normal:=now()+interval '10 minutes'+random()*interval '10 minutes';
  end if;
  scheduled:=least(normal,now()+recall.interval_cap(recall.days_left()));
  insert into recall.progress(user_id,exam_key,question,strength,stage,due,normal_due,answered_at,consecutive_correct,lapses,last_wrong_at,defeated_at)
  values(u,e,qid,score,s,scheduled,normal,now(),streak,coalesce(p.lapses,0)+(not hit)::int,case when hit then p.last_wrong_at else now() end,
  case when line='defeated' then now() else p.defeated_at end)
  on conflict(user_id,exam_key,question) do update set strength=excluded.strength,stage=excluded.stage,due=excluded.due,normal_due=excluded.normal_due,
  answered_at=excluded.answered_at,consecutive_correct=excluded.consecutive_correct,lapses=excluded.lapses,last_wrong_at=excluded.last_wrong_at,defeated_at=excluded.defeated_at;
  insert into recall.attempts(user_id,exam_key,token,question,choice,correct,seconds,celebration,gap_days) values(u,e,attempt,qid,picked,hit,
  case when elapsed between 3 and 600 then elapsed end,line,gap);
 end if;
 return jsonb_build_object('answer',q.answer,'explanation',q.explanation,'solution_figure',q.solution_figure,'concept',q.concept,'celebration',line,'days',gap);
end $$;
create or replace function public.recall_answer(qid uuid,picked text,attempt uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin perform recall.require_access();return recall.grade(qid,picked,attempt,null,null,false);end $$;


drop function if exists public.recall_reset(uuid);
create or replace function public.recall_reset_chapter(cid uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 perform recall.require_access();
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,0));
 if not exists(select from recall.visible_questions where chapter=cid) or exists(select from recall.visible_questions q where chapter=cid
 and not exists(select from recall.my_progress p where p.user_id=auth.uid() and p.question=q.id)) then raise exception 'Attempt every question before resetting this chapter'; end if;
 delete from recall.my_progress p using recall.visible_questions q where p.question=q.id and q.chapter=cid and p.user_id=auth.uid();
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
 if exists(select from recall.questions q where q.chapter=cid and md5(q.prompt)=md5(trim(r->>'prompt')) and q.prompt=trim(r->>'prompt')
 and q.exam is not distinct from (case when owner then (r->>'exam')::uuid else current_id end)) then
  update recall.questions q set kind=coalesce(q.kind,nullif(r->>'kind','')),concept=coalesce(q.concept,nullif(trim(r->>'concept'),'')) where q.chapter=cid and md5(q.prompt)=md5(trim(r->>'prompt')) and q.prompt=trim(r->>'prompt')
  and q.exam is not distinct from (case when owner then (r->>'exam')::uuid else current_id end) and ((q.concept is null and nullif(trim(r->>'concept'),'') is not null) or (q.kind is null and nullif(r->>'kind','') is not null));
  continue;
 end if;
 insert into recall.questions(exam,chapter,prompt,choices,answer,explanation,figure,solution_figure,concept,kind) values(case when owner then (r->>'exam')::uuid else current_id end,cid,trim(r->>'prompt'),opts,keyid,coalesce(r->>'explanation',''),fig,solution,nullif(trim(r->>'concept'),''),nullif(r->>'kind',''));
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
alter table recall.marks add column if not exists exam_key uuid;
update recall.marks set exam_key=recall.legacy_exam(user_id,question) where exam_key is null;
alter table recall.marks alter column exam_key set default recall.exam_key(),alter column exam_key set not null;
do $$ begin
 if exists(select from pg_constraint where conrelid='recall.marks'::regclass and contype='p' and cardinality(conkey)=3) then
 alter table recall.marks drop constraint marks_pkey,add primary key(user_id,exam_key,question,kind);end if;
end $$;
create or replace view recall.my_marks as select * from recall.marks where user_id=(select auth.uid()) and exam_key=(select recall.exam_key());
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
alter table recall.notifications add column if not exists exam_key uuid;
update recall.notifications set exam_key=coalesce(recall.legacy_exam(user_id,question),'00000000-0000-0000-0000-000000000000'::uuid) where exam_key is null;
alter table recall.notifications alter column exam_key set not null,alter column exam_key set default recall.exam_key();
alter table recall.notifications drop constraint if exists notifications_user_id_question_revision_key;
create unique index if not exists recall_exam_notification on recall.notifications(user_id,exam_key,question,revision);
create or replace function recall.after_correction() returns trigger language plpgsql set search_path='' as $$
begin
 if (old.prompt,old.choices,old.answer,old.explanation,old.figure,old.solution_figure) is not distinct from
    (new.prompt,new.choices,new.answer,new.explanation,new.figure,new.solution_figure) then return new; end if;
 insert into recall.notifications(user_id,exam_key,question,revision,key_changed)
 select user_id,exam_key,new.id,new.revision,new.answer<>old.answer from recall.marks where question=new.id and kind='flagged'
 on conflict do nothing;
 delete from recall.marks where question=new.id and kind='flagged';
 if old.answer=new.answer then return new; end if;
 insert into recall.key_changes values(new.id,new.revision,old.choices,new.answer);
 with changed as (
  update recall.attempts set correct=(choice=new.answer) where question=new.id and correct<>(choice=new.answer)
  returning user_id,exam_key,at
 ), affected as (
  select distinct p.user_id,p.exam_key,p.cycle_start from changed a join recall.progress p on p.user_id=a.user_id
   and p.exam_key=a.exam_key and p.question=new.id and a.at>=p.cycle_start
 ), ordered as (
  select a.user_id,a.exam_key,a.at,sum((a.choice<>new.answer)::int) over(partition by a.user_id,a.exam_key order by a.at desc,a.token desc) misses
  from recall.attempts a join affected f on f.user_id=a.user_id and f.exam_key=a.exam_key and a.at>=f.cycle_start where a.question=new.id
 ), scores as (
  select user_id,exam_key,least(6,count(*) filter(where misses=0))::int stage,max(at) last_at from ordered group by user_id,exam_key
 )
 update recall.progress p set lapses=(select count(*) from recall.attempts a where a.user_id=p.user_id and a.exam_key=p.exam_key and a.question=p.question and not a.correct),
 last_wrong_at=(select max(at) from recall.attempts a where a.user_id=p.user_id and a.exam_key=p.exam_key and a.question=p.question and not a.correct),
 defeated_at=null,stage=s.stage,strength=s.stage,consecutive_correct=s.stage,answered_at=s.last_at,normal_due=s.last_at+case when s.stage=0 then interval '10 minutes' else make_interval(days=>(array[1,3,7,14,30,60])[s.stage]) end,due=s.last_at+case when s.stage=0 then interval '10 minutes'
 else make_interval(days=>(array[1,3,7,14,30,60])[s.stage]) end from scores s where p.user_id=s.user_id and p.exam_key=s.exam_key and p.question=new.id;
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
 from recall.notifications n join recall.visible_questions q on q.id=n.question where n.exam_key=(select recall.exam_key()) and n.user_id=auth.uid()
 order by n.seen,n.created desc limit 50)r;
 if mark_read then update recall.notifications set seen=true where exam_key=(select recall.exam_key()) and user_id=auth.uid()
 and id in(select (value->>'id')::uuid from jsonb_array_elements(result)); end if;
 return result;
end $$;

create or replace function public.recall_tools() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare admin boolean:=recall.is_owner();
begin
 perform recall.require_access();
 return jsonb_build_object('unread',(select count(*) from recall.notifications n join recall.visible_questions q on q.id=n.question where n.exam_key=(select recall.exam_key()) and n.user_id=auth.uid() and not n.seen),'marks',coalesce((select jsonb_agg(jsonb_build_object('id',m.question,'kind',m.kind,'prompt',q.prompt,'chapter',q.chapter,'due',p.due,'stage',p.stage,'learned',p.learned,'concept',q.concept,'stubborn',p.stubborn))
 from recall.my_marks m join recall.visible_questions q on q.id=m.question left join recall.freshness p on p.question=q.id and p.user_id=m.user_id where m.user_id=auth.uid()),'[]'),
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
if enabled then insert into recall.marks(user_id,question,kind) values(auth.uid(),qid,kind) on conflict do nothing;
else delete from recall.my_marks m where m.user_id=auth.uid() and m.question=qid and m.kind=$2; end if;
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
if not exists(select from recall.my_marks where user_id=auth.uid() and question=qid)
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
 update recall.questions set kind=case when changes?'kind' then nullif(changes->>'kind','') else kind end,concept=case when changes?'concept' then nullif(trim(changes->>'concept'),'') else concept end,prompt=trim(changes->>'prompt'),choices=opts,answer=changes->>'answer',explanation=coalesce(changes->>'explanation',''),figure=case when changes?'figure' then recall.store_figure(changes->'figure',q.figure) else q.figure end,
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
 select jsonb_agg(to_jsonb(z)-'position'-'concept_rank'-'subject' order by random()) into bank from (
 select * from (select q.id,q.prompt,q.choices,q.answer,q.revision,q.explanation,q.figure,q.solution_figure,c.name chapter_name,c.subject,row_number() over(partition by coalesce(q.concept_key,q.id::text) order by random()) concept_rank,row_number() over(partition by c.subject order by random()) position
 from recall.visible_questions q join recall.visible_chapters c on c.id=q.chapter where c.subject=any(subjects)) candidates where concept_rank<=greatest(2,ceil(quantity*0.25))
 order by position,random() limit quantity) z;
 if coalesce(jsonb_array_length(bank),0)<>quantity then raise exception 'Too few distinct questions or concepts. Choose more subjects or a shorter quiz';end if;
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
  if kind='chapter' and changes?'weightage' then update recall.chapters set weightage=(changes->>'weightage')::numeric where id=src;end if;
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
  update recall.questions set kind=case when changes?'kind' then nullif(changes->>'kind','') else kind end,concept=case when changes?'concept' then nullif(trim(changes->>'concept'),'') else concept end,prompt=trim(changes->>'prompt'),choices=opts,answer=changes->>'answer',explanation=coalesce(changes->>'explanation',''),figure=case when changes?'figure' then recall.store_figure(changes->'figure',q.figure) else q.figure end,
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
 tbl:=case recall_catalogue.kind when 'subject' then 'subjects' when 'chapter' then 'chapters' end;
 if tbl is null or coalesce(cardinality(sources),0)=0 then raise exception 'Select catalogue items'; end if;
 execute format('select count(*) from recall.%I where id=any($1)',tbl) into found_count using sources;
 if found_count<>cardinality(sources) then raise exception 'Selection has changed. Refresh the catalogue.'; end if;
 if op='merge' then
  execute format('select count(*) from recall.%I where id=$1',tbl) into found_count using dest;
  if found_count<>1 then raise exception 'Choose a destination'; end if;
  foreach source_id in array sources loop
   if source_id<>dest then perform recall.merge_node(recall_catalogue.kind,source_id,dest); end if;
  end loop;
 elsif op='move' and recall_catalogue.kind='chapter' then
  select id into strict destination_subject from recall.subjects where id=dest;
  update recall.chapters set subject=dest where id=any(sources);
 else raise exception 'Invalid catalogue action'; end if;
 if recall_catalogue.kind in ('chapter','deck') then
  if exists(select from recall.questions q join recall.chapters c on c.id=q.chapter where q.exam is not null
   and (case when op='merge' then (recall_catalogue.kind='deck' and q.deck=dest) or (recall_catalogue.kind='chapter' and q.chapter=dest)
        else (recall_catalogue.kind='deck' and q.deck=any(sources)) or (recall_catalogue.kind='chapter' and q.chapter=any(sources)) end)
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
  select q.id,s.name subject,c.name chapter,q.concept,q.kind,q.prompt,q.explanation,q.figure,q.solution_figure,e.name exam,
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
 if not exists(select from pg_timezone_names where name=zone_name) then raise exception 'Unknown time zone';end if;
 return (with recent as materialized(
 select a.question,a.correct,a.at,q.chapter,(a.at at time zone zone_name)::date as day,
 exists(select from recall.my_attempts prev where prev.user_id=a.user_id and prev.question=a.question and prev.at<a.at) reviewed
 from recall.my_attempts a join recall.visible_questions q on q.id=a.question where a.user_id=auth.uid()
 and a.at>=((today-29)::timestamp at time zone zone_name)
 ), chapters as (
 select chapter,count(*) filter(where reviewed) reviews,count(*) filter(where reviewed and correct) hits from recent group by chapter
 ), repeated as(select chapter,count(*) n from(select chapter,question from recent group by chapter,question having count(*) filter(where not correct)>=2)x group by chapter)
 select jsonb_build_object('concepts',coalesce((select jsonb_agg(x order by x.weak::numeric/x.sample desc,x.weak desc) from (
 select q.chapter,min(q.concept) concept,count(*) sample,count(*) filter(where had_miss) weak from
 (select question,bool_or(not correct) had_miss from recent group by question) h join recall.questions q on q.id=h.question
 where q.concept_key is not null group by q.chapter,q.concept_key having count(*)>=3 and bool_or(had_miss)
 order by count(*) filter(where had_miss)::numeric/count(*) desc,count(*) filter(where had_miss) desc limit 3)x),'[]'),
 'defeated',(select count(*) from recall.freshness where defeated_at>=date_trunc('week',now() at time zone zone_name) at time zone zone_name),
 'stubborn',(select count(*) from recall.freshness where stubborn),'days',coalesce((select jsonb_agg(t order by day) from(select day,count(*) attempts,count(*) filter(where correct) correct,
 count(*) filter(where reviewed) reviews,count(*) filter(where reviewed and correct) hits from recent group by day)t),'[]'),
 'chapters',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'due',coalesce(d.n,0),'repeat',coalesce(r.n,0),'reviews',coalesce(h.reviews,0),'hits',coalesce(h.hits,0)))
 from recall.visible_chapters c left join chapters h on h.chapter=c.id left join repeated r on r.chapter=c.id
 left join (select q.chapter,count(*) n from recall.my_progress p join recall.visible_questions q on q.id=p.question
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
   (q.solution_figure->>'key'=asset and (exists(select from recall.my_attempts where user_id=auth.uid() and question=qid)
    or exists(select from recall.my_marks where user_id=auth.uid() and question=qid)))))
 and not exists(select from recall.quizzes z cross join lateral jsonb_array_elements(z.cards)c
  where z.user_id=auth.uid() and z.id=run_id and (z.exam is not distinct from recall.current_exam() or z.started_at is null)
  and exists(select from recall.visible_questions v where v.id=qid) and c->>'id'=qid::text
  and (c->'figure'->>'key'=asset or ((z.finished or z.deadline<=now()) and c->'solution_figure'->>'key'=asset))) then
  raise exception 'Figure unavailable'; end if;
 return (select jsonb_build_object('mime',mime,'data',replace(encode(bytes,'base64'),chr(10),'')) from recall.figures where key=asset);
end $$;
create or replace function public.recall_timed_answer(qid uuid,picked text,attempt uuid,elapsed int) returns jsonb language plpgsql security definer set search_path='' as $$
begin perform recall.require_access();return recall.grade(qid,picked,attempt,elapsed,null,false);end $$;

create or replace function public.recall_plan(minutes int) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=auth.uid(); pace int; samples int; capacity int; cards jsonb;
begin
 perform recall.require_access();
 if minutes is null or minutes not between 5 and 60 then raise exception 'Choose 5 to 60 minutes';end if;
 select count(*),round(percentile_cont(0.5) within group(order by seconds))::int into samples,pace from
 (select a.seconds from recall.my_attempts a join recall.visible_questions q on q.id=a.question
 where a.user_id=u and seconds is not null order by at desc limit 40)t;
 pace:=case when samples<5 then 90 else greatest(25,least(600,pace+15)) end;
 capacity:=minutes*60/pace;
 with pool as (
 select q.id,q.chapter,q.concept_key,p.due,coalesce(p.stubborn,false) stubborn,coalesce(nullif(c.weightage,0),1) weight,
 case when p.question is null then 'new' when p.stubborn then 'repeat' else 'review' end kind
 from recall.visible_questions q join recall.chapters c on c.id=q.chapter left join recall.freshness p on p.question=q.id
 where p.question is null or p.due<=now()), ranked as (
 select *,row_number() over(partition by (due is null) order by stubborn desc,weight desc,due,id) i from pool),
 mixed as (select *,case when due is null then i*5 else i+(i-1)/4 end pos from ranked),
 diverse as (select *,row_number() over(partition by coalesce(concept_key,id::text) order by pos,id) turn from mixed)
 select coalesce(jsonb_agg(to_jsonb(x)-'turn'-'pos' order by turn,pos,id),'[]') into cards from
 (select id,chapter,kind,turn,pos from diverse where concept_key is null or turn<=2 order by turn,pos,id limit capacity)x;
 return jsonb_build_object('cards',cards,'minutes',minutes,'seconds',pace,'samples',samples,'exam',recall.current_exam());
end $$;
revoke all on function public.recall_figure(text,uuid,uuid),public.recall_timed_answer(uuid,text,uuid,int),public.recall_plan(int) from public,anon;
grant execute on function public.recall_figure(text,uuid,uuid),public.recall_timed_answer(uuid,text,uuid,int),public.recall_plan(int) to authenticated;

create or replace function public.recall_garden() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin perform recall.require_access();
 return (select coalesce(jsonb_agg(to_jsonb(g)),'[]') from (
 select c.id,c.subject,count(f.question) total_attempted,count(*) filter(where f.due<=now()) wilting,
 count(*) filter(where f.due>now() and f.fraction<=0.25 and f.consecutive_correct>0) fading,
 count(*) filter(where f.due>now() and (f.fraction>0.25 or f.consecutive_correct=0)) fresh,avg(f.fraction) avg_freshness
 from recall.visible_chapters c left join recall.freshness f on f.chapter=c.id group by c.id,c.subject) g);
end $$;
create or replace function public.recall_goal(zone_name text default 'UTC') returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); e uuid:=recall.exam_key(); today date; monday date; score numeric; earlier numeric; done int; unseen int; reviews int; days int; day_counts jsonb; settings recall.learner_settings;
begin
 perform recall.require_access();
 if not exists(select from pg_timezone_names where name=zone_name) then raise exception 'Unknown time zone';end if;
 today:=(now() at time zone zone_name)::date;monday:=today-(extract(isodow from today)::int-1);
 insert into recall.learner_settings(user_id,zone,reminder_exam) values(u,zone_name,e) on conflict(user_id) do update set zone=excluded.zone,reminder_exam=excluded.reminder_exam
 where (recall.learner_settings.zone,recall.learner_settings.reminder_exam) is distinct from (excluded.zone,excluded.reminder_exam);
 select * into settings from recall.learner_settings where user_id=u;
 days:=recall.days_left();
 with counts as (select chapter,total n from recall.visible_sizes where total>0),
 retention as (select chapter,count(*) seen,count(*) filter(where learned) learned,avg(fraction) freshness,
 count(*) filter(where due<((today+1)::timestamp at time zone zone_name)) due from recall.freshness group by chapter),
 accuracy as (select q.chapter,count(*) n,count(*) filter(where a.correct) hits from recall.my_attempts a
 join recall.visible_questions q on q.id=a.question where a.at>=((today-29)::timestamp at time zone zone_name)
 and exists(select from recall.my_attempts prev where prev.question=a.question and prev.at<a.at) group by q.chapter),
 chapters as (select coalesce(nullif(c.weightage,0),1) w,t.n-coalesce(r.seen,0) unseen,r.due,
 0.4*coalesce(r.learned,0)/t.n+0.3*case when r.seen>0 then (coalesce(a.hits,0)+1.0)/(coalesce(a.n,0)+2) else 0 end+
 0.3*coalesce(r.freshness,0) mastery from counts t join recall.chapters c on c.id=t.chapter left join retention r using(chapter) left join accuracy a using(chapter))
 select coalesce(round(100*sum(w*mastery)/sum(w),1),0),coalesce(sum(chapters.unseen),0),coalesce(sum(due),0) into score,unseen,reviews from chapters;
 
 select d.score into earlier from recall.readiness_daily d where d.user_id=u and d.exam=e and d.day<today order by day desc limit 1;
 select count(*) into done from recall.my_attempts where at>=today::timestamp at time zone zone_name;
 insert into recall.readiness_daily(user_id,exam,day,score,target) values(u,e,today,score,
 done+reviews+case when days is null then least(6,unseen) else ceil(unseen::numeric/greatest(1,days))::int end)
 on conflict(user_id,exam,day) do update set target=excluded.target where recall.readiness_daily.target is null;
 with counts as (
   select (a.at at time zone zone_name)::date as study_date, count(*) as n
   from recall.my_attempts a
   where a.at >= ((monday-78)::timestamp at time zone zone_name)
   group by 1
 ), grid as (
   select monday+i as study_date, coalesce(c.n,0) as n,
     coalesce(c.n,0)<3 and coalesce(prev.n,0)>=3 and coalesce(nxt.n,0)>=3 as gap
   from generate_series(-77,6) as offsets(i)
   left join counts c on c.study_date=monday+i
   left join counts prev on prev.study_date=monday+i-1
   left join counts nxt on nxt.study_date=monday+i+1
 ), numbered as (
   select g.*, count(*) filter(where g.gap) over(
     partition by date_trunc('week',g.study_date::timestamp) order by g.study_date
   ) as gaps
   from grid g
 )
 select jsonb_agg(jsonb_build_object('day',n.study_date,'n',n.n,'covered',n.gap and n.gaps=1)
   order by n.study_date) into day_counts from numbered n;
 return jsonb_build_object('exam_date',today+days,'days_left',days,'today',today,'readiness',score,'delta',score-earlier,'done',done,
 'target',(select target from recall.readiness_daily where user_id=u and exam=e and day=today),
 'week',day_counts,'settings',to_jsonb(settings)-'user_id'-'push');
end $$;
create or replace function public.recall_bootstrap(zone_name text) returns jsonb language plpgsql security definer set search_path='' as $$
declare board jsonb;
begin perform recall.require_access();board:=public.recall_dashboard();
 board:=jsonb_set(board,'{groups}',coalesce((select jsonb_agg(jsonb_build_array(g->'subject',g->'chapter',g->'total',g->'seen',g->'learned',g->'ready',g->'missed')) from jsonb_array_elements(board->'groups')g),'[]'));
 return jsonb_build_object('dashboard',board,'tools',public.recall_tools(),
 'goal',public.recall_goal(zone_name),'garden',public.recall_garden());end $$;
create or replace function public.recall_short_plan(mode text,quantity int default 5) returns jsonb language plpgsql security definer set search_path='' as $$
declare cards jsonb;
begin perform recall.require_access();
 if mode is null or mode not in ('rescue','quick') or quantity is null or quantity not between 1 and 10 then raise exception 'Choose 1–10 cards';end if;
 with candidates as (select f.question id,f.chapter,f.concept_key,f.answered_at,f.due,f.stubborn,coalesce(nullif(c.weightage,0),1) w
 from recall.freshness f join recall.chapters c on c.id=f.chapter where f.due<=now() or (mode='rescue' and f.consecutive_correct>0 and f.fraction<=0.25)
 union all select q.id,q.chapter,q.concept_key,null,null,false,coalesce(nullif(c.weightage,0),1) from recall.visible_questions q join recall.chapters c on c.id=q.chapter
 where mode='quick' and not exists(select from recall.my_progress p where p.question=q.id)),
 numbered as (select *,row_number() over(partition by coalesce(concept_key,id::text) order by stubborn desc,due,w desc,id) turn from candidates),
 chosen as (select * from numbered where concept_key is null or turn<=2 order by turn,stubborn desc,due,w desc,id limit quantity)
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'chapter',chapter,'answered_at',answered_at,'early',due>now()) order by turn,stubborn desc,due,w desc,id),'[]') into cards from chosen;
 return jsonb_build_object('cards',cards,'minutes',15,'exam',recall.current_exam(),'mode',mode);
end $$;
create or replace function public.recall_rescue_answer(qid uuid,picked text,attempt uuid,elapsed int,expected_at timestamptz) returns jsonb language plpgsql security definer set search_path='' as $$
begin perform recall.require_access();return recall.grade(qid,picked,attempt,elapsed,expected_at,true);end $$;
create table if not exists recall.push_subscriptions(user_id uuid references auth.users on delete cascade,endpoint text primary key,p256dh text not null,auth text not null,created timestamptz default now(),last_ok timestamptz);
create table if not exists recall.push_log(user_id uuid references auth.users on delete cascade,day date,request_id bigint,endpoint text,settled boolean default false,primary key(user_id,day));
create or replace function public.recall_concepts(cid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin perform recall.require_access();
 if not (recall.is_owner() or recall.is_exam_admin()) then raise exception 'Administrator access required';end if;
 return (select coalesce(jsonb_agg(label order by label),'[]') from (select min(concept) label from recall.visible_questions where chapter=cid and concept_key is not null group by concept_key) c);
end $$;
create or replace function public.recall_settings(weekly_goal int,auto_advance boolean,remind_enabled boolean,remind_time time,subscription jsonb default null) returns void language plpgsql security definer set search_path='' as $$
declare ep text:=subscription->>'endpoint';keys jsonb:=subscription->'keys';
begin perform recall.require_access();
 if weekly_goal is null or weekly_goal not between 3 and 7 or remind_time>=time '24:00' then raise exception 'Invalid study preferences';end if;
 if subscription is not null then
 if length(ep)>2048 or ep is null or ep !~ '^https://(fcm\.googleapis\.com|[A-Za-z0-9.-]+\.push\.services\.mozilla\.com|[A-Za-z0-9.-]+\.notify\.windows\.com|([A-Za-z0-9-]+\.)*push\.apple\.com)/[^[:space:]]+$'
 or coalesce(keys->>'auth','') !~ '^[A-Za-z0-9_-]{22}$' or coalesce(keys->>'p256dh','') !~ '^[A-Za-z0-9_-]{87}$' then raise exception 'Unsupported push subscription';end if;
 insert into recall.push_subscriptions(user_id,endpoint,p256dh,auth) values(auth.uid(),ep,keys->>'p256dh',keys->>'auth')
 on conflict(endpoint) do update set p256dh=excluded.p256dh,auth=excluded.auth where recall.push_subscriptions.user_id=excluded.user_id;
 end if;
 if remind_enabled and not exists(select from recall.push_subscriptions where user_id=auth.uid()) then raise exception 'Enable notifications on this device first';end if;
 insert into recall.learner_settings(user_id,weekly_goal,auto_advance,remind_enabled,remind_time,reminder_exam)
 values(auth.uid(),weekly_goal,auto_advance,remind_enabled,remind_time,recall.exam_key()) on conflict(user_id) do update set weekly_goal=excluded.weekly_goal,auto_advance=excluded.auto_advance,
 remind_enabled=excluded.remind_enabled,remind_time=excluded.remind_time,reminder_exam=excluded.reminder_exam;
 if not remind_enabled then delete from recall.push_subscriptions where user_id=auth.uid();end if;
end $$;
-- Private cron entry point. Optional extensions are resolved only at execution.
create or replace function recall.send_reminders() returns void language plpgsql security definer set search_path='' as $$
declare r record;t timestamp;d date; chosen time;due_n int;fade_n int;left_days int;request bigint;url text;secret text;body jsonb;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('recall.push',0)) then return;end if;
 select decrypted_secret into url from vault.decrypted_secrets where name='recall_push_url';
 select decrypted_secret into secret from vault.decrypted_secrets where name='recall_push_secret';
 if url is null or secret is null then raise exception 'Missing reminder configuration';end if;
 delete from recall.push_subscriptions s using recall.push_log l,net._http_response h where l.request_id=h.id and l.endpoint=s.endpoint and not l.settled and h.status_code in (404,410);
 update recall.push_subscriptions s set last_ok=now() from recall.push_log l,net._http_response h where l.request_id=h.id and l.endpoint=s.endpoint and not l.settled and h.status_code=204;
 update recall.push_log l set settled=true from net._http_response h where l.request_id=h.id and not l.settled;
 for r in select s.*,p.endpoint,p.p256dh,p.auth from recall.learner_settings s cross join lateral (select * from recall.push_subscriptions x where x.user_id=s.user_id order by x.created desc limit 1)p
 where s.remind_enabled and not exists(select from recall.exam_accounts a where a.user_id=s.user_id and a.suspended)
 and (exists(select from recall.super_admin a where a.user_id=s.user_id) or exists(select from recall.exam_admins a where a.user_id=s.user_id and a.exam=s.reminder_exam)
 or exists(select from recall.approved_users a join recall.learner_exams l using(user_id) where a.user_id=s.user_id and l.exam=s.reminder_exam))
 loop
 t:=now() at time zone r.zone;d:=t::date;
 if t::time<time '07:00' or t::time>=time '22:00' or exists(select from recall.attempts a where a.user_id=r.user_id and a.at>=d::timestamp at time zone r.zone)
 or exists(select from recall.push_log l where l.user_id=r.user_id and l.day=d)
 or (select count(*) from recall.push_log l where l.user_id=r.user_id and l.day>=date_trunc('week',t)::date)>=3 then continue;end if;
 chosen:=r.remind_time;
 if chosen is null then select case when count(*)>=10 then make_time(mode() within group(order by extract(hour from a.at at time zone r.zone)::int),0,0) else time '19:00' end into chosen
 from recall.attempts a where a.user_id=r.user_id and a.at>=now()-interval '30 days';end if;
 if t<d+chosen or t>=d+chosen+interval '15 minutes' then continue;end if;
 select count(*) filter(where p.due<=now()),count(*) filter(where p.due>now() and p.consecutive_correct>0 and p.due-now()<=(p.due-p.answered_at)*0.25) into due_n,fade_n
 from recall.progress p join recall.questions q on q.id=p.question join recall.chapters c on c.id=q.chapter
 where p.user_id=r.user_id and p.exam_key=r.reminder_exam and (q.exam is null or q.exam=r.reminder_exam) and exists(select from recall.exam_subjects m where m.exam=r.reminder_exam and m.subject=c.subject);
 select exam_date-d into left_days from recall.exam_dates where user_id=r.user_id and exam=r.reminder_exam;
 if due_n<5 and fade_n<3 and not coalesce(left_days between 0 and 14,false) then continue;end if;
 body:=jsonb_build_object('endpoint',r.endpoint,'auth',r.auth,'p256dh',r.p256dh,'message',case when due_n>=5 then due_n||' reviews are ready. Three minutes?' when fade_n>=3 then fade_n||' memories could use a quick review.' else left_days||' days to go. Time for a short session?' end);
 select net.http_post(url:=url,headers:=jsonb_build_object('Authorization','Bearer '||secret,'Content-Type','application/json'),body:=body) into request;
 insert into recall.push_log(user_id,day,request_id,endpoint) values(r.user_id,d,request,r.endpoint);
 end loop;
end $$;
revoke all on function recall.send_reminders() from public,anon,authenticated;

revoke all on function public.recall_concepts(uuid),public.recall_settings(int,boolean,boolean,time,jsonb), public.recall_short_plan(text,int),public.recall_bootstrap(text),public.recall_goal(text),public.recall_garden(),public.recall_set_exam_date(date),public.recall_rescue_answer(uuid,text,uuid,int,timestamptz) from public,anon;
grant execute on function public.recall_concepts(uuid),public.recall_settings(int,boolean,boolean,time,jsonb), public.recall_short_plan(text,int),public.recall_bootstrap(text),public.recall_goal(text),public.recall_garden(),public.recall_set_exam_date(date),public.recall_rescue_answer(uuid,text,uuid,int,timestamptz) to authenticated;
commit;

begin;
-- Shared outlines follow the exam's existing subject mappings. Exam admins can
-- supplement the shared outline for their own exam.
create table if not exists recall.outline_topics (
 id uuid primary key default gen_random_uuid(),
 chapter uuid not null references recall.chapters on delete cascade,
 audience uuid not null, label text not null check(length(btrim(label)) between 1 and 120),
 label_key text generated always as (lower(btrim(label))) stored,
 unique(chapter,audience,label_key)
);
alter table recall.outline_topics add column if not exists marks numeric check(marks>=0 and marks<=10000);
alter table recall.learner_settings add column if not exists study_minutes int not null default 60 check(study_minutes between 10 and 480);
create table if not exists recall.topic_ratings(
 learner uuid references auth.users on delete cascade, exam uuid not null,
 topic uuid references recall.outline_topics on delete cascade, difficulty int not null check(difficulty between 1 and 5),
 primary key(learner,exam,topic)
);
create table if not exists recall.topic_reading (
 learner uuid references auth.users on delete cascade, exam uuid not null,
 topic uuid references recall.outline_topics on delete cascade, studied_at timestamptz not null default now(),
 primary key(learner,exam,topic)
);
create table if not exists recall.focus_chapters (
 learner uuid references auth.users on delete cascade, exam uuid not null,
 chapter uuid references recall.chapters on delete cascade, added timestamptz not null default now(),
 primary key(learner,exam,chapter)
);
create or replace function recall.assign_outline_deck() returns trigger language plpgsql set search_path='' as $$
begin
 select d.id into new.deck from recall.decks d join recall.chapters c on c.id=d.chapter
 where c.id=new.chapter and d.name=c.name;
 return new;
end $$;
drop trigger if exists assign_outline_deck on recall.questions;
create trigger assign_outline_deck before insert on recall.questions for each row
 when (new.deck is null) execute function recall.assign_outline_deck();

create or replace view recall.visible_outline as
 select distinct on (t.chapter,t.label_key) t.*
 from recall.outline_topics t join recall.visible_chapters c on c.id=t.chapter
 where t.audience in ('00000000-0000-0000-0000-000000000000',recall.exam_key())
 order by t.chapter,t.label_key,(t.audience=recall.exam_key()) desc;

-- Reuse the attempt ledger so quizzes feed coverage, question scheduling,
-- readiness, weekly rhythm and reports through their existing queries.
create or replace function recall.record_quiz(z recall.quizzes) returns void
language plpgsql set search_path='' as $$
declare card jsonb; q uuid; pick text; hit boolean; e uuid; stamp timestamptz:=coalesce(z.finished_at,z.deadline);
 p recall.progress; strength_new numeric; stage_new int; next_due timestamptz;
begin
 perform pg_advisory_xact_lock(hashtextextended(z.user_id::text,0));
 for card in select value from jsonb_array_elements(recall.graded_cards(z.cards)) loop
  q:=(card->>'id')::uuid; pick:=z.picks->>(q::text);
  if pick is null or not exists(select from recall.questions where id=q) then continue; end if;
  hit:=pick=card->>'answer';
  e:=coalesce(z.exam,case when z.started_at is null then recall.legacy_exam(z.user_id,q) end,'00000000-0000-0000-0000-000000000000'::uuid);
  insert into recall.attempts(user_id,exam_key,token,question,choice,correct,at)
  values(z.user_id,e,md5('quiz/'||z.id||'/'||q)::uuid,q,pick,hit,stamp)
  on conflict(user_id,token) do nothing;
  if not found then continue; end if;
  select * into p from recall.progress where user_id=z.user_id and exam_key=e and question=q;
  -- Historical results count as activity without overwriting newer practice or a chapter reset.
  if p.answered_at>=stamp or (p.question is null and exists(select from recall.attempts a
   where a.user_id=z.user_id and a.exam_key=e and a.question=q and a.at>stamp)) then continue; end if;
  if hit and p.due>stamp then continue; end if;
  strength_new:=case when hit then least(6,coalesce(p.strength,0)+1) else 0 end;
  stage_new:=floor(strength_new);
  next_due:=stamp+case when hit then make_interval(days=>(array[1,1,3,7,14,30,60])[stage_new+1]) else interval '10 minutes' end;
  insert into recall.progress(user_id,exam_key,question,strength,stage,due,normal_due,answered_at,consecutive_correct,lapses,last_wrong_at,cycle_start)
  values(z.user_id,e,q,strength_new,stage_new,next_due,next_due,stamp,
   case when hit then coalesce(p.consecutive_correct,0)+1 else 0 end,coalesce(p.lapses,0)+(not hit)::int,
   case when hit then p.last_wrong_at else stamp end,coalesce(p.cycle_start,stamp))
  on conflict(user_id,exam_key,question) do update set strength=excluded.strength,stage=excluded.stage,
   due=excluded.due,normal_due=excluded.normal_due,answered_at=excluded.answered_at,consecutive_correct=excluded.consecutive_correct,
   lapses=excluded.lapses,last_wrong_at=excluded.last_wrong_at,cycle_start=excluded.cycle_start;
 end loop;
end $$;
create or replace function recall.quiz_completed() returns trigger language plpgsql set search_path='' as $$
begin perform recall.record_quiz(new); return new; end $$;
drop trigger if exists quiz_completed on recall.quizzes;
create trigger quiz_completed after update of finished on recall.quizzes for each row
 when (new.finished and not old.finished) execute function recall.quiz_completed();
do $$ declare z recall.quizzes; begin
 for z in select * from recall.quizzes where finished or deadline<=now() order by coalesce(finished_at,deadline),id
 loop perform recall.record_quiz(z); end loop;
end $$;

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
  for child in select id,audience,label_key from recall.outline_topics where chapter=src loop
   select id into matched from recall.outline_topics where chapter=dest and audience=child.audience and label_key=child.label_key;
   if matched is null then update recall.outline_topics set chapter=dest where id=child.id;
   else
    update recall.outline_topics d set marks=coalesce(d.marks,t.marks) from recall.outline_topics t where d.id=matched and t.id=child.id;
    insert into recall.topic_reading(learner,exam,topic,studied_at) select learner,exam,matched,studied_at from recall.topic_reading where topic=child.id
    on conflict(learner,exam,topic) do update set studied_at=least(recall.topic_reading.studied_at,excluded.studied_at);
    insert into recall.topic_ratings select learner,exam,matched,difficulty from recall.topic_ratings where topic=child.id on conflict do nothing;
   end if;
  end loop;
  insert into recall.focus_chapters select learner,exam,dest,added from recall.focus_chapters where chapter=src on conflict do nothing;
  update recall.questions set chapter=dest where chapter=src;
  delete from recall.chapters where id=src;
 elsif kind='deck' then
  select chapter into strict matched from recall.decks where id=dest;
  update recall.questions set deck=dest,chapter=matched where deck=src;
  delete from recall.decks where id=src;
 end if;
end $$;

create or replace function public.recall_syllabus_edit(op text,cid uuid,topic_id uuid default null)
returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); e uuid:=recall.exam_key();
begin
 perform recall.require_access();
 if not exists(select from recall.visible_chapters where id=cid) then raise exception 'Chapter unavailable';end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 if op in ('read','unread') then
  if not exists(select from recall.visible_outline where id=topic_id and chapter=cid) then raise exception 'Topic unavailable';end if;
  if op='read' then insert into recall.topic_reading(learner,exam,topic) values(u,e,topic_id) on conflict do nothing;
  else delete from recall.topic_reading where learner=u and exam=e and topic=topic_id;end if;
 elsif op='pin' then
  if not exists(select from recall.focus_chapters where learner=u and exam=e and chapter=cid)
  and (select count(*) from recall.focus_chapters f join recall.visible_chapters c on c.id=f.chapter where learner=u and exam=e)>=3 then raise exception 'Remove one focus chapter first';end if;
  insert into recall.focus_chapters(learner,exam,chapter) values(u,e,cid) on conflict do nothing;
 elsif op='unpin' then delete from recall.focus_chapters where learner=u and exam=e and chapter=cid;
 else raise exception 'Unknown syllabus action'; end if;
end $$;

create or replace function public.recall_week_data(zone_name text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare monday date:=date_trunc('week',now() at time zone zone_name)::date;
begin perform recall.require_access();
 return jsonb_build_object(
 'pins',coalesce((select jsonb_agg(chapter order by added,chapter) from recall.focus_chapters where learner=auth.uid() and exam=recall.exam_key()),'[]'),
 'upcoming',coalesce((select jsonb_agg(x) from (select q.chapter,(p.due at time zone zone_name)::date as day,count(*) n from recall.my_progress p join recall.visible_questions q on q.id=p.question
 where p.due>now() and p.due<((monday+7)::timestamp at time zone zone_name) group by 1,2)x),'[]'),
 'activity',coalesce((select jsonb_agg(x) from (select q.chapter,(a.at at time zone zone_name)::date as day,count(*) answers,sum(coalesce(a.seconds,90)) seconds,count(*) filter(where not a.correct) misses
 from recall.my_attempts a join recall.visible_questions q on q.id=a.question where a.at>=monday::timestamp at time zone zone_name group by 1,2)x),'[]'),
 'topics',coalesce((with bank as (select q.chapter,q.concept_key,count(*) total,count(p.question) seen,count(*) filter(where p.due<=now()) due,count(*) filter(where p.due>now() and p.due<((monday+7)::timestamp at time zone zone_name)) upcoming from recall.visible_questions q
 left join recall.my_progress p on p.question=q.id where q.concept_key is not null group by 1,2)
 select jsonb_agg(jsonb_build_object('id',t.id,'chapter',t.chapter,'label',t.label,'marks',t.marks,'can_edit_marks',(recall.is_owner() or (recall.is_exam_admin() and t.audience=recall.current_exam())),'difficulty',v.difficulty,'read',r.topic is not null,'read_day',(r.studied_at at time zone zone_name)::date,
 'due',coalesce(b.due,0),'upcoming',coalesce(b.upcoming,0),'total',coalesce(b.total,0),'seen',coalesce(b.seen,0)) order by t.label) from recall.visible_outline t
 left join recall.topic_ratings v on v.topic=t.id and v.learner=auth.uid() and v.exam=recall.exam_key()
 left join bank b on b.chapter=t.chapter and b.concept_key=t.label_key
 left join recall.topic_reading r on r.topic=t.id and r.learner=auth.uid() and r.exam=recall.exam_key()),'[]'));
end $$;

create or replace function public.recall_study_preference(topic_id uuid, rating int, minutes int)
returns void language plpgsql security definer set search_path='' as $$
begin perform recall.require_access();
 if topic_id is not null then
  if not exists(select from recall.visible_outline where id=topic_id) or rating not between 1 and 5 or rating is null then raise exception 'Choose a visible topic and difficulty from 1 to 5';end if;
  insert into recall.topic_ratings values(auth.uid(),recall.exam_key(),topic_id,rating)
  on conflict(learner,exam,topic) do update set difficulty=excluded.difficulty;
 else
  if minutes not between 10 and 480 or minutes is null then raise exception 'Choose 10 to 480 minutes';end if;
  insert into recall.learner_settings(user_id,study_minutes) values(auth.uid(),minutes) on conflict(user_id) do update set study_minutes=excluded.study_minutes;
 end if;
end $$;
create or replace function public.recall_topic_marks(topic_id uuid,exam_marks numeric)
returns void language plpgsql security definer set search_path='' as $$
begin perform recall.require_access();
 if not exists(select from recall.visible_outline t where t.id=topic_id and (recall.is_owner() or (recall.is_exam_admin() and t.audience=recall.current_exam()))) then raise exception 'Administrator access to this outline required';end if;
 update recall.outline_topics set marks=exam_marks where id=topic_id;
end $$;
create or replace function public.recall_import_outline(items jsonb, target_exam uuid)
returns int language plpgsql security definer set search_path='' as $$
declare r jsonb; sid uuid; cid uuid;  s text; c text; t text; owner_user boolean:=recall.is_owner();
begin
 perform recall.require_access();
 if not owner_user and (not recall.is_exam_admin() or target_exam is distinct from recall.current_exam()) then raise exception 'Administrator access to this exam required';end if;
 if target_exam is not null and not exists(select from recall.exams where id=target_exam) then raise exception 'Exam unavailable';end if;
 if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) not between 1 and 5000 then raise exception 'Upload 1 to 5000 syllabus rows';end if;
 for r in select value from jsonb_array_elements(items) order by value->>'subject',value->>'chapter' loop
  s:=btrim(r->>'subject'); c:=btrim(r->>'chapter'); t:=coalesce(nullif(btrim(r->>'topic'),''),c);
  if coalesce(length(s),0) not between 1 and 120 or coalesce(length(c),0) not between 1 and 120 or length(t)>120 then raise exception 'Subject, deck and topic names must fit within 120 characters';end if;
  if owner_user then
   insert into recall.subjects(name) values(s) on conflict(name) do update set name=excluded.name returning id into sid;
   if target_exam is not null then insert into recall.exam_subjects(exam,subject) values(target_exam,sid) on conflict do nothing;end if;
  else
   select id into sid from recall.visible_subjects where name=s;
   if sid is null then raise exception 'Subject % must first be assigned to your exam',s;end if;
   if exists(select from recall.exam_subjects where subject=sid and exam<>target_exam)
    and not exists(select from recall.chapters where subject=sid and name=c) then raise exception 'Super admin must create % in this shared subject',c;end if;
  end if;
  insert into recall.chapters(subject,name) values(sid,c) on conflict(subject,name) do update set name=excluded.name returning id into cid;
  insert into recall.decks(chapter,name) values(cid,c) on conflict(chapter,name) do nothing;
  insert into recall.outline_topics(chapter,audience,label,marks) values(cid,coalesce(target_exam,'00000000-0000-0000-0000-000000000000'::uuid),t,(r->>'marks')::numeric)
  on conflict(chapter,audience,label_key) do update set marks=coalesce(excluded.marks,recall.outline_topics.marks);
 end loop;
 return jsonb_array_length(items);
end $$;

create or replace function public.recall_next(scope text,item uuid,day_start timestamptz) returns jsonb language plpgsql security definer set search_path='' as $$
declare paperless_only boolean:=scope in ('paperless_all','paperless_subject','paperless_chapter','paperless_fresh','paperless_revision'); preference text; final_revision boolean:=recall.days_left()<=14;
begin
 perform recall.require_access();
 if paperless_only then scope:=substr(scope,11);end if;
 perform recall.adjust_due(100);
 select (array['new','wrong','new','correct','new','wrong','new','new','wrong','new'])[1+(count(*)%10)::int] into preference from recall.my_attempts where at>=day_start;
 return (with history as materialized (
 select q.chapter,q.concept_key,row_number() over(order by a.at desc,a.token desc) i from
 (select question,at,token from recall.my_attempts order by at desc,token desc limit 5) a join recall.questions q on q.id=a.question
 ), last_run as (select (array_agg(chapter order by i))[1] chapter,(array_agg(concept_key order by i))[1] concept,
 count(*)=5 and count(distinct chapter)=1 chapter_run,
 count(*) filter(where i<=2)=2 and count(distinct concept_key) filter(where i<=2)=1 and count(concept_key) filter(where i<=2)=2 concept_run from history),
 coverage as (select q.chapter,count(*) seen,count(*) filter(where p.consecutive_correct=0) weak
 from recall.my_progress p join recall.visible_questions q on q.id=p.question group by q.chapter),
 eligible as (
 select q.id,q.chapter,q.concept_key,q.shuffle_key,q.kind,c.weightage,p.due,p.strength,p.consecutive_correct,p.last_wrong_at,c.total,coalesce(v.seen,0) seen,coalesce(v.weak,0) weak
 from recall.visible_sizes c left join coverage v using(chapter)
 join recall.visible_questions q on q.chapter=c.chapter left join recall.my_progress p on p.question=q.id
 where (not paperless_only or q.paperless) and (scope='all' or (scope='subject' and c.subject=item) or (scope in ('chapter','revision','fresh') and q.chapter=item)
 or (scope='question' and q.id=item) or (scope='deck' and q.deck=item))
 ), missed as (select question from recall.my_attempts where not correct and at>=now()-interval '60 days' group by question having count(*)>=3),
 ranked as (select a.*,m.question is not null and a.consecutive_correct<3 stubborn,
 case when a.consecutive_correct=0 and a.last_wrong_at>=now()-interval '24 hours' then 0
 when (preference='new' and a.due is null) or (preference='wrong' and a.consecutive_correct=0) or (preference='correct' and a.consecutive_correct>0) then 1
 when a.due is not null then 2 else 3 end tier from eligible a left join missed m on m.question=a.id
 where (a.due<=now() and scope<>'fresh') or (a.due is null and scope<>'revision')),
 pick as (select a.id from ranked a cross join last_run h order by tier,
 case when tier=0 then stubborn end desc nulls last,
 case when tier=0 then due end,
 coalesce(h.chapter_run and a.chapter=h.chapter and scope in ('subject','all'),false),
 coalesce(h.concept_run and a.concept_key=h.concept,false),
 case when final_revision then stubborn end desc nulls last,case when final_revision then strength end nulls last,
 (due is null and seen>0 and seen<total*0.6) desc,case when due is null or final_revision then coalesce(nullif(weightage,0),1) end desc,
 case when due is null then weak::numeric/greatest(seen,1) end desc,
 coalesce(a.concept_key=h.concept,false),due,case when due is null then case a.kind when 'conceptual' then 0 when 'mental' then 1 when 'written' then 2 else 1 end end,a.shuffle_key limit 1)
 select jsonb_build_object('id',q.id,'chapter',q.chapter,'prompt',q.prompt,'choices',q.choices,'figure',q.figure) from pick join recall.questions q using(id));
end $$;
create or replace function public.recall_chapter_plan(minutes int,cid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=auth.uid(); pace int; samples int; capacity int; cards jsonb;
begin
 perform recall.require_access();
 if minutes is null or minutes not between 5 and 60 then raise exception 'Choose 5 to 60 minutes';end if;
 select count(*),round(percentile_cont(0.5) within group(order by seconds))::int into samples,pace from
 (select a.seconds from recall.my_attempts a join recall.visible_questions q on q.id=a.question
 where a.user_id=u and seconds is not null order by at desc limit 40)t;
 pace:=case when samples<5 then 90 else greatest(25,least(600,pace+15)) end;
 capacity:=minutes*60/pace;
 with pool as (
 select q.id,q.chapter,q.concept_key,p.due,coalesce(p.stubborn,false) stubborn,coalesce(nullif(c.weightage,0),1) weight,
 case when p.question is null then 'new' when p.stubborn then 'repeat' else 'review' end kind
 from recall.visible_questions q join recall.chapters c on c.id=q.chapter left join recall.freshness p on p.question=q.id
 where q.chapter=cid and (p.question is null or p.due<=now())), ranked as (
 select *,row_number() over(partition by (due is null) order by stubborn desc,weight desc,due,id) i from pool),
 mixed as (select *,case when due is null then i*5 else i+(i-1)/4 end pos from ranked),
 diverse as (select *,row_number() over(partition by coalesce(concept_key,id::text) order by pos,id) turn from mixed)
 select coalesce(jsonb_agg(to_jsonb(x)-'turn'-'pos' order by turn,pos,id),'[]') into cards from
 (select id,chapter,kind,turn,pos from diverse where concept_key is null or turn<=2 order by turn,pos,id limit capacity)x;
 return jsonb_build_object('cards',cards,'minutes',minutes,'seconds',pace,'samples',samples,'exam',recall.current_exam());
end $$;
create or replace function public.recall_chapter_short(mode text,quantity int,cid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare cards jsonb;
begin perform recall.require_access();
 if mode is null or mode not in ('rescue','quick') or quantity is null or quantity not between 1 and 10 then raise exception 'Choose 1–10 cards';end if;
 with candidates as (select f.question id,f.chapter,f.concept_key,f.answered_at,f.due,f.stubborn,coalesce(nullif(c.weightage,0),1) w
 from recall.freshness f join recall.chapters c on c.id=f.chapter where f.chapter=cid and (f.due<=now() or (mode='rescue' and f.consecutive_correct>0 and f.fraction<=0.25))
 union all select q.id,q.chapter,q.concept_key,null,null,false,coalesce(nullif(c.weightage,0),1) from recall.visible_questions q join recall.chapters c on c.id=q.chapter
 where q.chapter=cid and mode='quick' and not exists(select from recall.my_progress p where p.question=q.id)),
 numbered as (select *,row_number() over(partition by coalesce(concept_key,id::text) order by stubborn desc,due,w desc,id) turn from candidates),
 chosen as (select * from numbered where concept_key is null or turn<=2 order by turn,stubborn desc,due,w desc,id limit quantity)
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'chapter',chapter,'answered_at',answered_at,'early',due>now()) order by turn,stubborn desc,due,w desc,id),'[]') into cards from chosen;
 return jsonb_build_object('cards',cards,'minutes',15,'exam',recall.current_exam(),'mode',mode);
end $$;
create or replace function public.recall_bootstrap(zone_name text) returns jsonb language plpgsql security definer set search_path='' as $$
declare board jsonb;
begin perform recall.require_access();perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text,0));
 update recall.quizzes set finished=true,finished_at=deadline where user_id=auth.uid() and not finished and deadline<=now();
 board:=public.recall_dashboard();
 board:=jsonb_set(board,'{groups}',coalesce((select jsonb_agg(jsonb_build_array(g->'subject',g->'chapter',g->'total',g->'seen',g->'learned',g->'ready',g->'missed')) from jsonb_array_elements(board->'groups')g),'[]'));
 return jsonb_build_object('weekly',public.recall_week_data(zone_name),'dashboard',board,'tools',public.recall_tools(),
 'goal',public.recall_goal(zone_name),'garden',public.recall_garden());end $$;
revoke all on function public.recall_topic_marks(uuid,numeric),public.recall_study_preference(uuid,int,int),public.recall_import_outline(jsonb,uuid),public.recall_week_data(text),public.recall_syllabus_edit(text,uuid,uuid),public.recall_chapter_plan(int,uuid),public.recall_chapter_short(text,int,uuid) from public,anon;
grant execute on function public.recall_topic_marks(uuid,numeric),public.recall_study_preference(uuid,int,int),public.recall_import_outline(jsonb,uuid),public.recall_week_data(text),public.recall_syllabus_edit(text,uuid,uuid),public.recall_chapter_plan(int,uuid),public.recall_chapter_short(text,int,uuid) to authenticated;
commit;
