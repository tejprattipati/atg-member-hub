begin;
alter table atg_private.pitches add column if not exists team_key text,add column if not exists source_note text;
-- Each team keeps one current stock, including parallel teams within a sector.
create or replace function atg_private.pitch_single_current()returns trigger language plpgsql security definer set search_path='' as $$
declare scope_key text:=coalesce(new.team_key,atg_private.desk_key(new.sector));begin
perform pg_advisory_xact_lock(hashtext('current-pitch:'||scope_key));
if new.archived_at is null and new.added_to_fund_at is null and new.ic_decision<>'declined' and exists(select 1 from atg_private.pitches p where p.id<>new.id and coalesce(p.team_key,atg_private.desk_key(p.sector))=scope_key and p.archived_at is null and p.added_to_fund_at is null and p.ic_decision<>'declined')then raise exception 'This team already has a current pitch. Update or replace it instead.';end if;return new;end $$;
drop trigger if exists pitch_single_current on atg_private.pitches;
create trigger pitch_single_current before insert or update of sector,semester,team_key,ic_decision,added_to_fund_at,archived_at on atg_private.pitches for each row execute function atg_private.pitch_single_current();
-- Extend the current functions in place, preserving the current permissions and vote protections.
do $$declare def text;begin
select pg_get_functiondef('atg_private.pitch_workspace_internal()'::regprocedure)into def;
if position('p.team_key' in def)=0 then def:=replace(def,'select p.id,p.title','select p.id,p.team_key,p.source_note,p.title');execute def;end if;
select pg_get_functiondef('atg_private.sync_sector_pitch(uuid)'::regprocedure)into def;
if position('p.team_key' in def)=0 then def:=replace(def,'if not exists(select 1 from atg_private.sector_team_members', 'if p.team_key is not null then return;end if; if not exists(select 1 from atg_private.sector_team_members');execute def;end if;
select pg_get_functiondef('public.atg_assign_sector_team(text,jsonb,text)'::regprocedure)into def;
if position('x.team_key is null' in def)=0 then def:=replace(def,$str$x.ic_decision='pending'$str$, $str$x.team_key is null and x.ic_decision='pending'$str$);execute def;end if;
select pg_get_functiondef('public.atg_desk_save_pitch(uuid,text,jsonb)'::regprocedure)into def;
if position('details_input->>''team_key''' in def)=0 then
 def:=replace(def,'if result is null then', $patch$if result is null and details_input->>'team_key' is not null and not exists(select 1 from atg_private.pitches p where p.team_key=details_input->>'team_key' and atg_private.desk_key(p.sector)=sector_value and (exists(select 1 from atg_private.members m where m.id=actor and m.board_member) or exists(select 1 from atg_private.pitch_team_members t where t.pitch_id=p.id and t.member_id=actor and t.team_role='sector_head'))) then raise exception 'Choose an existing team from this sector';end if;
if result is null then$patch$);
 def:=replace(def,'status,created_by,semester) values','status,created_by,semester,team_key) values');
 def:=replace(def,$str$sector_value,'active',actor,term) returning$str$, $str$sector_value,'active',actor,term,nullif(details_input->>'team_key','')) returning$str$);
 def:=replace(def,'returning id into result;', $patch$returning id into result;
if details_input->>'team_key' is not null then
insert into atg_private.pitch_team_members(pitch_id,member_id,team_role,assigned_by) select result,t.member_id,t.team_role,actor from atg_private.pitch_team_members t where t.pitch_id=(select p.id from atg_private.pitches p where p.team_key=details_input->>'team_key' and p.id<>result order by p.created_at desc limit 1);
update atg_private.pitches p set team=(select string_agg(m.full_name,', ' order by m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id where t.pitch_id=result) where p.id=result;
end if;$patch$);execute def;
end if;
select pg_get_functiondef('public.atg_replace_desk_pitch(uuid,jsonb)'::regprocedure)into def;
if position('p.team_key' in def)=0 then def:=replace(def,'result:=public.atg_desk_save_pitch(null,p.sector,details_input);',$str$result:=public.atg_desk_save_pitch(null,p.sector,details_input||jsonb_build_object('team_key',p.team_key));$str$);execute def;end if;
end $$;

create or replace function public.atg_assign_pitch_team(pitch_input uuid,members_input jsonb,semester_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();entry jsonb;previous jsonb;
begin
 if not exists(select 1 from atg_private.pitches where id=pitch_input and team_key is not null) then perform public.atg_assign_sector_team((select sector from atg_private.pitches where id=pitch_input),members_input,semester_input);return;end if;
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

do $$declare def text;begin
select pg_get_functiondef('public.atg_desk_save_pitch(uuid,text,jsonb)'::regprocedure)into def;
if position('Choose a sector team before selecting a stock' in def)=0 then
 def:=replace(def,'if result is null then', $patch$if result is null and nullif(details_input->>'team_key','') is null and exists(select 1 from atg_private.pitches p where p.team_key is not null and atg_private.desk_key(p.sector)=sector_value)then raise exception 'Choose a sector team before selecting a stock';end if;
if result is null then$patch$);execute def;end if;end $$;
commit;
