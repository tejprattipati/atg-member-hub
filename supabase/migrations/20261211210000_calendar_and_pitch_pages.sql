begin;
alter table atg_private.events add column if not exists updated_at timestamptz not null default now(),add column if not exists cancelled_at timestamptz,add column if not exists cancelled_by uuid references atg_private.members(id);
alter table atg_private.events drop constraint if exists events_event_type_check;
alter table atg_private.events add constraint events_event_type_check check(event_type in ('general','pitch','education','other','board_meeting','sector_meeting','ic_meeting'));
update atg_private.events set event_type=case audience when 'board' then 'board_meeting' else 'sector_meeting' end where event_type='other' and audience in ('board','sector_heads');
create or replace function atg_private.touch_calendar_event() returns trigger language plpgsql set search_path='' as $$begin new.updated_at:=now();return new;end $$;
drop trigger if exists atg_calendar_updated on atg_private.events;
create trigger atg_calendar_updated before update on atg_private.events for each row execute function atg_private.touch_calendar_event();
create or replace function atg_private.calendar_event_visible(member_input uuid,event_input uuid) returns boolean language sql stable security definer set search_path='' as $$
select exists(select 1 from atg_private.events e join atg_private.members m on m.id=member_input and m.active where e.id=event_input and (m.board_member or case e.event_type when 'general' then true when 'pitch' then true when 'board_meeting' then m.board_member when 'ic_meeting' then exists(select 1 from atg_private.investment_committee ic where ic.member_id=m.id) when 'sector_meeting' then m.sector_head or exists(select 1 from atg_private.member_terms t where t.member_id=m.id and t.semester=e.semester and t.sector_head) when 'education' then exists(select 1 from atg_private.education_managers em where em.member_id=m.id) or atg_private.education_cohort(m.id,e.semester)=case when e.education_track='prodev' then 'sophomore' else 'freshman' end else e.audience='all' or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and atg_private.standing_for(m.id,e.semester)='freshman') end))
$$;
revoke all on function atg_private.calendar_event_visible(uuid,uuid),atg_private.touch_calendar_event() from public,anon,authenticated;
create or replace function public.atg_events(start_range timestamptz,end_range timestamptz) returns table(id uuid,title text,event_type text,starts_at timestamptz,ends_at timestamptz,location text,required boolean) language sql stable security definer set search_path='' as $$
select e.id,e.title,e.event_type,e.starts_at,e.ends_at,e.location,e.required from atg_private.events e where end_range>start_range and end_range<=start_range+interval '100 days' and e.starts_at>=start_range and e.starts_at<end_range and e.cancelled_at is null and atg_private.calendar_event_visible(atg_private.current_member_id(),e.id) order by e.starts_at
$$;
create or replace function public.atg_calendar_events(start_range timestamptz,end_range timestamptz) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce(jsonb_agg(to_jsonb(q) order by q.starts_at),'[]'::jsonb) from(select visible.*,e.pitch_id,e.education_track,e.semester,e.updated_at,p.title as pitch_title,(select m.board_member from atg_private.members m where m.id=atg_private.current_member_id()) as can_manage,exists(select 1 from atg_private.session_roster(e.id) r where r.member_id=atg_private.current_member_id()) as can_request_absence from public.atg_events(start_range,end_range) visible join atg_private.events e on e.id=visible.id left join atg_private.pitches p on p.id=e.pitch_id) q
$$;
create or replace function public.atg_manage_calendar_event(event_input uuid,action_input text,details_input jsonb default '{}'::jsonb) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();e atg_private.events%rowtype;kind text;start_value timestamptz;end_value timestamptz;pitch_value uuid;term text;begin
select * into e from atg_private.events where id=event_input for update;if not found or e.cancelled_at is not null then raise exception 'Meeting is unavailable';end if;
if exists(select 1 from atg_private.attendance where event_id=e.id and status<>'pending') then raise exception 'This meeting has attendance records. Preserve those records and create a new meeting instead.';end if;
if exists(select 1 from atg_private.excuse_requests where event_id=e.id and status='pending') then raise exception 'Review pending absence requests before changing this meeting';end if;
if action_input='cancel' then update atg_private.events set cancelled_at=now(),cancelled_by=actor where id=e.id;
elsif action_input='update' then
kind:=details_input->>'event_type';start_value:=(details_input->>'starts_at')::timestamptz;end_value:=nullif(details_input->>'ends_at','')::timestamptz;pitch_value:=nullif(details_input->>'pitch_id','')::uuid;term:=details_input->>'semester';
if length(trim(coalesce(details_input->>'title',''))) not between 1 and 150 or length(coalesce(details_input->>'location',''))>200 or kind not in ('general','pitch','education','sector_meeting','board_meeting','ic_meeting','other') or start_value is null or (end_value is not null and (end_value<=start_value or end_value>start_value+interval '7 days')) or term !~ '^(Winter|Summer|Fall) [0-9]{4}$' or coalesce(details_input->>'education_track','freshman') not in ('freshman','prodev') then raise exception 'Check the meeting title, dates, type and semester';end if;
if pitch_value is not null and not exists(select 1 from atg_private.pitches where id=pitch_value and semester=term) then raise exception 'Choose a pitch in the same semester';end if;
update atg_private.events set title=trim(details_input->>'title'),event_type=kind,starts_at=start_value,ends_at=end_value,location=nullif(trim(details_input->>'location'),''),semester=term,required=coalesce((details_input->>'required')::boolean,false),pitch_id=pitch_value,education_track=coalesce(details_input->>'education_track','freshman'),audience=case when kind in ('board_meeting','ic_meeting') then 'board' when kind='sector_meeting' then 'sector_heads' else 'all' end where id=e.id;
else raise exception 'Invalid calendar action';end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'calendar.'||action_input,e.id,jsonb_build_object('previous',to_jsonb(e),'details',details_input));end $$;
-- Unique, revocable, read-only calendar subscriptions. Plain tokens are never stored.
create table if not exists atg_private.calendar_subscriptions(member_id uuid primary key references atg_private.members(id),token_hash text not null unique,created_at timestamptz not null default now(),revoked_at timestamptz);
alter table atg_private.calendar_subscriptions enable row level security;
revoke all on atg_private.calendar_subscriptions from public,anon,authenticated;
create or replace function public.atg_calendar_subscription(action_input text default 'status') returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();token_value text;r atg_private.calendar_subscriptions%rowtype;begin
if me is null then raise exception 'Member access required';end if;
if action_input='status' then select * into r from atg_private.calendar_subscriptions where member_id=me;return jsonb_build_object('enabled',found and r.revoked_at is null,'created_at',r.created_at);
elsif action_input in ('create','rotate') then
token_value:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
insert into atg_private.calendar_subscriptions(member_id,token_hash) values(me,encode(sha256(convert_to(token_value,'UTF8')),'hex')) on conflict(member_id) do update set token_hash=excluded.token_hash,created_at=now(),revoked_at=null;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'calendar.subscription.'||action_input,me,'{}'::jsonb);
return jsonb_build_object('enabled',true,'token',token_value);
elsif action_input='revoke' then update atg_private.calendar_subscriptions set revoked_at=now() where member_id=me;insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'calendar.subscription.revoked',me,'{}'::jsonb);return jsonb_build_object('enabled',false);
else raise exception 'Invalid subscription action';end if;end $$;
create or replace function public.atg_calendar_feed(token_input text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid;items jsonb;begin
if token_input !~ '^[a-f0-9]{64}$' then raise exception 'Calendar link is unavailable';end if;
select s.member_id into me from atg_private.calendar_subscriptions s join atg_private.members m on m.id=s.member_id and m.active where s.revoked_at is null and s.token_hash=encode(sha256(convert_to(token_input,'UTF8')),'hex');if me is null then raise exception 'Calendar link is unavailable';end if;
select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'event_type',e.event_type,'starts_at',e.starts_at,'ends_at',e.ends_at,'location',e.location,'updated_at',e.updated_at,'cancelled_at',e.cancelled_at,'pitch_title',p.title,'ticker',p.ticker,'exchange',p.exchange) order by e.starts_at),'[]'::jsonb) into items from atg_private.events e left join atg_private.pitches p on p.id=e.pitch_id where e.starts_at>=now()-interval '90 days' and e.starts_at<now()+interval '400 days' and atg_private.calendar_event_visible(me,e.id);
return jsonb_build_object('events',items);end $$;
revoke all on function public.atg_calendar_feed(text) from public,anon,authenticated;
grant execute on function public.atg_calendar_feed(text) to service_role;
-- Subscription activation is granted after the live feed passes its access tests.
revoke all on function public.atg_calendar_subscription(text) from public,anon,authenticated;
revoke all on function public.atg_manage_calendar_event(uuid,text,jsonb) from public,anon;
grant execute on function public.atg_manage_calendar_event(uuid,text,jsonb) to authenticated;

alter table atg_private.pitches add column if not exists exchange text;
update atg_private.pitches set exchange='NYSE' where ticker='VIST' and exchange is null;
create or replace function public.atg_save_pitch_materials_v2(pitch_input uuid,deck_input text,model_input text,team_input text,exchange_input text) returns void language plpgsql security definer set search_path='' as $$
begin
if length(coalesce(exchange_input,''))>20 or (coalesce(exchange_input,'')<>'' and exchange_input !~ '^[A-Z0-9./ -]+$') then raise exception 'Check the stock exchange';end if;
perform public.atg_save_pitch_materials(pitch_input,deck_input,model_input,team_input);
update atg_private.pitches set exchange=nullif(trim(exchange_input),'') where id=pitch_input;
end $$;
create or replace function public.atg_board_create_pitch_v3(title_input text,ticker_input text,sector_input text,date_input date,status_input text,members_input jsonb,semester_input text,deck_input text,model_input text,exchange_input text) returns uuid language plpgsql security definer set search_path='' as $$
declare result_id uuid;begin
perform atg_private.require_board();if length(coalesce(exchange_input,''))>20 or (coalesce(exchange_input,'')<>'' and exchange_input !~ '^[A-Z0-9./ -]+$') then raise exception 'Check the stock exchange';end if;
result_id:=public.atg_board_create_pitch_v2(title_input,ticker_input,sector_input,date_input,status_input,members_input,semester_input,deck_input,model_input);update atg_private.pitches set exchange=nullif(trim(exchange_input),'') where id=result_id;return result_id;end $$;
create or replace function public.atg_create_event_v6(title_input text,type_input text,starts_input timestamptz,ends_input timestamptz,location_input text,semester_input text,required_input boolean,pitch_input uuid default null,education_input text default 'freshman') returns uuid language plpgsql security definer set search_path='' as $$
declare result_id uuid;begin
perform atg_private.require_board();if type_input not in ('general','pitch','education','other','board_meeting','sector_meeting','ic_meeting') then raise exception 'Invalid meeting type';end if;if ends_input is not null and (ends_input<=starts_input or ends_input>starts_input+interval '7 days') then raise exception 'Meeting end must follow its start';end if;
if type_input='pitch' and pitch_input is null then raise exception 'Link a pitch to the pitch day';end if;
if pitch_input is not null and not exists(select 1 from atg_private.pitches where id=pitch_input and semester=semester_input) then raise exception 'Choose a pitch from the same semester';end if;
result_id:=public.atg_create_event_v5(title_input,case when type_input='ic_meeting' then 'other' else type_input end,starts_input,ends_input,location_input,semester_input,required_input,pitch_input,education_input);update atg_private.events set event_type=type_input,audience=case when type_input='ic_meeting' then 'board' else audience end where id=result_id;return result_id;end $$;
revoke all on function public.atg_save_pitch_materials_v2(uuid,text,text,text,text),public.atg_board_create_pitch_v3(text,text,text,date,text,jsonb,text,text,text,text),public.atg_create_event_v6(text,text,timestamptz,timestamptz,text,text,boolean,uuid,text) from public,anon;
grant execute on function public.atg_save_pitch_materials_v2(uuid,text,text,text,text),public.atg_board_create_pitch_v3(text,text,text,date,text,jsonb,text,text,text,text),public.atg_create_event_v6(text,text,timestamptz,timestamptz,text,text,boolean,uuid,text) to authenticated;
create or replace function atg_private.session_roster(event_input uuid) returns table(member_id uuid,full_name text,photo_url text,class_year int,standing text,bucket text,own_pitch boolean) language sql stable security definer set search_path='' as $$
select m.id,m.full_name,m.photo_url,m.class_year,s.standing,
case when m.sector_head or coalesce(t.sector_head,false) or tm.team_role='sector_head' then 'sector_heads' when tm.member_id is not null then 'pitch_team' when s.standing='freshman' then 'freshmen' else 'sophomores' end,
tm.member_id is not null
from atg_private.events e join atg_private.members m on m.active
cross join lateral(select atg_private.standing_for(m.id,e.semester) as standing) s
left join atg_private.member_terms t on t.member_id=m.id and t.semester=e.semester
left join atg_private.pitch_team_members tm on tm.pitch_id=e.pitch_id and tm.member_id=m.id
where e.id=event_input and e.cancelled_at is null and s.standing in ('freshman','sophomore') and
((e.event_type='education' and (atg_private.education_cohort(m.id,e.semester)=case when e.education_track='prodev' then 'sophomore' else 'freshman' end or exists(select 1 from atg_private.attendance recorded where recorded.event_id=e.id and recorded.member_id=m.id)))
or e.event_type in ('general','pitch')
or (e.event_type='sector_meeting' and (m.sector_head or coalesce(t.sector_head,false) or tm.team_role='sector_head'))
or (e.event_type='board_meeting' and m.board_member)
or (e.event_type='ic_meeting' and exists(select 1 from atg_private.investment_committee ic where ic.member_id=m.id))
or (e.event_type='other' and e.required and (e.audience='all' or m.board_member or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and s.standing='freshman'))))
$$;
create or replace function public.atg_pitch_workspace() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); board boolean; president boolean; result jsonb;
begin
 if me is null then raise exception 'Member access required';end if;
 select board_member,role='President' into board,president from atg_private.members where id=me;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc),'[]'::jsonb) into result from (
 select p.id,p.title,p.ticker,p.exchange,p.semester,atg_private.desk_key(p.sector) as sector,p.presentation_date,p.status,p.team,p.deck_url,p.model_url,p.created_at,p.ic_decision,
 coalesce((select jsonb_agg(jsonb_build_object('member_id',m.id,'full_name',m.full_name,'photo_url',m.photo_url,'class_year',m.class_year,'team_role',t.team_role,'standing',atg_private.standing_for(m.id,p.semester),'position',case when t.team_role='sector_head' then 'Sector Head' when atg_private.standing_for(m.id,p.semester)='sophomore' then 'Senior Analyst' when atg_private.standing_for(m.id,p.semester)='freshman' then 'Analyst' else coalesce(m.role,'Member') end) order by case when t.team_role='sector_head' then 0 when atg_private.standing_for(m.id,p.semester)='sophomore' then 1 else 2 end,m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id and m.active where t.pitch_id=p.id),'[]'::jsonb) as team_members,
 case when p.ic_decision='approved' then 'portfolio' when p.ic_decision='declined' or p.workflow_stage='investment_committee' or (poll.id is not null and (not poll.active or poll.closes_at<=now()) and votes.yes_count>votes.no_count) then 'investment_committee' when poll.id is not null and (not poll.active or poll.closes_at<=now()) then 'voting' when poll.active and poll.opens_at<=now() and (poll.closes_at is null or poll.closes_at>now()) then 'voting' when exists(select 1 from atg_private.events e where e.pitch_id=p.id and e.cancelled_at is null) or p.presentation_date is not null then 'pitching' else p.workflow_stage end as stage,
 (board or exists(select 1 from atg_private.desk_material_editors d where d.member_id=me and d.sector=atg_private.desk_key(p.sector))) as can_edit,
 poll.id as poll_id,poll.active as poll_active,poll.closes_at as vote_closes_at,votes.yes_count,votes.no_count,votes.abstain_count
 from atg_private.pitches p left join lateral(select v.* from atg_private.vote_polls v where v.pitch_id=p.id order by v.opens_at desc limit 1) poll on true
 left join lateral(select count(*) filter(where v.choice='yes') as yes_count,count(*) filter(where v.choice='no') as no_count,count(*) filter(where v.choice='abstain') as abstain_count from atg_private.member_votes v where v.poll_id=poll.id) votes on true
 ) q;
 return jsonb_build_object('pitches',result,'is_president',president,'is_board',board,'is_ic',exists(select 1 from atg_private.investment_committee where member_id=me));
end $$;



create or replace function public.atg_attendance_sessions(semester_input text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;begin perform atg_private.require_board();
select coalesce(jsonb_agg(to_jsonb(q) order by q.starts_at),'[]'::jsonb) into result from(select e.id,e.title,e.event_type,e.starts_at,e.location,e.education_track,e.pitch_id,p.title as pitch_title,(select count(*) from atg_private.session_roster(e.id)) as expected from atg_private.events e left join atg_private.pitches p on p.id=e.pitch_id where e.semester=semester_input and e.cancelled_at is null) q;return result;end $$;

create or replace function public.atg_ic_roster() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare items jsonb;begin if not atg_private.is_org_manager() then raise exception 'Organization role manager access required';end if;
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'is_ic',exists(select 1 from atg_private.investment_committee ic where ic.member_id=m.id)) order by m.full_name),'[]'::jsonb) into items from atg_private.members m where m.active and m.class_year between 2027 and 2030;return items;end $$;
create or replace function public.atg_set_ic_member(member_input uuid,enabled_input boolean,reason_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();begin
if not atg_private.is_org_manager() then raise exception 'Organization role manager access required';end if;
if enabled_input is null or length(trim(coalesce(reason_input,''))) not between 5 and 2000 or not exists(select 1 from atg_private.members where id=member_input and active and class_year between 2027 and 2030) then raise exception 'Choose an active current member and include a reason';end if;
if enabled_input then insert into atg_private.investment_committee(member_id) values(member_input) on conflict do nothing;else delete from atg_private.investment_committee where member_id=member_input;end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'member.ic_updated',member_input,jsonb_build_object('enabled',enabled_input,'reason',trim(reason_input)));end $$;
revoke all on function public.atg_ic_roster(),public.atg_set_ic_member(uuid,boolean,text) from public,anon;
grant execute on function public.atg_ic_roster(),public.atg_set_ic_member(uuid,boolean,text) to authenticated;
notify pgrst,'reload schema';
commit;
