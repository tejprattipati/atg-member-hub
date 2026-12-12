begin;
create table if not exists atg_private.custom_event_members(event_id uuid not null references atg_private.events(id),member_id uuid not null references atg_private.members(id),primary key(event_id,member_id));
alter table atg_private.custom_event_members enable row level security;
revoke all on atg_private.custom_event_members from public,anon,authenticated;
alter table atg_private.events drop constraint if exists events_event_type_check;
alter table atg_private.events add constraint events_event_type_check check(event_type in ('general','pitch','education','other','board_meeting','sector_meeting','ic_meeting','desk_meeting','recruiting','custom'));
create or replace function atg_private.set_custom_guests(event_input uuid,guests_input jsonb) returns void language plpgsql security definer set search_path='' as $$
begin
if jsonb_typeof(guests_input) is distinct from 'array' or jsonb_array_length(guests_input)>200 then raise exception 'Choose up to 200 member guests';end if;
if not exists(select 1 from atg_private.events where id=event_input and event_type='custom') then raise exception 'Custom event required';end if;
if exists(select 1 from jsonb_array_elements_text(guests_input) g where not exists(select 1 from atg_private.members m where m.id::text=g and m.active and m.class_year between 2027 and 2030)) then raise exception 'Choose active current members as guests';end if;
delete from atg_private.custom_event_members c where c.event_id=event_input and not guests_input @> jsonb_build_array(c.member_id::text);
insert into atg_private.custom_event_members(event_id,member_id) select distinct event_input,m.id from jsonb_array_elements_text(guests_input) g join atg_private.members m on m.id::text=g on conflict do nothing;
delete from atg_private.event_responses r where r.event_id=event_input and not exists(select 1 from atg_private.custom_event_members c where c.event_id=event_input and c.member_id=r.member_id);
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(atg_private.current_member_id(),'calendar.custom_guests',event_input,jsonb_build_object('guests',guests_input));
end $$;
revoke all on function atg_private.set_custom_guests(uuid,jsonb) from public,anon,authenticated;
create or replace function atg_private.calendar_groups_for(member_input uuid) returns table(group_key text,label text,event_type text,education_track text,desk_key text) language plpgsql stable security definer set search_path='' as $$
declare m atg_private.members%rowtype;desk text;begin
select * into m from atg_private.members where id=member_input and active;if not found then return;end if;
if m.board_member then
return query values ('general','General meeting','general','freshman',null::text),('pitch','Pitch meeting','pitch','freshman',null::text),('education:all','Education session','education','all',null::text),('education:freshman','Freshman Education','education','freshman',null::text),('education:prodev','Professional Development','education','prodev',null::text),('board','Board meeting','board_meeting','freshman',null::text),('heads','Sector-head meeting','sector_meeting','freshman',null::text),('ic','Investment Committee','ic_meeting','freshman',null::text),('recruiting','Recruiting event','recruiting','freshman',null::text),('custom','Custom','custom','freshman',null::text),('other','Club event','other','freshman',null::text);
foreach desk in array array['TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities'] loop return query select 'desk:'||desk,desk||' sector meeting','desk_meeting'::text,'freshman'::text,desk;end loop;
else
if exists(select 1 from atg_private.investment_committee where member_id=m.id) then return query select 'ic'::text,'Investment Committee'::text,'ic_meeting'::text,'freshman'::text,null::text;end if;
for desk in select distinct atg_private.desk_key(d.sector) from atg_private.desk_material_editors d where d.member_id=m.id union select distinct atg_private.desk_key(p.sector) from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where t.member_id=m.id and t.team_role='sector_head' and p.semester=case when extract(year from now())<2027 then 'Winter 2027' else (case when extract(month from now())<=4 then 'Winter ' when extract(month from now())<=8 then 'Summer ' else 'Fall ' end)||extract(year from now())::int end loop
return query select 'desk:'||desk,desk||' sector meeting','desk_meeting'::text,'freshman'::text,desk;end loop;
end if;
end $$;
create or replace function atg_private.calendar_group_key(event_input uuid) returns text language sql stable security definer set search_path='' as $$
select case event_type when 'education' then 'education:'||education_track when 'board_meeting' then 'board' when 'sector_meeting' then 'heads' when 'ic_meeting' then 'ic' when 'desk_meeting' then 'desk:'||desk_key when 'pitch' then 'pitch' when 'general' then 'general' when 'recruiting' then 'recruiting' when 'custom' then 'custom' else 'other' end from atg_private.events where id=event_input
$$;
create or replace function atg_private.calendar_participant_ids(event_input uuid) returns table(member_id uuid) language sql stable security definer set search_path='' as $$
select m.id from atg_private.events e join atg_private.members m on m.active and m.class_year between 2027 and 2030 where e.id=event_input and case e.event_type
when 'general' then true when 'pitch' then true when 'recruiting' then true
when 'custom' then exists(select 1 from atg_private.custom_event_members c where c.event_id=e.id and c.member_id=m.id)
when 'board_meeting' then m.board_member
when 'sector_meeting' then exists(select 1 from atg_private.calendar_group_members g where g.group_key='heads' and g.member_id=m.id)
when 'ic_meeting' then exists(select 1 from atg_private.investment_committee ic where ic.member_id=m.id)
when 'education' then (atg_private.education_cohort(m.id,e.semester) is not null and (e.education_track='all' or atg_private.education_cohort(m.id,e.semester)=case when e.education_track='prodev' then 'sophomore' else 'freshman' end)) or exists(select 1 from atg_private.education_managers em where em.member_id=m.id)
when 'desk_meeting' then exists(select 1 from atg_private.desk_material_editors d where d.member_id=m.id and atg_private.desk_key(d.sector)=e.desk_key) or exists(select 1 from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where t.member_id=m.id and p.semester=e.semester and atg_private.desk_key(p.sector)=e.desk_key)
else e.audience='all' or (e.audience='board' and m.board_member) or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and atg_private.standing_for(m.id,e.semester)='freshman') end
$$;
create or replace function public.atg_scheduler_create(group_input text,details_input jsonb,repeat_input jsonb default '{"frequency":"none"}'::jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();g record;local_start timestamp;local_end timestamp;instant timestamptz;finish timestamptz;term text;pitch_value uuid;series_value uuid;event_value uuid;first_value uuid;n int:=0;day record;begin
if actor is null then raise exception 'Member access required';end if;
select * into g from atg_private.calendar_groups_for(actor) where group_key=group_input;if not found then raise exception 'You cannot schedule this calendar';end if;
if length(trim(coalesce(details_input->>'title',''))) not between 1 and 150 or length(coalesce(details_input->>'location',''))>200 or length(coalesce(details_input->>'description',''))>4000 then raise exception 'Check the title, location and description';end if;
local_start:=(details_input->>'starts_local')::timestamp;local_end:=(details_input->>'ends_local')::timestamp;
if local_start is null or local_end is null or local_end<=local_start or local_end>local_start+interval '7 days' then raise exception 'The event must end after it starts';end if;
if g.event_type='recruiting' and coalesce(repeat_input->>'frequency','none')<>'none' then raise exception 'Recruiting events are one-time events';end if;
if coalesce(repeat_input->>'frequency','none')<>'none' then insert into atg_private.calendar_series(group_key,recurrence,created_by) values(group_input,repeat_input,actor) returning id into series_value;end if;
pitch_value:=nullif(details_input->>'pitch_id','')::uuid;
for day in select * from atg_private.scheduler_dates(local_start,repeat_input) loop
 instant:=day.starts_local at time zone 'America/Detroit';finish:=(day.starts_local+(local_end-local_start)) at time zone 'America/Detroit';
 if instant at time zone 'America/Detroit'<>day.starts_local or finish<=instant then raise exception 'That local time does not exist because of daylight saving time';end if;
 term:=(case when extract(month from day.starts_local)<=4 then 'Winter ' when extract(month from day.starts_local)<=8 then 'Summer ' else 'Fall ' end)||extract(year from day.starts_local)::int;
 if pitch_value is not null and (g.event_type not in ('general','pitch','desk_meeting') or not exists(select 1 from atg_private.pitches p where p.id=pitch_value and p.semester=term and (g.desk_key is null or atg_private.desk_key(p.sector)=g.desk_key))) then raise exception 'Choose a pitch in this sector and semester';end if;
 if g.event_type='pitch' and pitch_value is null then raise exception 'Choose a pitch on the agenda';end if;
 if g.event_type='education' then perform atg_private.ensure_education_participants(term);end if;
 insert into atg_private.events(title,event_type,starts_at,ends_at,location,semester,required,pitch_id,education_track,desk_key,created_by,audience,series_id,occurrence_local,description)
 values(trim(details_input->>'title'),g.event_type,instant,finish,nullif(trim(details_input->>'location'),''),term,coalesce((details_input->>'required')::boolean,false),pitch_value,g.education_track,g.desk_key,actor,case when g.event_type in ('board_meeting','ic_meeting') then 'board' when g.event_type='sector_meeting' then 'sector_heads' else 'all' end,series_value,case when series_value is not null then day.starts_local end,coalesce(details_input->>'description','')) returning id into event_value;
 if g.event_type='custom' then perform atg_private.set_custom_guests(event_value,coalesce(details_input->'guest_ids','[]'::jsonb));end if;
 first_value:=coalesce(first_value,event_value);n:=n+1;
end loop;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'calendar.schedule_created',coalesce(series_value,first_value),jsonb_build_object('group',group_input,'occurrences',n,'repeat',repeat_input));
return jsonb_build_object('id',first_value,'series_id',series_value,'count',n);
end $$;
create or replace function public.atg_scheduler_edit(event_input uuid,action_input text,scope_input text,details_input jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();original atg_private.events%rowtype;e atg_private.events%rowtype;local_start timestamp;local_end timestamp;shift interval;duration interval;next_start timestamptz;next_end timestamptz;batch uuid:=gen_random_uuid();changed int:=0;notify_needed boolean;recipient record;next_series uuid;next_rule jsonb;day_shift integer;begin
select * into original from atg_private.events where id=event_input for update;
if not found or original.cancelled_at is not null or not coalesce(atg_private.calendar_event_manageable(actor,event_input),false) then raise exception 'You cannot edit this event';end if;
if action_input is null or scope_input is null or action_input not in ('update','cancel') or scope_input not in ('this','following','all') then raise exception 'Choose which events to change';end if;
if original.series_id is null and scope_input<>'this' then raise exception 'This event does not repeat';end if;
if action_input='update' then
local_start:=(details_input->>'starts_local')::timestamp;local_end:=(details_input->>'ends_local')::timestamp;
if length(trim(coalesce(details_input->>'title',''))) not between 1 and 150 or length(coalesce(details_input->>'location',''))>200 or length(coalesce(details_input->>'description',''))>4000 or local_start is null or local_end is null or local_end<=local_start or local_end>local_start+interval '7 days' then raise exception 'Check the event title, dates, location and description';end if;
shift:=local_start-(original.starts_at at time zone 'America/Detroit');duration:=local_end-local_start;
end if;
-- Validate the whole selection first. Completed attendance records must never be silently moved.
for e in select * from atg_private.events x where x.cancelled_at is null and (x.id=event_input or (scope_input<>'this' and x.series_id=original.series_id and (scope_input='all' or x.occurrence_local>=original.occurrence_local))) order by x.starts_at for update loop
if not coalesce(atg_private.calendar_event_manageable(actor,e.id),false) then raise exception 'You cannot edit every selected event';end if;
if e.starts_at<now() or exists(select 1 from atg_private.attendance a where a.event_id=e.id and a.status<>'pending') then raise exception 'Past events and recorded attendance are preserved. Choose a future event or following events.';end if;
end loop;
for e in select * from atg_private.events x where x.cancelled_at is null and (x.id=event_input or (scope_input<>'this' and x.series_id=original.series_id and (scope_input='all' or x.occurrence_local>=original.occurrence_local))) order by x.starts_at for update loop
if action_input='cancel' then next_start:=e.starts_at;next_end:=e.ends_at;notify_needed:=true;
else
next_start:=((e.starts_at at time zone 'America/Detroit')+shift) at time zone 'America/Detroit';next_end:=((e.starts_at at time zone 'America/Detroit')+shift+duration) at time zone 'America/Detroit';
if next_start at time zone 'America/Detroit'<>(e.starts_at at time zone 'America/Detroit')+shift or next_end<=next_start then raise exception 'That time does not exist because of daylight saving time';end if;
notify_needed:=next_start is distinct from e.starts_at or next_end is distinct from e.ends_at or nullif(trim(details_input->>'location'),'') is distinct from e.location;
end if;
if action_input='cancel' then update atg_private.events set cancelled_at=now(),cancelled_by=actor,revision=revision+1 where id=e.id;
else update atg_private.events set title=trim(details_input->>'title'),starts_at=next_start,ends_at=next_end,location=nullif(trim(details_input->>'location'),''),description=coalesce(details_input->>'description',''),required=coalesce((details_input->>'required')::boolean,false),revision=revision+1,semester=(case when extract(month from (next_start at time zone 'America/Detroit'))<=4 then 'Winter ' when extract(month from (next_start at time zone 'America/Detroit'))<=8 then 'Summer ' else 'Fall ' end)||extract(year from (next_start at time zone 'America/Detroit'))::int where id=e.id;end if;
if action_input='update' and (next_start is distinct from e.starts_at or next_end is distinct from e.ends_at) then delete from atg_private.event_responses where event_id=e.id;end if;
if action_input='update' and e.event_type='custom' and details_input ? 'guest_ids' then perform atg_private.set_custom_guests(e.id,details_input->'guest_ids');end if;
if notify_needed then
-- One email per recipient per edit operation, even when many weekly occurrences change.
for recipient in select member_id from atg_private.calendar_participant_ids(e.id) loop
perform atg_private.queue_notice(recipient.member_id,'calendar_change','calendar:'||batch||':'||recipient.member_id,jsonb_build_object('event_id',original.id,'title',coalesce(details_input->>'title',original.title),'scope',scope_input,'cancelled',action_input='cancel','old_start',original.starts_at,'old_end',original.ends_at,'old_location',original.location,'starts_at',case when action_input='cancel' then original.starts_at else local_start at time zone 'America/Detroit' end,'ends_at',case when action_input='cancel' then original.ends_at else local_end at time zone 'America/Detroit' end,'location',case when action_input='cancel' then original.location else nullif(trim(details_input->>'location'),'') end));
end loop;
end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'calendar.'||action_input,e.id,jsonb_build_object('scope',scope_input,'previous',to_jsonb(e),'details',details_input));changed:=changed+1;
end loop;
-- A following-events edit becomes a new series segment, preserving earlier exceptions.
if original.series_id is not null and scope_input<>'this' then
select recurrence into next_rule from atg_private.calendar_series where id=original.series_id;
if action_input='update' then
 day_shift:=local_start::date-(original.starts_at at time zone 'America/Detroit')::date;
 if next_rule->>'frequency'='weekly' then next_rule:=jsonb_set(next_rule,'{weekdays}',(select jsonb_agg(((v::int+day_shift)%7+7)%7) from jsonb_array_elements_text(coalesce(next_rule->'weekdays',jsonb_build_array(extract(dow from (original.starts_at at time zone 'America/Detroit'))::int))) v));end if;
 if next_rule ? 'until' then next_rule:=jsonb_set(next_rule,'{until}',to_jsonb(((next_rule->>'until')::date+day_shift)::text));end if;
 if scope_input='following' then
  if next_rule ? 'count' then next_rule:=jsonb_set(next_rule,'{count}',to_jsonb(changed));end if;
  insert into atg_private.calendar_series(group_key,recurrence,created_by) select group_key,next_rule,actor from atg_private.calendar_series where id=original.series_id returning id into next_series;
  update atg_private.events set series_id=next_series where series_id=original.series_id and cancelled_at is null and occurrence_local>=original.occurrence_local;
 else update atg_private.calendar_series set recurrence=next_rule where id=original.series_id;end if;
end if;
if scope_input='following' then update atg_private.calendar_series set recurrence=(recurrence-'count')||jsonb_build_object('until',(original.occurrence_local::date-1)::text) where id=original.series_id;end if;
end if;
return jsonb_build_object('count',changed);
end $$;
create or replace function atg_private.session_roster(event_input uuid) returns table(member_id uuid,full_name text,photo_url text,class_year int,standing text,bucket text,own_pitch boolean) language sql stable security definer set search_path='' as $$
select m.id,m.full_name,m.photo_url,m.class_year,s.standing,
case when m.sector_head or coalesce(t.sector_head,false) or tm.team_role='sector_head' then 'sector_heads' when tm.member_id is not null then 'pitch_team' when s.standing='freshman' then 'freshmen' else 'sophomores' end,
tm.member_id is not null
from atg_private.events e join atg_private.members m on m.active
cross join lateral(select atg_private.standing_for(m.id,e.semester) as standing) s
left join atg_private.member_terms t on t.member_id=m.id and t.semester=e.semester
left join atg_private.pitch_team_members tm on tm.pitch_id=e.pitch_id and tm.member_id=m.id
where e.id=event_input and e.cancelled_at is null and s.standing in ('freshman','sophomore') and
((e.event_type='education' and ((atg_private.education_cohort(m.id,e.semester) is not null and (e.education_track='all' or atg_private.education_cohort(m.id,e.semester)=case when e.education_track='prodev' then 'sophomore' else 'freshman' end)) or exists(select 1 from atg_private.attendance recorded where recorded.event_id=e.id and recorded.member_id=m.id)))
or e.event_type in ('general','pitch')
or (e.event_type='sector_meeting' and exists(select 1 from atg_private.calendar_participant_ids(e.id) cp where cp.member_id=m.id))
or (e.event_type='desk_meeting' and exists(select 1 from atg_private.calendar_participant_ids(e.id) cp where cp.member_id=m.id))
or (e.event_type='board_meeting' and m.board_member)
or (e.event_type='ic_meeting' and exists(select 1 from atg_private.investment_committee ic where ic.member_id=m.id))
or (e.event_type='custom' and e.required and exists(select 1 from atg_private.custom_event_members c where c.event_id=e.id and c.member_id=m.id))
or (e.event_type='other' and e.required and (e.audience='all' or m.board_member or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and s.standing='freshman'))))
$$;
notify pgrst,'reload schema';
commit;
