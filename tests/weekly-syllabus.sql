-- Run in a disposable Supabase database after setup.sql. The fixture rolls back.
begin;
do $$
declare u uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); c uuid; t uuid; q uuid:=gen_random_uuid(); z uuid:=gen_random_uuid(); outline jsonb;
begin
 insert into auth.users(id,email) values(u,u||'@example.invalid');
 insert into recall.super_admin(singleton,user_id) values(true,u) on conflict(singleton) do update set user_id=excluded.user_id;
 insert into recall.exams values(e,'Syllabus fixture '||e);
 insert into recall.learner_exams values(u,e);
 perform set_config('request.jwt.claim.sub',u::text,true);
 outline:=jsonb_build_array(jsonb_build_object('subject','Syllabus '||e,'chapter','LP','topic','Duality','marks',6));
 perform public.recall_import_outline(outline,e);
 perform public.recall_import_outline(outline,e);
 select v.chapter,v.id into strict c,t from recall.visible_outline v where audience=e;
 if (select count(*) from recall.decks where chapter=c)<>1 then raise exception 'Duplicate or missing deck'; end if;
 perform public.recall_study_preference(t,5,null);
 perform public.recall_syllabus_edit('read',c,t);
 perform public.recall_syllabus_edit('pin',c);
 if not exists(select from jsonb_array_elements(public.recall_week_data('UTC')->'topics') x where x->>'id'=t::text and x->>'read'='true' and x->>'difficulty'='5' and x->>'marks'='6') then raise exception 'Outline state mismatch';end if;
 insert into recall.questions(id,chapter,prompt,choices,answer,concept,exam) values(q,c,'Fixture','{"a":"Yes","b":"No"}','a','Duality',e);
 if (public.recall_next('fresh',c,now())->>'id')::uuid is distinct from q then raise exception 'Fresh deck scope';end if;
 insert into recall.quizzes(user_id,id,deadline,cards,picks,finished,exam,started_at)
 values(u,z,now()+interval '1 hour',jsonb_build_array(jsonb_build_object('id',q,'answer','a','choices',jsonb_build_object('a','Yes','b','No'))),jsonb_build_object(q::text,'b'),false,e,now());
 update recall.quizzes set finished=true,finished_at=now() where user_id=u and id=z;
 perform recall.record_quiz(r) from recall.quizzes r where r.user_id=u and r.id=z;
 if (select count(*) from recall.my_attempts where question=q)<>1 or not exists(select from recall.my_progress where question=q and lapses=1) then raise exception 'Quiz was lost or counted twice';end if;
 if public.recall_next('fresh',c,now()) is not null then raise exception 'Quiz answer returned to fresh pool';end if;
end $$;
rollback;
