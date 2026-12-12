from pathlib import Path
p=Path(__file__).parent
s=(p/'scheduler.sql').read_text()
def func(name):
 a=s.index('create or replace function '+name+'(');b=s.index('end $$;',a)+len('end $$;') if 'language plpgsql' in s[a:s.index('as $$',a)] else s.index('$$;',s.index('as $$',a)+5)+3
 return s[a:b]
header='''begin;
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
'''
groups=func('atg_private.calendar_groups_for').replace("('other','Club event'", "('custom','Custom','custom','freshman',null::text),('other','Club event'")
key=func('atg_private.calendar_group_key').replace("when 'recruiting' then 'recruiting'", "when 'recruiting' then 'recruiting' when 'custom' then 'custom'")
participants=func('atg_private.calendar_participant_ids').replace("when 'board_meeting' then", "when 'custom' then exists(select 1 from atg_private.custom_event_members c where c.event_id=e.id and c.member_id=m.id)\nwhen 'board_meeting' then")
create=func('public.atg_scheduler_create').replace('first_value:=coalesce', "if g.event_type='custom' then perform atg_private.set_custom_guests(event_value,coalesce(details_input->'guest_ids','[]'::jsonb));end if;\n first_value:=coalesce")
edit=func('public.atg_scheduler_edit').replace("if notify_needed then", "if action_input='update' and e.event_type='custom' and details_input ? 'guest_ids' then perform atg_private.set_custom_guests(e.id,details_input->'guest_ids');end if;\nif notify_needed then")
roster=func('atg_private.session_roster').replace("or (e.event_type='other'", "or (e.event_type='custom' and e.required and exists(select 1 from atg_private.custom_event_members c where c.event_id=e.id and c.member_id=m.id))\nor (e.event_type='other'")
(p/'custom-meetings.sql').write_text(header+'\n'.join([groups,key,participants,create,edit,roster])+"\nnotify pgrst,'reload schema';\ncommit;\n")
