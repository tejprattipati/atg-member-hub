begin;
-- This semester-specific tag is private and never added to directory responses.
create table if not exists atg_private.education_participants(member_id uuid not null references atg_private.members(id),semester text not null,cohort text not null check(cohort in ('freshman','sophomore')),active boolean not null default true,created_at timestamptz not null default now(),primary key(member_id,semester));
alter table atg_private.education_participants enable row level security;
revoke all on atg_private.education_participants from public,anon,authenticated;
create or replace function atg_private.ensure_education_participants(semester_input text) returns void language plpgsql security definer set search_path='' as $$
begin
if semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' then raise exception 'Invalid semester';end if;
insert into atg_private.education_participants(member_id,semester,cohort) select m.id,semester_input,'freshman' from atg_private.members m where m.active and atg_private.standing_for(m.id,semester_input)='freshman' on conflict(member_id,semester) do nothing;
end $$;
create or replace function atg_private.education_cohort(member_input uuid,semester_input text) returns text language sql stable security definer set search_path='' as $$
select p.cohort from atg_private.education_participants p join atg_private.members m on m.id=p.member_id where p.member_id=member_input and p.semester=semester_input and p.active and m.active
$$;
revoke all on function atg_private.ensure_education_participants(text),atg_private.education_cohort(uuid,text) from public,anon,authenticated;
select atg_private.ensure_education_participants('Winter 2027');
create or replace function public.atg_ops_access(semester_input text) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();begin if me is null then raise exception 'Member access required';end if;
perform atg_private.ensure_education_participants(semester_input);
return jsonb_build_object('org_manager',atg_private.is_org_manager(),'education_manager',atg_private.is_education_manager(),'education_visible',atg_private.is_education_manager() or atg_private.education_cohort(me,semester_input) is not null);end $$;
create or replace function atg_private.quiz_allowed(quiz_input uuid) returns boolean language sql stable security definer set search_path='' as $$
select exists(select 1 from atg_private.quizzes q where q.id=quiz_input and (atg_private.is_education_manager() or (q.published and atg_private.education_cohort(atg_private.current_member_id(),q.semester)=q.cohort)))
$$;
create or replace function public.atg_education_dashboard(semester_input text) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();manager boolean:=atg_private.is_education_manager();items jsonb;results jsonb;sessions jsonb;participants jsonb;a record;begin
if me is null then raise exception 'Member access required';end if;
perform atg_private.ensure_education_participants(semester_input);
for a in select id from atg_private.quiz_attempts where expires_at<=now() and submitted_at is null and (member_id=me or manager) loop perform atg_private.grade_quiz(a.id);end loop;
select coalesce(jsonb_agg(to_jsonb(q) order by q.opens_at desc),'[]'::jsonb) into items from(select x.id,x.title,x.description,x.semester,x.cohort,x.event_id,x.opens_at,x.closes_at,x.duration_minutes,x.strike_below,x.published,(select count(*) from atg_private.quiz_questions where quiz_id=x.id) as question_count,a2.id as attempt_id,a2.started_at,a2.expires_at,a2.submitted_at,a2.score,a2.earned_points,a2.total_points from atg_private.quizzes x left join atg_private.quiz_attempts a2 on a2.quiz_id=x.id and a2.member_id=me where x.semester=semester_input and (manager or (x.published and atg_private.education_cohort(me,x.semester)=x.cohort))) q;
if manager then
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'cohort',p.cohort) order by m.full_name),'[]'::jsonb) into participants from atg_private.education_participants p join atg_private.members m on m.id=p.member_id where p.semester=semester_input and p.active and m.active;
select coalesce(jsonb_agg(to_jsonb(q) order by q.started_at desc),'[]'::jsonb) into results from(select a3.id,a3.quiz_id,x.title,m.full_name,m.id as member_id,a3.started_at,a3.expires_at,a3.submitted_at,a3.score,a3.earned_points,a3.total_points from atg_private.quiz_attempts a3 join atg_private.quizzes x on x.id=a3.quiz_id join atg_private.members m on m.id=a3.member_id where x.semester=semester_input and exists(select 1 from atg_private.education_participants p where p.member_id=m.id and p.semester=semester_input and p.active)) q;
select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'starts_at',e.starts_at,'ends_at',e.ends_at,'education_track',e.education_track) order by e.starts_at),'[]'::jsonb) into sessions from atg_private.events e where e.semester=semester_input and e.event_type='education';
end if;
return jsonb_build_object('is_manager',manager,'quizzes',items,'results',coalesce(results,'[]'::jsonb),'sessions',coalesce(sessions,'[]'::jsonb),'participants',coalesce(participants,'[]'::jsonb),'server_now',now());end $$;


notify pgrst,'reload schema';
commit;
