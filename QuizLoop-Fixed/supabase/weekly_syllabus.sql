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
