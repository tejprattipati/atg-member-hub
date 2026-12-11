begin;
alter table atg_private.pitches add column if not exists semester text;
update atg_private.pitches set semester=case when presentation_date is null then 'Winter 2027' when extract(month from presentation_date)>=8 then 'Fall ' when extract(month from presentation_date)>=5 then 'Summer ' else 'Winter ' end || case when presentation_date is null then '' else extract(year from presentation_date)::int::text end where semester is null;
alter table atg_private.events add column if not exists education_track text not null default 'freshman' check(education_track in ('freshman','prodev'));
create table if not exists atg_private.pitch_team_members(pitch_id uuid not null references atg_private.pitches(id),member_id uuid not null references atg_private.members(id),team_role text not null default 'member' check(team_role in ('member','sector_head')),assigned_by uuid not null references atg_private.members(id),assigned_at timestamptz not null default now(),primary key(pitch_id,member_id));
alter table atg_private.pitch_team_members enable row level security;
revoke all on atg_private.pitch_team_members from public,anon,authenticated;

create or replace function atg_private.standing_for(member_input uuid,semester_input text) returns text language sql stable security definer set search_path='' as $$
select coalesce((select t.standing from atg_private.member_terms t where t.member_id=m.id and t.semester=semester_input),case m.class_year-(substring(semester_input from '[0-9]{4}$')::int+case when semester_input like 'Fall %' then 1 else 0 end) when 3 then 'freshman' when 2 then 'sophomore' when 1 then 'junior' when 0 then 'senior' end) from atg_private.members m where m.id=member_input and m.active
$$;
create or replace function atg_private.session_roster(event_input uuid) returns table(member_id uuid,full_name text,photo_url text,class_year int,standing text,bucket text,own_pitch boolean) language sql stable security definer set search_path='' as $$
select m.id,m.full_name,m.photo_url,m.class_year,s.standing,
case when m.sector_head or coalesce(t.sector_head,false) or tm.team_role='sector_head' then 'sector_heads' when tm.member_id is not null then 'pitch_team' when s.standing='freshman' then 'freshmen' else 'sophomores' end,
tm.member_id is not null
from atg_private.events e join atg_private.members m on m.active
cross join lateral(select atg_private.standing_for(m.id,e.semester) as standing) s
left join atg_private.member_terms t on t.member_id=m.id and t.semester=e.semester
left join atg_private.pitch_team_members tm on tm.pitch_id=e.pitch_id and tm.member_id=m.id
where e.id=event_input and s.standing in ('freshman','sophomore') and
((e.event_type='education' and s.standing=case when e.education_track='prodev' then 'sophomore' else 'freshman' end)
or e.event_type in ('general','pitch')
or (e.event_type='sector_meeting' and (m.sector_head or coalesce(t.sector_head,false) or tm.team_role='sector_head'))
or (e.event_type='board_meeting' and m.board_member)
or (e.event_type='other' and e.required and (e.audience='all' or m.board_member or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and s.standing='freshman'))))
$$;
revoke all on function atg_private.standing_for(uuid,text),atg_private.session_roster(uuid) from public,anon,authenticated;

create or replace function public.atg_assign_pitch_team(pitch_input uuid,members_input jsonb,semester_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();entry jsonb;previous jsonb;
begin
 if semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' or jsonb_typeof(members_input) is distinct from 'array' or jsonb_array_length(members_input)>100 then raise exception 'Check the semester and members';end if;
 perform 1 from atg_private.pitches where id=pitch_input for update;if not found then raise exception 'Pitch not found';end if;
 for entry in select * from jsonb_array_elements(members_input) loop
  if not exists(select 1 from atg_private.members where id=(entry->>'member_id')::uuid and active) or coalesce(entry->>'team_role','member') not in ('member','sector_head') then raise exception 'Choose active member profiles';end if;
 end loop;
 if (select count(*) from jsonb_array_elements(members_input))<>(select count(distinct value->>'member_id') from jsonb_array_elements(members_input)) then raise exception 'Each member can appear only once';end if;
 select coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb) into previous from atg_private.pitch_team_members t where pitch_id=pitch_input;
 delete from atg_private.pitch_team_members where pitch_id=pitch_input;
 insert into atg_private.pitch_team_members(pitch_id,member_id,team_role,assigned_by) select pitch_input,(value->>'member_id')::uuid,coalesce(value->>'team_role','member'),actor from jsonb_array_elements(members_input);
 update atg_private.pitches set semester=semester_input,team=(select string_agg(m.full_name,', ' order by m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id where t.pitch_id=pitch_input) where id=pitch_input;
 insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'pitch.team.assigned',pitch_input,jsonb_build_object('previous',previous,'members',members_input,'semester',semester_input));
end $$;

create or replace function public.atg_attendance_sessions(semester_input text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;begin perform atg_private.require_board();
select coalesce(jsonb_agg(to_jsonb(q) order by q.starts_at),'[]'::jsonb) into result from(select e.id,e.title,e.event_type,e.starts_at,e.location,e.education_track,e.pitch_id,p.title as pitch_title,(select count(*) from atg_private.session_roster(e.id)) as expected from atg_private.events e left join atg_private.pitches p on p.id=e.pitch_id where e.semester=semester_input) q;return result;end $$;
create or replace function public.atg_session_attendance(event_input uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;begin perform atg_private.require_board();
select coalesce(jsonb_agg(to_jsonb(q) order by q.bucket,q.full_name),'[]'::jsonb) into result from(select r.*,a.status,a.notice_given,a.recorded_at from atg_private.session_roster(event_input) r left join atg_private.attendance a on a.event_id=event_input and a.member_id=r.member_id) q;return result;end $$;

create or replace function public.atg_attendance_workspace(semester_input text,member_input uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();target uuid:=coalesce(member_input,me);result jsonb;standing text;
begin
 if me is null then raise exception 'Member access required';end if;
 if target<>me then perform atg_private.require_board();end if;
 if not exists(select 1 from atg_private.members where id=target and active) then raise exception 'Member not found';end if;
 standing:=atg_private.standing_for(target,semester_input);
 select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'event_type',e.event_type,'education_track',e.education_track,'pitch_id',e.pitch_id,'pitch_title',p.title,'starts_at',e.starts_at,'ends_at',e.ends_at,'location',e.location,'required',e.required,'status',a.status,'notice_given',a.notice_given,'own_pitch',r.own_pitch,'bucket',r.bucket,'recorded_at',a.recorded_at) order by e.starts_at),'[]'::jsonb) into result from atg_private.events e join lateral atg_private.session_roster(e.id) r on r.member_id=target left join atg_private.attendance a on a.event_id=e.id and a.member_id=target left join atg_private.pitches p on p.id=e.pitch_id where e.semester=semester_input;
 return jsonb_build_object('member',jsonb_build_object('id',target,'standing',standing),'tracked',coalesce(standing in ('freshman','sophomore'),false),'events',result,'policy',jsonb_build_object('excused_limit',2,'unexcused_limit',case when standing='sophomore' then 3 else 2 end));
end $$;

create or replace function public.atg_record_attendance(event_input uuid,member_input uuid,status_input text,notice_input boolean,own_pitch_input boolean) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();previous jsonb;own boolean;
begin
 if status_input not in ('present','excused','unexcused','pending') then raise exception 'Invalid attendance status';end if;
 select r.own_pitch into own from atg_private.session_roster(event_input) r where r.member_id=member_input;
 if not found then raise exception 'Member is not on this session roster';end if;
 select to_jsonb(a) into previous from atg_private.attendance a where a.event_id=event_input and a.member_id=member_input;
 insert into atg_private.attendance(event_id,member_id,status,notice_given,own_pitch) values(event_input,member_input,status_input,notice_input,own) on conflict(event_id,member_id) do update set status=excluded.status,notice_given=excluded.notice_given,own_pitch=excluded.own_pitch,recorded_at=now();
 insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'attendance.recorded',member_input,jsonb_build_object('event_id',event_input,'previous',previous,'status',status_input,'notice_given',notice_input,'own_pitch',own));
end $$;

create or replace function public.atg_create_event_v5(title_input text,type_input text,starts_input timestamptz,ends_input timestamptz,location_input text,semester_input text,required_input boolean,pitch_input uuid default null,education_input text default 'freshman') returns uuid language plpgsql security definer set search_path='' as $$
declare result_id uuid;begin perform atg_private.require_board();
 if education_input not in ('freshman','prodev') then raise exception 'Invalid education session';end if;
 result_id:=public.atg_create_event_v4(title_input,type_input,starts_input,ends_input,location_input,semester_input,required_input,pitch_input);
 update atg_private.events set education_track=education_input where id=result_id;
 return result_id;end $$;

create or replace function public.atg_request_excuse(event_id_input uuid,reason_input text) returns uuid language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();new_id uuid;begin
 if me is null or not exists(select 1 from atg_private.session_roster(event_id_input) where member_id=me) then raise exception 'This session is not on your attendance roster';end if;
 if length(trim(coalesce(reason_input,''))) not between 5 and 2000 then raise exception 'Enter a reason between 5 and 2000 characters';end if;
 insert into atg_private.excuse_requests(event_id,member_id,reason) values(event_id_input,me,trim(reason_input)) returning id into new_id;return new_id;end $$;

create or replace function public.atg_request_attendance_correction(event_input uuid,status_input text,reason_input text) returns uuid language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();new_id uuid;begin
 if me is null or not exists(select 1 from atg_private.session_roster(event_input) r join atg_private.events e on e.id=event_input where r.member_id=me and e.starts_at<=now()) then raise exception 'This session is not on your attendance roster';end if;
 if status_input not in ('present','excused','unexcused') or length(trim(coalesce(reason_input,''))) not between 5 and 2000 then raise exception 'Check the status and explanation';end if;
 insert into atg_private.attendance_corrections(member_id,event_id,requested_status,reason) values(me,event_input,status_input,trim(reason_input)) returning id into new_id;return new_id;
 exception when unique_violation then raise exception 'You already have a pending report for this meeting';end $$;

revoke all on function public.atg_assign_pitch_team(uuid,jsonb,text),public.atg_attendance_sessions(text),public.atg_session_attendance(uuid),public.atg_create_event_v5(text,text,timestamptz,timestamptz,text,text,boolean,uuid,text) from public,anon;
grant execute on function public.atg_assign_pitch_team(uuid,jsonb,text),public.atg_attendance_sessions(text),public.atg_session_attendance(uuid),public.atg_create_event_v5(text,text,timestamptz,timestamptz,text,text,boolean,uuid,text) to authenticated;
create or replace function public.atg_pitch_workspace() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); board boolean; president boolean; result jsonb;
begin
 if me is null then raise exception 'Member access required';end if;
 select board_member,role='President' into board,president from atg_private.members where id=me;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc),'[]'::jsonb) into result from (
 select p.id,p.title,p.ticker,p.semester,atg_private.desk_key(p.sector) as sector,p.presentation_date,p.status,p.team,p.deck_url,p.model_url,p.created_at,p.ic_decision,
 coalesce((select jsonb_agg(jsonb_build_object('member_id',m.id,'full_name',m.full_name,'photo_url',m.photo_url,'class_year',m.class_year,'team_role',t.team_role,'standing',atg_private.standing_for(m.id,p.semester),'position',case when t.team_role='sector_head' then 'Sector Head' when atg_private.standing_for(m.id,p.semester)='sophomore' then 'Senior Analyst' when atg_private.standing_for(m.id,p.semester)='freshman' then 'Analyst' else coalesce(m.role,'Member') end) order by case when t.team_role='sector_head' then 0 when atg_private.standing_for(m.id,p.semester)='sophomore' then 1 else 2 end,m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id and m.active where t.pitch_id=p.id),'[]'::jsonb) as team_members,
 case when p.ic_decision='approved' then 'portfolio' when p.ic_decision='declined' or p.workflow_stage='investment_committee' or (poll.id is not null and (not poll.active or poll.closes_at<=now()) and votes.yes_count>votes.no_count) then 'investment_committee' when poll.id is not null and (not poll.active or poll.closes_at<=now()) then 'voting' when poll.active and poll.opens_at<=now() and (poll.closes_at is null or poll.closes_at>now()) then 'voting' when exists(select 1 from atg_private.events e where e.pitch_id=p.id) or p.presentation_date is not null then 'pitching' else p.workflow_stage end as stage,
 (board or exists(select 1 from atg_private.desk_material_editors d where d.member_id=me and d.sector=atg_private.desk_key(p.sector))) as can_edit,
 poll.id as poll_id,poll.active as poll_active,poll.closes_at as vote_closes_at,votes.yes_count,votes.no_count,votes.abstain_count
 from atg_private.pitches p left join lateral(select v.* from atg_private.vote_polls v where v.pitch_id=p.id order by v.opens_at desc limit 1) poll on true
 left join lateral(select count(*) filter(where v.choice='yes') as yes_count,count(*) filter(where v.choice='no') as no_count,count(*) filter(where v.choice='abstain') as abstain_count from atg_private.member_votes v where v.poll_id=poll.id) votes on true
 ) q;
 return jsonb_build_object('pitches',result,'is_president',president,'is_board',board,'is_ic',exists(select 1 from atg_private.investment_committee where member_id=me));
end $$;


commit;
