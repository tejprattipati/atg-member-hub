begin;
create table if not exists atg_private.quizzes(id uuid primary key default gen_random_uuid(),title text not null,description text,semester text not null,cohort text not null default 'freshman' check(cohort in ('freshman','sophomore')),event_id uuid references atg_private.events(id),opens_at timestamptz not null,closes_at timestamptz not null,duration_minutes int not null check(duration_minutes between 1 and 180),strike_below numeric check(strike_below between 0 and 100),published boolean not null default false,created_by uuid not null references atg_private.members(id),created_at timestamptz not null default now(),check(closes_at>opens_at));
create table if not exists atg_private.quiz_questions(id uuid primary key default gen_random_uuid(),quiz_id uuid not null references atg_private.quizzes(id),position int not null,prompt text not null,options jsonb not null,correct_index int not null,points int not null default 1 check(points between 1 and 100),unique(quiz_id,position));
create table if not exists atg_private.quiz_attempts(id uuid primary key default gen_random_uuid(),quiz_id uuid not null references atg_private.quizzes(id),member_id uuid not null references atg_private.members(id),started_at timestamptz not null default now(),expires_at timestamptz not null,answers jsonb not null default '{}'::jsonb,submitted_at timestamptz,earned_points int,total_points int,score numeric,strike_below numeric,unique(quiz_id,member_id));
alter table atg_private.quizzes enable row level security;alter table atg_private.quiz_questions enable row level security;alter table atg_private.quiz_attempts enable row level security;
revoke all on atg_private.quizzes,atg_private.quiz_questions,atg_private.quiz_attempts from public,anon,authenticated;

create or replace function atg_private.quiz_allowed(quiz_input uuid) returns boolean language sql stable security definer set search_path='' as $$
select exists(select 1 from atg_private.quizzes q where q.id=quiz_input and (atg_private.is_education_manager() or (q.published and atg_private.standing_for(atg_private.current_member_id(),q.semester)=q.cohort)))
$$;
revoke all on function atg_private.quiz_allowed(uuid) from public,anon,authenticated;

create or replace function atg_private.grade_quiz(attempt_input uuid) returns void language plpgsql security definer set search_path='' as $$
declare a atg_private.quiz_attempts%rowtype;q atg_private.quizzes%rowtype;earned int;total int;score_value numeric;begin
select * into a from atg_private.quiz_attempts where id=attempt_input for update;if not found or a.submitted_at is not null then return;end if;
select * into q from atg_private.quizzes where id=a.quiz_id;
select coalesce(sum(points) filter(where (a.answers->>id::text)=correct_index::text),0),coalesce(sum(points),0) into earned,total from atg_private.quiz_questions where quiz_id=q.id;
score_value:=round(earned::numeric*100/nullif(total,0),2);
update atg_private.quiz_attempts set submitted_at=now(),earned_points=earned,total_points=total,score=score_value where id=a.id;
if a.strike_below is not null and score_value<a.strike_below and atg_private.standing_for(a.member_id,q.semester) in ('freshman','sophomore') and not exists(select 1 from atg_private.education_managers where member_id=a.member_id) then
insert into atg_private.manual_strikes(member_id,semester,category,reason,recorded_by,source_kind,source_id) values(a.member_id,q.semester,'membership','Required education quiz score below the assigned threshold.',q.created_by,'quiz',a.id) on conflict do nothing;
end if;
end $$;
revoke all on function atg_private.grade_quiz(uuid) from public,anon,authenticated;

create or replace function public.atg_ops_access(semester_input text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();begin if me is null then raise exception 'Member access required';end if;
return jsonb_build_object('org_manager',atg_private.is_org_manager(),'education_manager',atg_private.is_education_manager(),'education_visible',atg_private.is_education_manager() or atg_private.standing_for(me,semester_input)='freshman' or exists(select 1 from atg_private.quizzes where semester=semester_input and published and cohort=atg_private.standing_for(me,semester_input)));end $$;

create or replace function public.atg_save_quiz(quiz_input uuid,details_input jsonb,questions_input jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();qid uuid:=coalesce(quiz_input,gen_random_uuid());entry jsonb;pos int:=0;correct int;pts int;begin
if not atg_private.is_education_manager() then raise exception 'Education manager access required';end if;
if length(trim(coalesce(details_input->>'title',''))) not between 1 and 150 or (details_input->>'semester') !~ '^(Winter|Summer|Fall) [0-9]{4}$' or (details_input->>'cohort') not in ('freshman','sophomore') or jsonb_typeof(questions_input) is distinct from 'array' or jsonb_array_length(questions_input) not between 1 and 50 then raise exception 'Check the quiz title, class, semester and questions';end if;
if quiz_input is not null then perform 1 from atg_private.quizzes where id=qid for update;if not found then raise exception 'Quiz not found';end if;end if;
if exists(select 1 from atg_private.quiz_attempts where quiz_id=qid) then raise exception 'A quiz cannot be changed after someone starts it. Create a new quiz instead.';end if;
if nullif(details_input->>'event_id','') is not null and not exists(select 1 from atg_private.events where id=(details_input->>'event_id')::uuid and semester=details_input->>'semester' and event_type='education' and education_track=case when details_input->>'cohort'='freshman' then 'freshman' else 'prodev' end) then raise exception 'Choose an education session for this class and semester';end if;
insert into atg_private.quizzes(id,title,description,semester,cohort,event_id,opens_at,closes_at,duration_minutes,strike_below,published,created_by) values(qid,trim(details_input->>'title'),left(details_input->>'description',4000),details_input->>'semester',details_input->>'cohort',nullif(details_input->>'event_id','')::uuid,(details_input->>'opens_at')::timestamptz,(details_input->>'closes_at')::timestamptz,(details_input->>'duration_minutes')::int,nullif(details_input->>'strike_below','')::numeric,coalesce((details_input->>'published')::boolean,false),me)
on conflict(id) do update set title=excluded.title,description=excluded.description,semester=excluded.semester,cohort=excluded.cohort,event_id=excluded.event_id,opens_at=excluded.opens_at,closes_at=excluded.closes_at,duration_minutes=excluded.duration_minutes,strike_below=excluded.strike_below,published=excluded.published;
delete from atg_private.quiz_questions where quiz_id=qid;
for entry in select * from jsonb_array_elements(questions_input) loop
pos:=pos+1;correct:=(entry->>'correct_index')::int;pts:=coalesce((entry->>'points')::int,1);
if length(trim(coalesce(entry->>'prompt',''))) not between 1 and 3000 or jsonb_typeof(entry->'options') is distinct from 'array' or jsonb_array_length(entry->'options') not between 2 and 8 or correct is null or correct<0 or correct>=jsonb_array_length(entry->'options') or exists(select 1 from jsonb_array_elements(entry->'options') v where jsonb_typeof(v)<>'string' or length(trim(v#>>'{}')) not between 1 and 1000) then raise exception 'Check every question, option and correct answer';end if;
insert into atg_private.quiz_questions(quiz_id,position,prompt,options,correct_index,points) values(qid,pos,trim(entry->>'prompt'),entry->'options',correct,pts);
end loop;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'quiz.saved',qid,jsonb_build_object('published',details_input->'published','cohort',details_input->>'cohort'));return qid;end $$;

create or replace function public.atg_education_dashboard(semester_input text) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();manager boolean:=atg_private.is_education_manager();items jsonb;results jsonb;sessions jsonb;a record;begin
if me is null then raise exception 'Member access required';end if;
for a in select id from atg_private.quiz_attempts where expires_at<=now() and submitted_at is null and (member_id=me or manager) loop perform atg_private.grade_quiz(a.id);end loop;
select coalesce(jsonb_agg(to_jsonb(q) order by q.opens_at desc),'[]'::jsonb) into items from(select x.id,x.title,x.description,x.semester,x.cohort,x.event_id,x.opens_at,x.closes_at,x.duration_minutes,x.strike_below,x.published,(select count(*) from atg_private.quiz_questions where quiz_id=x.id) as question_count,a2.id as attempt_id,a2.started_at,a2.expires_at,a2.submitted_at,a2.score,a2.earned_points,a2.total_points from atg_private.quizzes x left join atg_private.quiz_attempts a2 on a2.quiz_id=x.id and a2.member_id=me where x.semester=semester_input and (manager or (x.published and atg_private.standing_for(me,x.semester)=x.cohort))) q;
if manager then
select coalesce(jsonb_agg(to_jsonb(q) order by q.started_at desc),'[]'::jsonb) into results from(select a3.id,a3.quiz_id,x.title,m.full_name,m.id as member_id,a3.started_at,a3.expires_at,a3.submitted_at,a3.score,a3.earned_points,a3.total_points from atg_private.quiz_attempts a3 join atg_private.quizzes x on x.id=a3.quiz_id join atg_private.members m on m.id=a3.member_id where x.semester=semester_input) q;
select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'starts_at',e.starts_at,'ends_at',e.ends_at,'education_track',e.education_track) order by e.starts_at),'[]'::jsonb) into sessions from atg_private.events e where e.semester=semester_input and e.event_type='education';
end if;
return jsonb_build_object('is_manager',manager,'quizzes',items,'results',coalesce(results,'[]'::jsonb),'sessions',coalesce(sessions,'[]'::jsonb),'server_now',now());end $$;

create or replace function public.atg_open_quiz(quiz_input uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();q atg_private.quizzes%rowtype;a atg_private.quiz_attempts%rowtype;qs jsonb;begin
if me is null or not atg_private.quiz_allowed(quiz_input) then raise exception 'This quiz is not assigned to your class';end if;
select * into q from atg_private.quizzes where id=quiz_input for update;
if now()<q.opens_at or now()>=q.closes_at then raise exception 'This quiz is outside its scheduled session';end if;
if atg_private.is_education_manager() then raise exception 'Use the manager preview to review this quiz';end if;
insert into atg_private.quiz_attempts(quiz_id,member_id,expires_at,strike_below) values(q.id,me,least(q.closes_at,now()+q.duration_minutes*interval '1 minute'),q.strike_below) on conflict(quiz_id,member_id) do nothing;
select * into a from atg_private.quiz_attempts where quiz_id=q.id and member_id=me;
if a.submitted_at is not null then raise exception 'This quiz has already been submitted';end if;
if now()>=a.expires_at then perform atg_private.grade_quiz(a.id);return jsonb_build_object('submitted',true,'message','Your quiz time has ended. Your saved answers have been graded.');end if;
select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'position',x.position,'prompt',x.prompt,'options',x.options,'points',x.points) order by x.position),'[]'::jsonb) into qs from atg_private.quiz_questions x where quiz_id=q.id;
return jsonb_build_object('id',q.id,'title',q.title,'description',q.description,'attempt_id',a.id,'expires_at',a.expires_at,'server_now',now(),'answers',a.answers,'questions',qs);end $$;

create or replace function public.atg_save_quiz_answers(attempt_input uuid,answers_input jsonb,submit_input boolean default false) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();a atg_private.quiz_attempts%rowtype;begin
select * into a from atg_private.quiz_attempts where id=attempt_input and member_id=me for update;if me is null or not found then raise exception 'Your quiz attempt was not found';end if;
if a.submitted_at is not null then return jsonb_build_object('submitted',true,'score',a.score,'earned_points',a.earned_points,'total_points',a.total_points);end if;
if now()<a.expires_at then
if jsonb_typeof(answers_input) is distinct from 'object' or length(answers_input::text)>30000 or exists(select 1 from jsonb_each_text(answers_input) v where not exists(select 1 from atg_private.quiz_questions q where q.quiz_id=a.quiz_id and q.id::text=v.key and v.value ~ '^[0-7]$' and v.value::int<jsonb_array_length(q.options))) then raise exception 'Check your answers';end if;
update atg_private.quiz_attempts set answers=answers_input where id=a.id;
end if;
if submit_input or now()>=a.expires_at then perform atg_private.grade_quiz(a.id);select * into a from atg_private.quiz_attempts where id=a.id;return jsonb_build_object('submitted',true,'score',a.score,'earned_points',a.earned_points,'total_points',a.total_points);end if;
return jsonb_build_object('submitted',false,'saved_at',now(),'expires_at',a.expires_at);end $$;

create or replace function public.atg_quiz_review(quiz_input uuid,attempt_input uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();manager boolean:=atg_private.is_education_manager();q atg_private.quizzes%rowtype;a atg_private.quiz_attempts%rowtype;qs jsonb;begin
if me is null then raise exception 'Member access required';end if;
select * into q from atg_private.quizzes where id=quiz_input;if not found then raise exception 'Quiz not found';end if;
if attempt_input is not null then select * into a from atg_private.quiz_attempts where id=attempt_input and quiz_id=q.id;else select * into a from atg_private.quiz_attempts where quiz_id=q.id and member_id=me;end if;
if not manager and (a.id is null or a.member_id<>me or a.submitted_at is null) then raise exception 'Only your submitted quiz is available';end if;
select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'position',x.position,'prompt',x.prompt,'options',x.options,'points',x.points,'selected_index',a.answers->x.id::text)||case when manager or now()>=q.closes_at then jsonb_build_object('correct_index',x.correct_index) else '{}'::jsonb end order by x.position),'[]'::jsonb) into qs from atg_private.quiz_questions x where x.quiz_id=q.id;
return jsonb_build_object('quiz',jsonb_build_object('id',q.id,'title',q.title,'description',q.description,'semester',q.semester,'cohort',q.cohort,'opens_at',q.opens_at,'closes_at',q.closes_at,'duration_minutes',q.duration_minutes,'strike_below',q.strike_below,'published',q.published,'event_id',q.event_id),'attempt',case when a.id is not null then jsonb_build_object('id',a.id,'member_name',(select full_name from atg_private.members where id=a.member_id),'submitted_at',a.submitted_at,'score',a.score,'earned_points',a.earned_points,'total_points',a.total_points) end,'questions',qs,'is_manager',manager);end $$;

revoke all on function public.atg_ops_access(text),public.atg_save_quiz(uuid,jsonb,jsonb),public.atg_education_dashboard(text),public.atg_open_quiz(uuid),public.atg_save_quiz_answers(uuid,jsonb,boolean),public.atg_quiz_review(uuid,uuid) from public,anon,authenticated;
commit;
