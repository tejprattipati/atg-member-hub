begin;
alter table atg_private.events add column if not exists desk_key text,add column if not exists created_by uuid references atg_private.members(id);
alter table atg_private.events drop constraint if exists events_event_type_check;
alter table atg_private.events add constraint events_event_type_check check(event_type in ('general','pitch','education','other','board_meeting','sector_meeting','ic_meeting','desk_meeting'));
create or replace function atg_private.calendar_groups_for(member_input uuid) returns table(group_key text,label text,event_type text,education_track text,desk_key text) language plpgsql stable security definer set search_path='' as $$
declare m atg_private.members%rowtype;desk text;current_term text;today date:=(now() at time zone 'America/Detroit')::date;begin
select * into m from atg_private.members where id=member_input and active;if not found then return;end if;
current_term:=case when extract(year from today)<2027 then 'Winter 2027' else (case when extract(month from today)<=4 then 'Winter ' when extract(month from today)<=8 then 'Summer ' else 'Fall ' end)||extract(year from today)::int end;
if m.board_member then
return query values ('general','General meetings · All current members','general','freshman',null::text),('pitch','Pitch meetings · All current members','pitch','freshman',null::text),('education:freshman','Freshman Education','education','freshman',null::text),('education:prodev','Professional Development','education','prodev',null::text),('board','Board meetings','board_meeting','freshman',null::text),('heads','Sector-head meetings','sector_meeting','freshman',null::text),('ic','Investment Committee','ic_meeting','freshman',null::text),('other','Club events · All current members','other','freshman',null::text);
foreach desk in array array['TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities'] loop return query select 'desk:'||desk,desk||' desk','desk_meeting'::text,'freshman'::text,desk;end loop;return;end if;
if exists(select 1 from atg_private.education_managers where member_id=m.id) then return query values ('education:freshman','Freshman Education','education','freshman',null::text),('education:prodev','Professional Development','education','prodev',null::text);end if;
if exists(select 1 from atg_private.investment_committee where member_id=m.id) then return query select 'ic'::text,'Investment Committee'::text,'ic_meeting'::text,'freshman'::text,null::text;end if;
if m.sector_head then return query select 'heads'::text,'Sector-head meetings'::text,'sector_meeting'::text,'freshman'::text,null::text;end if;
for desk in select distinct d.sector from atg_private.desk_material_editors d where d.member_id=m.id union select distinct atg_private.desk_key(p.sector) from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where t.member_id=m.id and t.team_role='sector_head' and p.semester=current_term loop return query select 'desk:'||desk,desk||' desk','desk_meeting'::text,'freshman'::text,desk;end loop;
end $$;
create or replace function atg_private.calendar_group_key(event_input uuid) returns text language sql stable security definer set search_path='' as $$
select case event_type when 'education' then 'education:'||education_track when 'board_meeting' then 'board' when 'sector_meeting' then 'heads' when 'ic_meeting' then 'ic' when 'desk_meeting' then 'desk:'||desk_key when 'pitch' then 'pitch' when 'general' then 'general' else 'other' end from atg_private.events where id=event_input
$$;
create or replace function atg_private.calendar_participant_ids(event_input uuid) returns table(member_id uuid) language sql stable security definer set search_path='' as $$
select m.id from atg_private.events e join atg_private.members m on m.active and m.class_year between 2027 and 2030 where e.id=event_input and case e.event_type
when 'general' then true when 'pitch' then true
when 'board_meeting' then m.board_member
when 'sector_meeting' then m.sector_head or m.role='President' or exists(select 1 from atg_private.member_terms t where t.member_id=m.id and t.semester=e.semester and t.sector_head)
when 'ic_meeting' then exists(select 1 from atg_private.investment_committee ic where ic.member_id=m.id)
when 'education' then atg_private.education_cohort(m.id,e.semester)=case when e.education_track='prodev' then 'sophomore' else 'freshman' end or exists(select 1 from atg_private.education_managers em where em.member_id=m.id)
when 'desk_meeting' then m.role='President' or exists(select 1 from atg_private.desk_material_editors d where d.member_id=m.id and d.sector=e.desk_key) or exists(select 1 from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where t.member_id=m.id and p.semester=e.semester and atg_private.desk_key(p.sector)=e.desk_key)
else e.audience='all' or (e.audience='board' and m.board_member) or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and atg_private.standing_for(m.id,e.semester)='freshman') end
$$;
create or replace function atg_private.calendar_event_visible(member_input uuid,event_input uuid) returns boolean language sql stable security definer set search_path='' as $$
select exists(select 1 from atg_private.members m where m.id=member_input and m.active and (m.board_member or exists(select 1 from atg_private.calendar_participant_ids(event_input) p where p.member_id=m.id)))
$$;
create or replace function atg_private.calendar_event_manageable(member_input uuid,event_input uuid) returns boolean language sql stable security definer set search_path='' as $$
select exists(select 1 from atg_private.members m join atg_private.events e on e.id=event_input where m.id=member_input and m.active and (m.board_member or (e.created_by=m.id and exists(select 1 from atg_private.calendar_groups_for(m.id) g where g.group_key=atg_private.calendar_group_key(e.id)))))
$$;
revoke all on function atg_private.calendar_groups_for(uuid),atg_private.calendar_group_key(uuid),atg_private.calendar_participant_ids(uuid),atg_private.calendar_event_visible(uuid,uuid),atg_private.calendar_event_manageable(uuid,uuid) from public,anon,authenticated;
create or replace function public.atg_calendar_access() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();items jsonb;begin if me is null then raise exception 'Member access required';end if;select coalesce(jsonb_agg(to_jsonb(g)),'[]'::jsonb) into items from atg_private.calendar_groups_for(me) g;return jsonb_build_object('groups',items);end $$;
create or replace function public.atg_calendar_participants(event_input uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();items jsonb;begin
if me is null or not atg_private.calendar_event_visible(me,event_input) then raise exception 'This meeting is not available to your role';end if;
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'role',m.role,'class_year',m.class_year,'photo_url',m.photo_url) order by case when m.role='President' then 0 when m.board_member then 1 else 2 end,m.full_name),'[]'::jsonb) into items from atg_private.calendar_participant_ids(event_input) p join atg_private.members m on m.id=p.member_id;return jsonb_build_object('members',items);end $$;
create or replace function public.atg_calendar_create(group_input text,details_input jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();g record;start_value timestamptz;end_value timestamptz;term text;pitch_value uuid;result_id uuid;begin
if actor is null then raise exception 'Member access required';end if;
select * into g from atg_private.calendar_groups_for(actor) where group_key=group_input;if not found then raise exception 'You cannot create events for this group';end if;
start_value:=(details_input->>'starts_at')::timestamptz;end_value:=nullif(details_input->>'ends_at','')::timestamptz;term:=details_input->>'semester';pitch_value:=nullif(details_input->>'pitch_id','')::uuid;
if length(trim(coalesce(details_input->>'title',''))) not between 1 and 150 or length(coalesce(details_input->>'location',''))>200 or start_value is null or (end_value is not null and (end_value<=start_value or end_value>start_value+interval '7 days')) or term !~ '^(Winter|Summer|Fall) [0-9]{4}$' then raise exception 'Check the event title, dates, location and semester';end if;
if g.event_type='pitch' and pitch_value is null then raise exception 'Choose the pitch on the agenda';end if;
if pitch_value is not null and (g.event_type not in ('general','pitch','desk_meeting') or not exists(select 1 from atg_private.pitches p where p.id=pitch_value and p.semester=term and (g.desk_key is null or atg_private.desk_key(p.sector)=g.desk_key))) then raise exception 'Choose a pitch in this group and semester';end if;
if g.event_type='education' then perform atg_private.ensure_education_participants(term);end if;
insert into atg_private.events(title,event_type,starts_at,ends_at,location,semester,required,pitch_id,education_track,desk_key,created_by,audience) values(trim(details_input->>'title'),g.event_type,start_value,end_value,nullif(trim(details_input->>'location'),''),term,coalesce((details_input->>'required')::boolean,false),pitch_value,g.education_track,g.desk_key,actor,case when g.event_type in ('board_meeting','ic_meeting') then 'board' when g.event_type='sector_meeting' then 'sector_heads' else 'all' end) returning id into result_id;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'calendar.created',result_id,jsonb_build_object('group',group_input,'semester',term));return result_id;end $$;
create or replace function public.atg_calendar_events(start_range timestamptz,end_range timestamptz) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce(jsonb_agg(to_jsonb(q) order by q.starts_at),'[]'::jsonb) from(select visible.*,e.pitch_id,e.education_track,e.semester,e.updated_at,e.desk_key,p.title as pitch_title,atg_private.calendar_event_manageable(atg_private.current_member_id(),e.id) as can_manage,exists(select 1 from atg_private.session_roster(e.id) r where r.member_id=atg_private.current_member_id()) as can_request_absence from public.atg_events(start_range,end_range) visible join atg_private.events e on e.id=visible.id left join atg_private.pitches p on p.id=e.pitch_id) q
$$;
revoke all on function public.atg_calendar_access(),public.atg_calendar_participants(uuid),public.atg_calendar_create(text,jsonb) from public,anon;
grant execute on function public.atg_calendar_access(),public.atg_calendar_participants(uuid),public.atg_calendar_create(text,jsonb) to authenticated;

create or replace function public.atg_manage_calendar_event(event_input uuid,action_input text,details_input jsonb default '{}'::jsonb) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();e atg_private.events%rowtype;kind text;start_value timestamptz;end_value timestamptz;pitch_value uuid;term text;begin
select * into e from atg_private.events where id=event_input for update;if not found or e.cancelled_at is not null or not atg_private.calendar_event_manageable(actor,e.id) then raise exception 'You cannot edit this meeting';end if;
if exists(select 1 from atg_private.attendance where event_id=e.id and status<>'pending') then raise exception 'This meeting has attendance records. Preserve those records and create a new meeting instead.';end if;
if exists(select 1 from atg_private.excuse_requests where event_id=e.id and status='pending') then raise exception 'Review pending absence requests before changing this meeting';end if;
if action_input='cancel' then update atg_private.events set cancelled_at=now(),cancelled_by=actor where id=e.id;
elsif action_input='update' then
kind:=details_input->>'event_type';start_value:=(details_input->>'starts_at')::timestamptz;end_value:=nullif(details_input->>'ends_at','')::timestamptz;pitch_value:=nullif(details_input->>'pitch_id','')::uuid;term:=details_input->>'semester';
if length(trim(coalesce(details_input->>'title',''))) not between 1 and 150 or length(coalesce(details_input->>'location',''))>200 or kind not in ('general','pitch','education','sector_meeting','board_meeting','ic_meeting','desk_meeting','other') or start_value is null or (end_value is not null and (end_value<=start_value or end_value>start_value+interval '7 days')) or term !~ '^(Winter|Summer|Fall) [0-9]{4}$' or coalesce(details_input->>'education_track','freshman') not in ('freshman','prodev') then raise exception 'Check the meeting title, dates, type and semester';end if;
if not exists(select 1 from atg_private.members where id=actor and board_member) and (kind<>e.event_type or coalesce(details_input->>'education_track','freshman')<>e.education_track or coalesce(details_input->>'desk_key',e.desk_key,'')<>coalesce(e.desk_key,'')) then raise exception 'You cannot move this event to another group';end if;
if kind='desk_meeting' and coalesce(details_input->>'desk_key',e.desk_key) not in ('TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities') then raise exception 'Choose a valid desk';end if;
if pitch_value is not null and not exists(select 1 from atg_private.pitches where id=pitch_value and semester=term) then raise exception 'Choose a pitch in the same semester';end if;
update atg_private.events set title=trim(details_input->>'title'),event_type=kind,starts_at=start_value,ends_at=end_value,location=nullif(trim(details_input->>'location'),''),semester=term,required=coalesce((details_input->>'required')::boolean,false),pitch_id=pitch_value,education_track=coalesce(details_input->>'education_track','freshman'),desk_key=case when kind='desk_meeting' then coalesce(details_input->>'desk_key',e.desk_key) else null end,audience=case when kind in ('board_meeting','ic_meeting') then 'board' when kind='sector_meeting' then 'sector_heads' else 'all' end where id=e.id;
else raise exception 'Invalid calendar action';end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'calendar.'||action_input,e.id,jsonb_build_object('previous',to_jsonb(e),'details',details_input));end $$;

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
or (e.event_type='desk_meeting' and exists(select 1 from atg_private.calendar_participant_ids(e.id) cp where cp.member_id=m.id))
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
 case when p.ic_decision='approved' then 'portfolio' when p.ic_decision='declined' or p.workflow_stage='investment_committee' or (poll.id is not null and (not poll.active or poll.closes_at<=now()) and votes.yes_count>votes.no_count) then 'investment_committee' when poll.id is not null and (not poll.active or poll.closes_at<=now()) then 'voting' when poll.active and poll.opens_at<=now() and (poll.closes_at is null or poll.closes_at>now()) then 'voting' when exists(select 1 from atg_private.events e where e.pitch_id=p.id and e.cancelled_at is null and e.event_type in ('general','pitch')) or p.presentation_date is not null then 'pitching' else p.workflow_stage end as stage,
 (board or exists(select 1 from atg_private.desk_material_editors d where d.member_id=me and d.sector=atg_private.desk_key(p.sector))) as can_edit,
 poll.id as poll_id,poll.active as poll_active,poll.closes_at as vote_closes_at,votes.yes_count,votes.no_count,votes.abstain_count
 from atg_private.pitches p left join lateral(select v.* from atg_private.vote_polls v where v.pitch_id=p.id order by v.opens_at desc limit 1) poll on true
 left join lateral(select count(*) filter(where v.choice='yes') as yes_count,count(*) filter(where v.choice='no') as no_count,count(*) filter(where v.choice='abstain') as abstain_count from atg_private.member_votes v where v.poll_id=poll.id) votes on true
 ) q;
 return jsonb_build_object('pitches',result,'is_president',president,'is_board',board,'is_ic',exists(select 1 from atg_private.investment_committee where member_id=me));
end $$;




notify pgrst,'reload schema';
commit;
