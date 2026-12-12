begin;
-- Event identities remain stable: attendance, RSVP, and subscribed calendars refer to occurrences.
create table if not exists atg_private.calendar_series(
 id uuid primary key default gen_random_uuid(),group_key text not null,recurrence jsonb not null,
 timezone text not null default 'America/Detroit' check(timezone='America/Detroit'),created_by uuid references atg_private.members(id),created_at timestamptz not null default now()
);
create table if not exists atg_private.calendar_group_members(group_key text not null check(group_key='heads'),member_id uuid not null references atg_private.members(id),primary key(group_key,member_id));
create table if not exists atg_private.event_responses(event_id uuid references atg_private.events(id),member_id uuid references atg_private.members(id),response text not null check(response in ('yes','maybe','no')),updated_at timestamptz not null default now(),primary key(event_id,member_id));
alter table atg_private.calendar_series enable row level security;
alter table atg_private.calendar_group_members enable row level security;
alter table atg_private.event_responses enable row level security;
revoke all on atg_private.calendar_series,atg_private.calendar_group_members,atg_private.event_responses from public,anon,authenticated;
alter table atg_private.events add column if not exists series_id uuid references atg_private.calendar_series(id),add column if not exists occurrence_local timestamp,add column if not exists description text not null default '',add column if not exists revision integer not null default 0;
create unique index if not exists atg_calendar_occurrence on atg_private.events(series_id,occurrence_local) where series_id is not null;
alter table atg_private.events drop constraint if exists events_event_type_check;
alter table atg_private.events add constraint events_event_type_check check(event_type in ('general','pitch','education','other','board_meeting','sector_meeting','ic_meeting','desk_meeting','recruiting'));

create or replace function atg_private.calendar_groups_for(member_input uuid) returns table(group_key text,label text,event_type text,education_track text,desk_key text) language plpgsql stable security definer set search_path='' as $$
declare m atg_private.members%rowtype;desk text;begin
select * into m from atg_private.members where id=member_input and active;if not found then return;end if;
if m.board_member then
return query values ('general','General meeting','general','freshman',null::text),('pitch','Pitch meeting','pitch','freshman',null::text),('education:all','Education session','education','all',null::text),('education:freshman','Freshman Education','education','freshman',null::text),('education:prodev','Professional Development','education','prodev',null::text),('board','Board meeting','board_meeting','freshman',null::text),('heads','Sector-head meeting','sector_meeting','freshman',null::text),('ic','Investment Committee','ic_meeting','freshman',null::text),('recruiting','Recruiting event','recruiting','freshman',null::text),('other','Club event','other','freshman',null::text);
foreach desk in array array['TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities'] loop return query select 'desk:'||desk,desk||' sector meeting','desk_meeting'::text,'freshman'::text,desk;end loop;
else
if exists(select 1 from atg_private.investment_committee where member_id=m.id) then return query select 'ic'::text,'Investment Committee'::text,'ic_meeting'::text,'freshman'::text,null::text;end if;
for desk in select distinct atg_private.desk_key(d.sector) from atg_private.desk_material_editors d where d.member_id=m.id union select distinct atg_private.desk_key(p.sector) from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where t.member_id=m.id and t.team_role='sector_head' and p.semester=case when extract(year from now())<2027 then 'Winter 2027' else (case when extract(month from now())<=4 then 'Winter ' when extract(month from now())<=8 then 'Summer ' else 'Fall ' end)||extract(year from now())::int end loop
return query select 'desk:'||desk,desk||' sector meeting','desk_meeting'::text,'freshman'::text,desk;end loop;
end if;
end $$;

-- Education has an all-participant preset, plus the existing track-specific presets.
alter table atg_private.events drop constraint if exists events_education_track_check;
alter table atg_private.events add constraint events_education_track_check check(education_track in ('freshman','prodev','all'));
create or replace function atg_private.calendar_group_key(event_input uuid) returns text language sql stable security definer set search_path='' as $$
select case event_type when 'education' then 'education:'||education_track when 'board_meeting' then 'board' when 'sector_meeting' then 'heads' when 'ic_meeting' then 'ic' when 'desk_meeting' then 'desk:'||desk_key when 'pitch' then 'pitch' when 'general' then 'general' when 'recruiting' then 'recruiting' else 'other' end from atg_private.events where id=event_input
$$;
create or replace function atg_private.calendar_participant_ids(event_input uuid) returns table(member_id uuid) language sql stable security definer set search_path='' as $$
select m.id from atg_private.events e join atg_private.members m on m.active and m.class_year between 2027 and 2030 where e.id=event_input and case e.event_type
when 'general' then true when 'pitch' then true when 'recruiting' then true
when 'board_meeting' then m.board_member
when 'sector_meeting' then exists(select 1 from atg_private.calendar_group_members g where g.group_key='heads' and g.member_id=m.id)
when 'ic_meeting' then exists(select 1 from atg_private.investment_committee ic where ic.member_id=m.id)
when 'education' then (atg_private.education_cohort(m.id,e.semester) is not null and (e.education_track='all' or atg_private.education_cohort(m.id,e.semester)=case when e.education_track='prodev' then 'sophomore' else 'freshman' end)) or exists(select 1 from atg_private.education_managers em where em.member_id=m.id)
when 'desk_meeting' then exists(select 1 from atg_private.desk_material_editors d where d.member_id=m.id and atg_private.desk_key(d.sector)=e.desk_key) or exists(select 1 from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where t.member_id=m.id and p.semester=e.semester and atg_private.desk_key(p.sector)=e.desk_key)
else e.audience='all' or (e.audience='board' and m.board_member) or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and atg_private.standing_for(m.id,e.semester)='freshman') end
$$;
create or replace function atg_private.calendar_event_manageable(member_input uuid,event_input uuid) returns boolean language sql stable security definer set search_path='' as $$
select exists(select 1 from atg_private.members m join atg_private.events e on e.id=event_input where m.id=member_input and m.active and (m.board_member or exists(select 1 from atg_private.calendar_groups_for(m.id) g where g.group_key=atg_private.calendar_group_key(e.id))))
$$;

-- Recurrence expansion uses local wall time on each date, so 6:30 PM stays 6:30 PM across DST.
create or replace function atg_private.scheduler_dates(start_input timestamp,rule_input jsonb) returns table(starts_local timestamp) language plpgsql immutable set search_path='' as $$
declare freq text:=coalesce(rule_input->>'frequency','none');step int:=coalesce((rule_input->>'interval')::int,1);until_date date;max_count int;d date;days int;n int:=0;dow int;selected jsonb;begin
if start_input is null or freq not in ('none','daily','weekly','monthly') or step not between 1 and 52 then raise exception 'Choose a valid repeat schedule';end if;
if freq='none' then return query select start_input;return;end if;
until_date:=nullif(rule_input->>'until','')::date;max_count:=nullif(rule_input->>'count','')::int;
if (until_date is null)=(max_count is null) then raise exception 'Choose an end date or a number of occurrences';end if;
if until_date is not null and (until_date<start_input::date or until_date>start_input::date+730) then raise exception 'End the schedule within two years of its start';end if;
if max_count is not null and max_count not between 1 and 200 then raise exception 'Choose between 1 and 200 occurrences';end if;
selected:=coalesce(rule_input->'weekdays',jsonb_build_array(extract(dow from start_input)::int));
if jsonb_typeof(selected)<>'array' or jsonb_array_length(selected) not between 1 and 7 or exists(select 1 from jsonb_array_elements_text(selected) v where v !~ '^[0-6]$') then raise exception 'Choose valid repeat days';end if;
for days in 0..730 loop
 d:=start_input::date+days;exit when until_date is not null and d>until_date;dow:=extract(dow from d)::int;
 if (freq='daily' and days%step=0) or (freq='weekly' and ((d-date_trunc('week',start_input)::date)/7)%step=0 and selected @> jsonb_build_array(dow)) or (freq='monthly' and extract(day from d)=extract(day from start_input) and ((extract(year from d)::int-extract(year from start_input)::int)*12+extract(month from d)::int-extract(month from start_input)::int)%step=0) then
 n:=n+1;if n>200 then raise exception 'A schedule can contain up to 200 occurrences';end if;return query select d+start_input::time;exit when max_count is not null and n>=max_count;end if;
end loop;
if n=0 or (max_count is not null and n<max_count) then raise exception 'No complete schedule fits within two years';end if;
end $$;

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
 first_value:=coalesce(first_value,event_value);n:=n+1;
end loop;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'calendar.schedule_created',coalesce(series_value,first_value),jsonb_build_object('group',group_input,'occurrences',n,'repeat',repeat_input));
return jsonb_build_object('id',first_value,'series_id',series_value,'count',n);
end $$;

-- Existing create endpoints keep working, with the same server-side role checks.
create or replace function public.atg_calendar_create(group_input text,details_input jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare result jsonb;begin result:=public.atg_scheduler_create(group_input,details_input||jsonb_build_object('starts_local',((details_input->>'starts_at')::timestamptz at time zone 'America/Detroit')::text,'ends_local',((details_input->>'ends_at')::timestamptz at time zone 'America/Detroit')::text));return (result->>'id')::uuid;end $$;

alter table atg_private.notification_outbox drop constraint if exists notification_outbox_category_check;
alter table atg_private.notification_outbox add constraint notification_outbox_category_check check(category in ('excuse_denied','attendance_warning','membership_strike','sector_head_strike','membership_review','sector_head_review','discipline_decision','test','calendar_change'));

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

create or replace function public.atg_manage_calendar_event(event_input uuid,action_input text,details_input jsonb default '{}'::jsonb) returns void language plpgsql security definer set search_path='' as $$
begin
-- Older callers can edit an occurrence but cannot move it into a different calendar.
if action_input='update' and (select event_type from atg_private.events where id=event_input) is distinct from details_input->>'event_type' then raise exception 'The event calendar cannot be changed';end if;
perform public.atg_scheduler_edit(event_input,action_input,'this',details_input||jsonb_build_object('starts_local',((details_input->>'starts_at')::timestamptz at time zone 'America/Detroit')::text,'ends_local',((details_input->>'ends_at')::timestamptz at time zone 'America/Detroit')::text));end $$;

create or replace function public.atg_calendar_events(start_range timestamptz,end_range timestamptz) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce(jsonb_agg(to_jsonb(q) order by q.starts_at),'[]'::jsonb) from(select visible.*,e.pitch_id,e.education_track,e.semester,e.updated_at,e.desk_key,e.series_id,e.description,e.revision,s.recurrence,p.title as pitch_title,atg_private.calendar_event_manageable(atg_private.current_member_id(),e.id) as can_manage,
exists(select 1 from atg_private.session_roster(e.id) r where r.member_id=atg_private.current_member_id()) as can_request_absence,
(e.event_type<>'general' and exists(select 1 from atg_private.calendar_participant_ids(e.id) r where r.member_id=atg_private.current_member_id())) as can_respond,
(select r.response from atg_private.event_responses r where r.event_id=e.id and r.member_id=atg_private.current_member_id()) as my_response
from public.atg_events(start_range,end_range) visible join atg_private.events e on e.id=visible.id left join atg_private.calendar_series s on s.id=e.series_id left join atg_private.pitches p on p.id=e.pitch_id) q
$$;
create or replace function public.atg_scheduler_respond(event_input uuid,response_input text) returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();begin
if me is null or response_input not in ('yes','maybe','no') or not exists(select 1 from atg_private.events e join atg_private.calendar_participant_ids(e.id) p on p.member_id=me where e.id=event_input and e.cancelled_at is null and e.starts_at>now() and e.event_type<>'general') then raise exception 'You cannot respond to this event';end if;
insert into atg_private.event_responses(event_id,member_id,response) values(event_input,me,response_input) on conflict(event_id,member_id) do update set response=excluded.response,updated_at=now();
end $$;
create or replace function public.atg_calendar_participants(event_input uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();items jsonb;begin
if me is null or not atg_private.calendar_event_visible(me,event_input) then raise exception 'This event is not available to your role';end if;
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'role',m.role,'class_year',m.class_year,'photo_url',m.photo_url,'response',r.response) order by case when m.role='President' then 0 when m.board_member then 1 else 2 end,m.full_name),'[]'::jsonb) into items from atg_private.calendar_participant_ids(event_input) p join atg_private.members m on m.id=p.member_id left join atg_private.event_responses r on r.event_id=event_input and r.member_id=m.id;return jsonb_build_object('members',items);
end $$;

create or replace function public.atg_scheduler_preview(group_input text,semester_input text) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();g record;result jsonb;begin
if me is null then raise exception 'Member access required';end if;
select * into g from atg_private.calendar_groups_for(me) where group_key=group_input;if not found then raise exception 'You cannot schedule this calendar';end if;
if semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' then raise exception 'Choose a valid semester';end if;
if g.event_type='education' then perform atg_private.ensure_education_participants(semester_input);end if;
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'role',m.role,'class_year',m.class_year,'photo_url',m.photo_url) order by m.full_name),'[]'::jsonb) into result from atg_private.members m where m.active and m.class_year between 2027 and 2030 and case
when g.event_type in ('general','pitch','other','recruiting') then true
when g.event_type='education' then (atg_private.education_cohort(m.id,semester_input) is not null and (g.education_track='all' or atg_private.education_cohort(m.id,semester_input)=case when g.education_track='prodev' then 'sophomore' else 'freshman' end)) or exists(select 1 from atg_private.education_managers em where em.member_id=m.id)
when g.event_type='board_meeting' then m.board_member
when g.event_type='ic_meeting' then exists(select 1 from atg_private.investment_committee ic where ic.member_id=m.id)
when g.event_type='sector_meeting' then exists(select 1 from atg_private.calendar_group_members x where x.group_key='heads' and x.member_id=m.id)
when g.event_type='desk_meeting' then exists(select 1 from atg_private.desk_material_editors d where d.member_id=m.id and atg_private.desk_key(d.sector)=g.desk_key) or exists(select 1 from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where t.member_id=m.id and p.semester=semester_input and atg_private.desk_key(p.sector)=g.desk_key)
else false end;
return jsonb_build_object('members',result);end $$;
revoke all on function public.atg_scheduler_preview(text,text) from public,anon;
grant execute on function public.atg_scheduler_preview(text,text) to authenticated;
revoke all on function atg_private.scheduler_dates(timestamp,jsonb) from public,anon,authenticated;
revoke all on function public.atg_scheduler_create(text,jsonb,jsonb),public.atg_scheduler_edit(uuid,text,text,jsonb),public.atg_scheduler_respond(uuid,text) from public,anon;
grant execute on function public.atg_scheduler_create(text,jsonb,jsonb),public.atg_scheduler_edit(uuid,text,text,jsonb),public.atg_scheduler_respond(uuid,text) to authenticated;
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
or (e.event_type='other' and e.required and (e.audience='all' or m.board_member or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and s.standing='freshman'))))
$$;

alter table atg_private.calendar_subscriptions add column if not exists linked_at timestamptz;
create or replace function public.atg_calendar_subscription(action_input text default 'status') returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();token_value text;r atg_private.calendar_subscriptions%rowtype;begin
if me is null then raise exception 'Member access required';end if;
if action_input='status' then select * into r from atg_private.calendar_subscriptions where member_id=me;return jsonb_build_object('enabled',found and r.revoked_at is null,'linked',r.revoked_at is null and r.linked_at is not null,'created_at',r.created_at,'token',case when r.revoked_at is null then r.token_value end);
elsif action_input='confirm_link' then
update atg_private.calendar_subscriptions set linked_at=now() where member_id=me and revoked_at is null;if not found then raise exception 'Create your private calendar link first';end if;return jsonb_build_object('enabled',true,'linked',true);
elsif action_input in ('create','rotate') then
token_value:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
insert into atg_private.calendar_subscriptions(member_id,token_hash,token_value) values(me,encode(sha256(convert_to(token_value,'UTF8')),'hex'),token_value) on conflict(member_id) do update set token_hash=excluded.token_hash,token_value=excluded.token_value,created_at=now(),revoked_at=null,linked_at=null;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'calendar.subscription.'||action_input,me,'{}'::jsonb);
return jsonb_build_object('enabled',true,'linked',false,'token',token_value);
elsif action_input='revoke' then update atg_private.calendar_subscriptions set revoked_at=now(),linked_at=null where member_id=me;insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'calendar.subscription.revoked',me,'{}'::jsonb);return jsonb_build_object('enabled',false,'linked',false);
else raise exception 'Invalid subscription action';end if;end $$;

create or replace function public.atg_calendar_feed(token_input text) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid;items jsonb;begin
if token_input !~ '^[a-f0-9]{64}$' then raise exception 'Calendar link is unavailable';end if;
select s.member_id into me from atg_private.calendar_subscriptions s join atg_private.members m on m.id=s.member_id and m.active where s.revoked_at is null and s.token_hash=encode(sha256(convert_to(token_input,'UTF8')),'hex');if me is null then raise exception 'Calendar link is unavailable';end if;
update atg_private.calendar_subscriptions set token_value=token_input where member_id=me and token_value is null;
select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'event_type',e.event_type,'starts_at',e.starts_at,'ends_at',e.ends_at,'location',e.location,'updated_at',e.updated_at,'cancelled_at',e.cancelled_at,'revision',e.revision,'pitch_title',p.title,'ticker',p.ticker,'exchange',p.exchange) order by e.starts_at),'[]'::jsonb) into items from atg_private.events e left join atg_private.pitches p on p.id=e.pitch_id where e.starts_at>=now()-interval '90 days' and e.starts_at<now()+interval '400 days' and atg_private.calendar_event_visible(me,e.id);
return jsonb_build_object('events',items);end $$;
create or replace function public.atg_notification_batch(limit_input int default 10) returns jsonb language plpgsql security definer set search_path='' as $$
declare r record;p jsonb;items jsonb:='[]'::jsonb;token uuid;valid boolean;begin
perform atg_private.collect_attendance_notifications();
for r in select o.*,m.email,m.full_name,m.active from atg_private.notification_outbox o join atg_private.members m on m.id=o.recipient_member_id where o.sent_at is null and o.cancelled_at is null and o.attempts<8 and o.available_at<=now() and (o.claimed_at is null or o.claimed_at<now()-interval '20 minutes') order by o.created_at for update of o skip locked limit least(greatest(limit_input,1),20) loop
valid:=r.email ~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{1,31}@umich[.]edu$' and (r.active or r.category='discipline_decision');p:=r.payload;
if r.category='excuse_denied' then
select jsonb_build_object('member_name',r.full_name,'event_title',e.title,'semester',e.semester,'note',x.decision_note,'event_date',e.starts_at) into p from atg_private.excuse_requests x join atg_private.events e on e.id=x.event_id where x.id=r.source_id and x.status='denied';valid:=valid and p is not null;
elsif r.category='calendar_change' then
valid:=valid and exists(select 1 from atg_private.calendar_participant_ids((p->>'event_id')::uuid) cp where cp.member_id=r.recipient_member_id);
elsif r.category in ('membership_strike','sector_head_strike') then
valid:=valid and coalesce((atg_private.attendance_policy(r.recipient_member_id,p->>'semester')->>case when r.category='membership_strike' then 'membership_strikes' else 'sector_head_strikes' end)::int,0)=coalesce((p->>'count')::int,-1);
elsif r.category='attendance_warning' then
valid:=valid and coalesce((atg_private.attendance_policy(r.recipient_member_id,p->>'semester')->>((p->>'allowance')||'_absences'))::int,0)>=coalesce((p->'policy'->>((p->>'allowance')||'_limit'))::int,2);
elsif r.category in ('membership_review','sector_head_review') then
valid:=valid and exists(select 1 from atg_private.discipline_cases c where c.id=(p->>'case_id')::uuid and c.status='pending');
end if;
if not coalesce(valid,false) then update atg_private.notification_outbox set cancelled_at=now(),last_error='Record no longer eligible' where id=r.id;continue;end if;
token:=gen_random_uuid();update atg_private.notification_outbox set payload=p,claim_token=token,claimed_at=now(),attempts=attempts+1 where id=r.id;
items:=items||jsonb_build_array(jsonb_build_object('id',r.id,'claim_token',token,'email',lower(r.email),'recipient_name',r.full_name,'category',r.category,'payload',p));
end loop;return items;end $$;
create or replace function atg_private.sync_calendar_head_role() returns trigger language plpgsql security definer set search_path='' as $$
begin
if new.active and new.sector_head then insert into atg_private.calendar_group_members(group_key,member_id) values('heads',new.id) on conflict do nothing;else delete from atg_private.calendar_group_members where group_key='heads' and member_id=new.id;end if;
return new;end $$;
revoke all on function atg_private.sync_calendar_head_role() from public,anon,authenticated;
drop trigger if exists atg_calendar_head_role on atg_private.members;
create trigger atg_calendar_head_role after insert or update of role,sector_head,active on atg_private.members for each row execute function atg_private.sync_calendar_head_role();

notify pgrst,'reload schema';
commit;
