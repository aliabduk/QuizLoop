#!/usr/bin/env bash
# Run on a disposable local PostgreSQL installation with createdb privileges.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
baseline=${1:?Supply the original V6 supabase/setup.sql path}
db="quiz_loop_check_${BASHPID}"
createdb "$db"
trap 'dropdb --if-exists "$db"' EXIT
sql=(psql -X --set ON_ERROR_STOP=on --dbname "$db")
# Existing Supabase roles are reused. Plain local clusters must provide these roles.
"${sql[@]}" <<'SQL'
create schema auth;
create table auth.users(id uuid primary key,email text,created_at timestamptz default now());
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
SQL
"${sql[@]}" -f "$baseline" >/dev/null
"${sql[@]}" <<'SQL'
insert into auth.users(id,email) select md5('user'||i)::uuid,'test'||i||'@example.invalid' from generate_series(1,50)i;
insert into recall.exams values(md5('exam')::uuid,'Benchmark');
insert into recall.subjects select md5('sub'||i)::uuid,'Subject '||i from generate_series(0,9)i;
insert into recall.chapters(id,subject,name) select md5('ch'||i)::uuid,md5('sub'||(i%10))::uuid,'Chapter '||i from generate_series(0,99)i;
insert into recall.exam_subjects select md5('exam')::uuid,id from recall.subjects;
insert into recall.learner_exams select id,md5('exam')::uuid from auth.users;
insert into recall.approved_users select id from auth.users;
insert into recall.questions(id,chapter,prompt,choices,answer)
select md5('q'||i)::uuid,md5('ch'||(i%100))::uuid,'Practice question '||i,'{"a":"First","b":"Second"}','a' from generate_series(1,20000)i;
insert into recall.progress(user_id,question,stage,due) select md5('user'||u)::uuid,md5('q'||(i+u*100))::uuid,i%7,now()+((i%9)-4)*interval '1 day'
from generate_series(1,50)u cross join generate_series(1,600)i;
insert into recall.attempts(user_id,token,question,choice,correct,at,seconds)
select p.user_id,gen_random_uuid(),p.question,case when p.stage=0 then 'b' else 'a' end,p.stage<>0,
now()-i*interval '1 day'-mod(abs(hashtext(p.question::text)::bigint),60000)*interval '1 second',30+i
from recall.progress p cross join generate_series(1,3)i;
analyze;
SQL
measure(){
  "${sql[@]}" <<'SQL'
select set_config('request.jwt.claim.sub',md5('user1')::uuid::text,false);
-- Enable the nested plans when the local postgres installation provides auto_explain.
do $$ begin
 begin load 'auto_explain'; perform set_config('auto_explain.log_min_duration','0',false);
 perform set_config('auto_explain.log_nested_statements','on',false);
 perform set_config('auto_explain.log_analyze','on',false);
 perform set_config('auto_explain.log_buffers','on',false);
 perform set_config('auto_explain.log_level','notice',false);
 exception when insufficient_privilege or undefined_file then raise notice 'Nested plans unavailable';end;
end $$;
explain(analyze,buffers) select public.recall_next('all',null,current_date::timestamptz);
explain(analyze,buffers) select public.recall_dashboard();
explain(analyze,buffers) select public.recall_plan(10);
explain(analyze,buffers) select public.recall_learning_report('Asia/Kolkata');
SQL
}
echo 'V6 baseline'
measure
"${sql[@]}" -f "$root/supabase/upgrade_quiz_loop.sql" >/dev/null
"${sql[@]}" -f "$root/supabase/upgrade_quiz_loop.sql" >/dev/null
"${sql[@]}" -c 'analyze'
echo 'Updated scheduler'
measure
"${sql[@]}" -f "$root/tests/scheduling.sql"
# Check the fresh schema in a separate new database.
fresh="${db}_fresh"
createdb "$fresh"
trap 'dropdb --if-exists "$db"; dropdb --if-exists "$fresh"' EXIT
pg_dump --schema=auth --schema-only "$db" | psql -X -v ON_ERROR_STOP=1 -d "$fresh" >/dev/null
psql -X -v ON_ERROR_STOP=1 -d "$fresh" -f "$root/supabase/setup.sql" >/dev/null
psql -X -v ON_ERROR_STOP=1 -d "$fresh" -f "$root/supabase/setup.sql" >/dev/null
