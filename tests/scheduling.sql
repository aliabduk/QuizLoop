-- Assertions against the disposable benchmark fixture. Test edits roll back.
begin;
select set_config('request.jwt.claim.sub',md5('user1')::uuid::text,true);
do $$
declare q uuid:=md5('q201')::uuid;u uuid:=auth.uid();e uuid:=recall.exam_key();token uuid:=gen_random_uuid();p recall.progress;deadline timestamptz;
 t jsonb; cid uuid; before_n int; target_q uuid:=md5('q19999')::uuid;
begin
 if (select count(*) from recall.questions)<>20000 or (select count(*) from recall.attempts)<>90000
 or (select count(*) from recall.progress)<>30000 then raise exception 'Legacy record count mismatch';end if;
 update recall.progress set stage=5,strength=5,consecutive_correct=5,due=now()-interval '1 second' where user_id=u and exam_key=e and question=q;
 delete from recall.attempts where user_id=u and question=q and not correct;
 perform public.recall_timed_answer(q,'b',token,20);
 select * into strict p from recall.my_progress where question=q;
 if p.stage<>3 or p.consecutive_correct<>0 or p.due not between now()+interval '10 minutes' and now()+interval '20 minutes' then raise exception 'Stage-5 lapse';end if;
 deadline:=p.due;
 perform public.recall_timed_answer(q,'b',token,50);
 if (select due from recall.my_progress where question=q)<>deadline then raise exception 'Retry changed due';end if;
 update recall.my_progress set due=now()-interval '1 second',normal_due=now()-interval '1 second' where question=q;
 if (public.recall_next('all',null,current_date::timestamptz)->>'id')::uuid is distinct from q then raise exception 'Pending lapse priority';end if;
 select chapter into cid from recall.questions where id=q;
 insert into recall.attempts(user_id,question,token,choice,correct,seconds,at)
 select u,q,gen_random_uuid(),'a',true,20,now()-i*interval '1 second' from generate_series(1,40)i;
 perform public.recall_timed_answer(q,'a',gen_random_uuid(),60);
 if (select strength from recall.my_progress where question=q)<>3.5 then raise exception 'Hesitant correct';end if;
 update recall.my_progress set due=now()+interval '50 days',normal_due=now()+interval '50 days' where question=q;
 perform public.recall_set_exam_date(current_date+30);
 if (select due from recall.my_progress where question=q)>now()+interval '12 days' then raise exception 'Exam cap';end if;
 perform public.recall_set_exam_date(null);
 if (select due is distinct from normal_due from recall.my_progress where question=q) then raise exception 'Clear cap';end if;
 update recall.questions set kind='written' where chapter=cid;
 update recall.questions set kind='conceptual' where id=target_q;
 select chapter into cid from recall.questions where id=target_q;
 update recall.questions set kind='written' where chapter=cid and id<>target_q;
 t:=public.recall_next('paperless_chapter',cid,current_date::timestamptz);
 if (t->>'id')::uuid is distinct from target_q then raise exception 'Paperless scope';end if;
 if recall.paperless_question(null,'Calculate the shaft diameter.','{"a":"10","b":"20"}') or
 not recall.paperless_question(null,'Which property is intensive?','{"a":"Pressure","b":"Volume"}') then raise exception 'Legacy classification';end if;
 perform public.recall_goal('UTC');perform public.recall_goal('UTC');
 if (select count(*) from recall.readiness_daily where user_id=u and exam=e and day=current_date)<>1 then raise exception 'Daily snapshot';end if;
 insert into recall.exams values(md5('other')::uuid,'Other');
 insert into recall.exam_subjects select md5('other')::uuid,id from recall.subjects;
 insert into recall.learner_exams values(u,md5('other')::uuid);
 insert into recall.exam_accounts(user_id,enrolled) values(u,md5('other')::uuid) on conflict(user_id) do update set enrolled=excluded.enrolled;
 if exists(select from recall.my_progress) or exists(select from recall.my_attempts) then raise exception 'Cross-exam history';end if;
 if has_function_privilege('anon','public.recall_goal(text)','execute') then raise exception 'Anonymous goal access';end if;
end $$;
rollback;
