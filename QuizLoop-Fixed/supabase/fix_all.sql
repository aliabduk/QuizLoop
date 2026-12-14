-- Quiz Loop Complete Fix Migration (Idempotent & Safe for Production)
-- Fixes:
-- 1. BUG 3: Qualifies recall_catalogue.kind to eliminate 'column reference "kind" is ambiguous' during chapter moves/merges.
-- 2. BUG 4 & Import Alignment: Ensures recall_import and recall_import_outline always populate recall.decks (supporting optional 'deck' column or defaulting to chapter name), backfills NULL decks, and includes deck in recall_export_questions.
-- 3. Quiz Mode Chapter Filter: Enhances recall_quiz to optionally filter by chapter UUIDs (chapters uuid[] DEFAULT NULL) while preserving full backward compatibility.

begin;

-- A. Fix BUG 3: public.recall_catalogue ambiguous "kind" reference
create or replace function public.recall_catalogue(
  op text,
  kind text,
  sources uuid[],
  dest uuid,
  topic_name text default null::text
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  source_id uuid;
  destination_subject uuid;
  topic uuid;
  tbl text;
  found_count int;
begin
  if not recall.is_owner() then
    raise exception 'Super admin required';
  end if;

  lock table recall.subjects, recall.chapters, recall.decks, recall.questions in share row exclusive mode;

  tbl := case recall_catalogue.kind
    when 'subject' then 'subjects'
    when 'chapter' then 'chapters'
  end;

  if tbl is null or coalesce(cardinality(sources), 0) = 0 then
    raise exception 'Select catalogue items';
  end if;

  execute format('select count(*) from recall.%I where id = any($1)', tbl)
    into found_count
    using sources;

  if found_count <> cardinality(sources) then
    raise exception 'Selection has changed. Refresh the catalogue.';
  end if;

  if op = 'merge' then
    execute format('select count(*) from recall.%I where id = $1', tbl)
      into found_count
      using dest;
    if found_count <> 1 then
      raise exception 'Choose a destination';
    end if;
    foreach source_id in array sources loop
      if source_id <> dest then
        perform recall.merge_node(recall_catalogue.kind, source_id, dest);
      end if;
    end loop;
  elsif op = 'move' and recall_catalogue.kind = 'chapter' then
    select id into strict destination_subject
    from recall.subjects
    where id = dest;

    update recall.chapters
    set subject = dest
    where id = any(sources);
  else
    raise exception 'Invalid catalogue action';
  end if;

  if recall_catalogue.kind in ('chapter', 'deck') then
    if exists (
      select 1
      from recall.questions q
      join recall.chapters c on c.id = q.chapter
      where q.exam is not null
        and (
          case when op = 'merge' then
            (recall_catalogue.kind = 'deck' and q.deck = dest)
            or (recall_catalogue.kind = 'chapter' and q.chapter = dest)
          else
            (recall_catalogue.kind = 'deck' and q.deck = any(sources))
            or (recall_catalogue.kind = 'chapter' and q.chapter = any(sources))
          end
        )
        and not exists (
          select 1
          from recall.exam_subjects m
          where m.subject = c.subject
            and m.exam = q.exam
        )
    ) then
      raise exception 'Map the destination subject to the exams used by these questions first';
    end if;
  end if;

exception
  when unique_violation then
    raise exception 'A name or question already exists in the destination. The entire change was rolled back.';
end;
$function$;

-- B. Align Syllabus Import: optional 'deck' column (defaults to chapter name), preserves marks & existing IDs
create or replace function public.recall_import_outline(items jsonb, target_exam uuid)
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare
  r jsonb;
  sid uuid;
  cid uuid;
  s text;
  c text;
  d text;
  t text;
  owner_user boolean := recall.is_owner();
begin
  perform recall.require_access();
  if not owner_user and (not recall.is_exam_admin() or target_exam is distinct from recall.current_exam()) then
    raise exception 'Administrator access to this exam required';
  end if;
  if target_exam is not null and not exists(select from recall.exams where id = target_exam) then
    raise exception 'Exam unavailable';
  end if;
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) not between 1 and 5000 then
    raise exception 'Upload 1 to 5000 syllabus rows';
  end if;

  for r in select value from jsonb_array_elements(items) order by value->>'subject', value->>'chapter' loop
    s := btrim(r->>'subject');
    c := btrim(r->>'chapter');
    d := coalesce(nullif(btrim(r->>'deck'), ''), c);
    t := coalesce(nullif(btrim(r->>'topic'), ''), c);

    if coalesce(length(s), 0) not between 1 and 120
       or coalesce(length(c), 0) not between 1 and 120
       or length(d) > 120
       or length(t) > 120 then
      raise exception 'Subject, chapter, deck and topic names must fit within 120 characters';
    end if;

    if owner_user then
      insert into recall.subjects(name) values (s)
      on conflict(name) do update set name = excluded.name returning id into sid;
      if target_exam is not null then
        insert into recall.exam_subjects(exam, subject) values (target_exam, sid) on conflict do nothing;
      end if;
    else
      select id into sid from recall.visible_subjects where name = s;
      if sid is null then
        raise exception 'Subject % must first be assigned to your exam', s;
      end if;
      if exists(select from recall.exam_subjects where subject = sid and exam <> target_exam)
         and not exists(select from recall.chapters where subject = sid and name = c) then
        raise exception 'Super admin must create % in this shared subject', c;
      end if;
    end if;

    insert into recall.chapters(subject, name) values (sid, c)
    on conflict(subject, name) do update set name = excluded.name returning id into cid;

    insert into recall.decks(chapter, name) values (cid, d)
    on conflict(chapter, name) do nothing;

    insert into recall.outline_topics(chapter, audience, label, marks)
    values (cid, coalesce(target_exam, '00000000-0000-0000-0000-000000000000'::uuid), t, (r->>'marks')::numeric)
    on conflict(chapter, audience, label_key)
    do update set marks = coalesce(excluded.marks, recall.outline_topics.marks);
  end loop;

  return jsonb_array_length(items);
end;
$function$;

-- C. Align Question Import: always upserts deck (optional 'deck' or defaults to chapter name) & populates questions.deck
create or replace function public.recall_import(items jsonb)
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare
  owner boolean := recall.is_owner();
  current_id uuid := recall.current_exam();
  shared boolean;
  fig jsonb;
  solution jsonb;
  r jsonb;
  sid uuid;
  cid uuid;
  did uuid;
  deck_name text;
  opts jsonb;
  keyid text;
  a jsonb;
  oid text;
  added int := 0;
  countrow int;
  val text;
begin
  if not owner and not recall.is_exam_admin() then
    raise exception 'Administrator access required';
  end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) > 1000 then
    raise exception 'Use up to 1000 rows per import';
  end if;

  for r in select value from jsonb_array_elements(items) loop
    if coalesce(trim(r->>'subject'), '') = '' then
      raise exception 'Subject required';
    end if;

    if owner then
      insert into recall.subjects(name) values (trim(r->>'subject'))
      on conflict(name) do update set name = excluded.name returning id into sid;
    else
      if (r->>'exam')::uuid is distinct from current_id then
        raise exception 'Active exam changed. Reload the page before adding questions';
      end if;
      select id into sid from recall.visible_subjects where name = trim(r->>'subject');
      if sid is null then
        raise exception 'Choose a subject mapped to the selected exam';
      end if;
      select exists(select from recall.exam_subjects where subject = sid and exam <> current_id) into shared;
      if shared and not exists(select from recall.chapters where subject = sid and name = trim(r->>'chapter')) then
        raise exception 'Ask the super admin to create the chapter for this shared subject';
      end if;
    end if;

    if owner and r->>'exam' is not null
       and not exists(select from recall.exam_subjects where subject = sid and exam = (r->>'exam')::uuid) then
      raise exception 'Map this subject to the selected exam before importing questions';
    end if;

    if coalesce(trim(r->>'chapter'), '') = '' then
      continue;
    end if;

    insert into recall.chapters(subject, name) values (sid, trim(r->>'chapter'))
    on conflict(subject, name) do update set name = excluded.name returning id into cid;

    deck_name := coalesce(nullif(btrim(r->>'deck'), ''), btrim(r->>'chapter'));
    insert into recall.decks(chapter, name) values (cid, deck_name)
    on conflict(chapter, name) do update set name = excluded.name returning id into did;

    if coalesce(trim(r->>'prompt'), '') = '' then
      continue;
    end if;

    a := r->'options';
    if a is null or jsonb_typeof(a) <> 'array' or jsonb_array_length(a) not between 2 and 4 then
      raise exception 'Provide two to four answers';
    end if;
    if (select count(distinct lower(trim(value))) from jsonb_array_elements_text(a)) <> jsonb_array_length(a) then
      raise exception 'Options must be distinct';
    end if;

    opts := '{}';
    keyid := null;
    for val in select value from jsonb_array_elements_text(a) loop
      if coalesce(trim(val), '') = '' then
        raise exception 'Empty option';
      end if;
      oid := gen_random_uuid()::text;
      keyid := coalesce(keyid, oid);
      opts := opts || jsonb_build_object(oid, trim(val));
    end loop;

    fig := recall.store_figure(r->'figure');
    solution := recall.store_figure(r->'solution_figure');

    if exists(
      select from recall.questions q
      where q.chapter = cid
        and md5(q.prompt) = md5(trim(r->>'prompt'))
        and q.prompt = trim(r->>'prompt')
        and q.exam is not distinct from (case when owner then (r->>'exam')::uuid else current_id end)
    ) then
      update recall.questions q
      set deck = coalesce(q.deck, did),
          kind = coalesce(q.kind, nullif(r->>'kind', '')),
          concept = coalesce(q.concept, nullif(trim(r->>'concept'), ''))
      where q.chapter = cid
        and md5(q.prompt) = md5(trim(r->>'prompt'))
        and q.prompt = trim(r->>'prompt')
        and q.exam is not distinct from (case when owner then (r->>'exam')::uuid else current_id end)
        and (
          (q.deck is null and did is not null)
          or (q.concept is null and nullif(trim(r->>'concept'), '') is not null)
          or (q.kind is null and nullif(r->>'kind', '') is not null)
        );
      continue;
    end if;

    insert into recall.questions(exam, chapter, deck, prompt, choices, answer, explanation, figure, solution_figure, concept, kind)
    values (
      case when owner then (r->>'exam')::uuid else current_id end,
      cid,
      did,
      trim(r->>'prompt'),
      opts,
      keyid,
      coalesce(r->>'explanation', ''),
      fig,
      solution,
      nullif(trim(r->>'concept'), ''),
      nullif(r->>'kind', '')
    );
    get diagnostics countrow = row_count;
    added := added + countrow;
  end loop;

  return added;
end;
$function$;

-- D. Backfill any existing questions where deck IS NULL
insert into recall.decks (chapter, name)
select distinct c.id, c.name
from recall.questions q
join recall.chapters c on c.id = q.chapter
where q.deck is null
on conflict (chapter, name) do nothing;

update recall.questions q
set deck = d.id
from recall.chapters c
join recall.decks d on d.chapter = c.id and d.name = c.name
where q.chapter = c.id
  and q.deck is null;

-- E. Include deck name in question exports
create or replace function public.recall_export_questions(after_id uuid default null::uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $function$
begin
  if not recall.is_owner() then
    raise exception 'Super admin required';
  end if;
  return coalesce((
    select jsonb_agg(to_jsonb(rows) order by id)
    from (
      select q.id,
             s.name as subject,
             c.name as chapter,
             d.name as deck,
             q.concept,
             q.kind,
             q.prompt,
             q.explanation,
             q.figure,
             q.solution_figure,
             e.name as exam,
             jsonb_build_array(q.choices->>q.answer) || coalesce((
               select jsonb_agg(value order by key)
               from jsonb_each_text(q.choices)
               where key <> q.answer
             ), '[]'::jsonb) as options
      from recall.questions q
      join recall.chapters c on c.id = q.chapter
      join recall.subjects s on s.id = c.subject
      left join recall.decks d on d.id = q.deck
      left join recall.exams e on e.id = q.exam
      where after_id is null or q.id > after_id
      order by q.id
      limit 500
    ) rows
  ), '[]'::jsonb);
end;
$function$;

-- F. Enhance recall_quiz to optionally filter by chapters (backward-compatible default NULL)
drop function if exists public.recall_quiz(text, uuid, uuid[], integer, integer, text, text);
create or replace function public.recall_quiz(
  op text,
  run_id uuid default null::uuid,
  subjects uuid[] default null::uuid[],
  quantity integer default null::integer,
  minutes integer default null::integer,
  qid text default null::text,
  picked text default null::text,
  chapters uuid[] default null::uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  u uuid := auth.uid();
  quiz recall.quizzes;
  bank jsonb;
  card jsonb;
  t timestamptz;
begin
  perform recall.require_access();
  perform pg_advisory_xact_lock(hashtextextended(u::text, 0));
  t := clock_timestamp();
  select * into quiz from recall.quizzes
  where user_id = u and (exam is not distinct from recall.current_exam() or started_at is null)
  order by started_at desc nulls last limit 1;

  if not recall.is_owner() and exists(
    select from jsonb_array_elements(quiz.cards) cardrow
    where not exists (select from recall.visible_questions v where v.id = (cardrow->>'id')::uuid)
  ) then
    quiz := null;
  end if;

  if op = 'start' and quiz.id is distinct from run_id then
    if quiz.id is not null and quiz.deadline > t and not quiz.finished then
      raise exception 'Resume the current quiz first';
    end if;
    if run_id is null
       or coalesce(quantity, 0) not between 1 and 100
       or coalesce(minutes, 0) not between 1 and 180
       or (coalesce(cardinality(subjects), 0) = 0 and coalesce(cardinality(chapters), 0) = 0) then
      raise exception 'Choose subjects or chapters, 1–100 questions and 1–180 minutes';
    end if;

    select jsonb_agg(to_jsonb(z)-'position'-'concept_rank'-'subject' order by random()) into bank
    from (
      select * from (
        select q.id, q.prompt, q.choices, q.answer, q.revision, q.explanation, q.figure, q.solution_figure,
               c.name chapter_name, c.subject,
               row_number() over(partition by coalesce(q.concept_key, q.id::text) order by random()) concept_rank,
               row_number() over(partition by c.subject order by random()) position
        from recall.visible_questions q
        join recall.visible_chapters c on c.id = q.chapter
        where (coalesce(cardinality(chapters), 0) > 0 and c.id = any(chapters))
           or (coalesce(cardinality(chapters), 0) = 0 and c.subject = any(subjects))
      ) candidates
      where concept_rank <= greatest(2, ceil(quantity * 0.25))
      order by position, random()
      limit quantity
    ) z;

    if coalesce(jsonb_array_length(bank), 0) <> quantity then
      raise exception 'Too few distinct questions or concepts. Choose more subjects/chapters or a shorter quiz';
    end if;

    insert into recall.quizzes(user_id, id, deadline, cards, picks, finished, started_at, exam)
    values (u, run_id, t + make_interval(mins => minutes), bank, '{}', false, t, recall.current_exam())
    returning * into quiz;
  elsif op not in ('state', 'start', 'pick', 'finish') then
    raise exception 'Unknown quiz action';
  end if;

  if quiz.id is null then
    return null;
  end if;
  if op in ('pick', 'finish') and quiz.id is distinct from run_id then
    raise exception 'Quiz has changed. Reload.';
  end if;
  if op = 'pick' and quiz.deadline > t and not quiz.finished then
    select value into strict card from jsonb_array_elements(quiz.cards) where value->>'id' = qid;
    if not coalesce((card->'choices') ? picked, false) then
      raise exception 'Invalid answer';
    end if;
    quiz.picks := quiz.picks || jsonb_build_object(qid, picked);
    update recall.quizzes set picks = quiz.picks where user_id = u and id = quiz.id;
  end if;
  if op = 'finish' or quiz.deadline <= t then
    if not quiz.finished then
      update recall.quizzes set finished = true, finished_at = least(t, deadline) where user_id = u and id = quiz.id;
    end if;
    quiz.finished := true;
  end if;
  if quiz.finished then
    quiz.cards := recall.graded_cards(quiz.cards);
  end if;
  return jsonb_build_object(
    'id', quiz.id,
    'deadline', quiz.deadline,
    'now', t,
    'finished', quiz.finished,
    'picks', quiz.picks,
    'cards', (
      select jsonb_agg(
        case when quiz.finished then value else value-'answer'-'explanation'-'solution_figure' end
        order by ord
      )
      from jsonb_array_elements(quiz.cards) with ordinality a(value, ord)
    )
  );
end;
$function$;

revoke all on function public.recall_quiz(text, uuid, uuid[], integer, integer, text, text, uuid[]) from public, anon;
grant execute on function public.recall_quiz(text, uuid, uuid[], integer, integer, text, text, uuid[]) to authenticated;

commit;
