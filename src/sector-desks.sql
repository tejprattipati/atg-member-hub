begin;
create table if not exists atg_private.sector_team_members(sector text not null,semester text not null,member_id uuid not null references atg_private.members(id),team_role text not null check(team_role in ('member','sector_head')),assigned_by uuid references atg_private.members(id),primary key(sector,semester,member_id));
alter table atg_private.sector_team_members enable row level security;
revoke all on atg_private.sector_team_members from public,anon,authenticated;
-- Preserve existing profile assignments when moving to sector rosters.
insert into atg_private.sector_team_members(sector,semester,member_id,team_role,assigned_by)
select atg_private.desk_key(p.sector),p.semester,t.member_id,case when bool_or(t.team_role='sector_head') then 'sector_head' else 'member' end,min(t.assigned_by::text)::uuid from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where p.semester is not null group by atg_private.desk_key(p.sector),p.semester,t.member_id on conflict do nothing;
create or replace function atg_private.sync_sector_pitch(pitch_input uuid) returns void language plpgsql security definer set search_path='' as $$
declare p atg_private.pitches%rowtype;begin
select * into p from atg_private.pitches where id=pitch_input;
if not exists(select 1 from atg_private.sector_team_members t where t.sector=atg_private.desk_key(p.sector) and t.semester=p.semester) then return;end if;
delete from atg_private.pitch_team_members where pitch_id=p.id;
insert into atg_private.pitch_team_members(pitch_id,member_id,team_role,assigned_by) select p.id,t.member_id,t.team_role,t.assigned_by from atg_private.sector_team_members t join atg_private.members m on m.id=t.member_id and m.active where t.sector=atg_private.desk_key(p.sector) and t.semester=p.semester;
update atg_private.pitches set team=(select string_agg(m.full_name,', ' order by m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id where t.pitch_id=p.id) where id=p.id;
end $$;
create or replace function atg_private.inherit_sector_team() returns trigger language plpgsql security definer set search_path='' as $$begin perform atg_private.sync_sector_pitch(new.id);return new;end $$;
drop trigger if exists atg_pitch_sector_roster on atg_private.pitches;
create trigger atg_pitch_sector_roster after insert or update of sector,semester on atg_private.pitches for each row execute function atg_private.inherit_sector_team();
create or replace function public.atg_sector_teams(semester_input text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();people jsonb;allowed jsonb;begin
if me is null or semester_input is null or semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' then raise exception 'Member access and a semester are required';end if;
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'member_id',m.id,'full_name',m.full_name,'role',m.role,'class_year',m.class_year,'photo_url',m.photo_url,'sector',t.sector,'team_role',t.team_role,'position',case when t.team_role='sector_head' then 'Sector Head' when atg_private.standing_for(m.id,semester_input)='sophomore' then 'Senior Analyst' when atg_private.standing_for(m.id,semester_input)='freshman' then 'Analyst' else m.role end) order by case when t.team_role='sector_head' then 0 else 1 end,m.class_year desc,m.full_name),'[]'::jsonb) into people from atg_private.sector_team_members t join atg_private.members m on m.id=t.member_id and m.active where t.semester=semester_input;
select coalesce(jsonb_agg(sector),'[]'::jsonb) into allowed from(select distinct d.sector from atg_private.desk_material_editors d where d.member_id=me) q;
return jsonb_build_object('members',people,'editable_sectors',allowed,'is_board',(select board_member from atg_private.members where id=me));end $$;
create or replace function public.atg_assign_sector_team(sector_input text,members_input jsonb,semester_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();sector_value text:=atg_private.desk_key(sector_input);entry jsonb;previous jsonb;old_heads uuid[];person uuid;head_any boolean;p record;begin
if sector_value is null or sector_value not in ('TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities') or semester_input is null or semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' or jsonb_typeof(members_input) is distinct from 'array' or jsonb_array_length(members_input)>100 then raise exception 'Choose a sector, semester and member profiles';end if;
perform pg_advisory_xact_lock(hashtext(sector_value||semester_input));
for entry in select * from jsonb_array_elements(members_input) loop
if not exists(select 1 from atg_private.members where id::text=entry->>'member_id' and active and class_year between 2027 and 2030) or coalesce(entry->>'team_role','member') not in ('member','sector_head') then raise exception 'Choose active current member profiles and supported roles';end if;end loop;
if jsonb_array_length(members_input)<>(select count(distinct v->>'member_id') from jsonb_array_elements(members_input) v) then raise exception 'Each member can appear once in this sector';end if;
select coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb),coalesce(array_agg(t.member_id) filter(where t.team_role='sector_head'),'{}') into previous,old_heads from atg_private.sector_team_members t where t.sector=sector_value and t.semester=semester_input;
delete from atg_private.sector_team_members where sector=sector_value and semester=semester_input;
insert into atg_private.sector_team_members(sector,semester,member_id,team_role,assigned_by) select sector_value,semester_input,(v->>'member_id')::uuid,coalesce(v->>'team_role','member'),actor from jsonb_array_elements(members_input) v;
-- Sector-head permissions follow the assigned sector, including desks with no stock yet.
for person in select unnest(old_heads) union select (v->>'member_id')::uuid from jsonb_array_elements(members_input) v where v->>'team_role'='sector_head' loop
if exists(select 1 from atg_private.sector_team_members t where t.sector=sector_value and t.semester=semester_input and t.member_id=person and t.team_role='sector_head') then
 insert into atg_private.desk_material_editors(member_id,sector,assigned_by) values(person,sector_value,actor) on conflict do nothing;
else delete from atg_private.desk_material_editors where member_id=person and sector=sector_value;end if;
select exists(select 1 from atg_private.sector_team_members t where t.member_id=person and t.semester=semester_input and t.team_role='sector_head') into head_any;
update atg_private.members set sector_head=head_any,role=case when head_any then (case (select t.sector from atg_private.sector_team_members t where t.member_id=person and t.semester=semester_input and t.team_role='sector_head' order by t.sector limit 1) when 'Fixed Income / Special Situations' then 'Fixed Income' when 'Industrials / Energy' then 'Industrials' else (select t.sector from atg_private.sector_team_members t where t.member_id=person and t.semester=semester_input and t.team_role='sector_head' order by t.sector limit 1) end)||' Sector Head' when role like '% Sector Head' then 'Member' else role end where id=person and not board_member;
insert into atg_private.member_terms(member_id,semester,standing,sector_head) select person,semester_input,atg_private.standing_for(person,semester_input),head_any where atg_private.standing_for(person,semester_input) is not null on conflict(member_id,semester) do update set sector_head=excluded.sector_head;
if head_any then insert into atg_private.calendar_group_members values('heads',person) on conflict do nothing;else delete from atg_private.calendar_group_members where group_key='heads' and member_id=person;end if;
end loop;
for p in select id from atg_private.pitches x where atg_private.desk_key(x.sector)=sector_value and x.semester=semester_input and x.ic_decision='pending' and not exists(select 1 from atg_private.events e join atg_private.attendance a on a.event_id=e.id and a.status<>'pending' where e.pitch_id=x.id and e.starts_at<now()) loop
 delete from atg_private.pitch_team_members where pitch_id=p.id;
 insert into atg_private.pitch_team_members(pitch_id,member_id,team_role,assigned_by) select p.id,t.member_id,t.team_role,actor from atg_private.sector_team_members t where t.sector=sector_value and t.semester=semester_input;
 update atg_private.pitches set team=(select string_agg(m.full_name,', ' order by m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id where t.pitch_id=p.id) where id=p.id;
end loop;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'sector.team.assigned',actor,jsonb_build_object('sector',sector_value,'semester',semester_input,'previous',previous,'members',members_input));
end $$;
create or replace function public.atg_assign_pitch_team(pitch_input uuid,members_input jsonb,semester_input text) returns void language plpgsql security definer set search_path='' as $$
declare sector_value text;begin perform atg_private.require_board();select sector into sector_value from atg_private.pitches where id=pitch_input;if not found then raise exception 'Pitch not found';end if;perform public.atg_assign_sector_team(sector_value,members_input,semester_input);end $$;
-- Desk meetings also work before a sector has selected its first stock.
create or replace function atg_private.can_manage_desk(member_input uuid,sector_input text) returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from atg_private.members m where m.id=member_input and m.active and (m.board_member or exists(select 1 from atg_private.desk_material_editors d where d.member_id=m.id and d.sector=atg_private.desk_key(sector_input))))$$;
create or replace function public.atg_material_access(pitch_input uuid,write_input boolean default false) returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from atg_private.pitches p where p.id=pitch_input and atg_private.current_member_id() is not null and (not write_input or atg_private.can_manage_desk(atg_private.current_member_id(),p.sector)))$$;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('pitch-materials','pitch-materials',false,26214400,array['application/pdf','application/vnd.ms-powerpoint','application/vnd.openxmlformats-officedocument.presentationml.presentation','application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','text/csv','application/octet-stream']) on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;
drop policy if exists atg_pitch_material_read on storage.objects;
create policy atg_pitch_material_read on storage.objects for select to authenticated using(bucket_id='pitch-materials' and case when split_part(name,'/',1) ~ '^[0-9a-f-]{36}$' then public.atg_material_access(split_part(name,'/',1)::uuid,false) else false end);
drop policy if exists atg_pitch_material_upload on storage.objects;
create policy atg_pitch_material_upload on storage.objects for insert to authenticated with check(bucket_id='pitch-materials' and case when split_part(name,'/',1) ~ '^[0-9a-f-]{36}$' then public.atg_material_access(split_part(name,'/',1)::uuid,true) else false end);
create or replace function atg_private.validate_material(pitch_input uuid,value_input text) returns void language plpgsql security definer set search_path='' as $$
begin
if coalesce(value_input,'')='' then return;end if;
if length(value_input)>2000 then raise exception 'Material link is too long';end if;
if value_input like 'storage:pitch-materials/%' then
if not starts_with(value_input,'storage:pitch-materials/'||pitch_input||'/') or not exists(select 1 from storage.objects o where o.bucket_id='pitch-materials' and o.name=substring(value_input from length('storage:pitch-materials/')+1)) then raise exception 'Upload the file to this pitch first';end if;
elsif value_input !~ '^https://[^[:space:]]+$' then raise exception 'Use an HTTPS material link or upload a file';end if;
end $$;
create or replace function public.atg_desk_save_pitch(pitch_input uuid,sector_input text,details_input jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();sector_value text:=atg_private.desk_key(sector_input);result uuid:=pitch_input;previous jsonb;term text:=details_input->>'semester';begin
if not coalesce(atg_private.can_manage_desk(actor,sector_value),false) then raise exception 'Board or this sector’s head access required';end if;
if sector_value is null or sector_value not in ('TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities') or term is null or term !~ '^(Winter|Summer|Fall) [0-9]{4}$' or length(trim(coalesce(details_input->>'title',''))) not between 1 and 150 or coalesce(details_input->>'ticker','') !~ '^[A-Za-z0-9.^/-]{1,20}$' or length(coalesce(details_input->>'exchange',''))>20 then raise exception 'Check the company name, ticker, exchange and semester';end if;
if result is null then
insert into atg_private.pitches(title,ticker,exchange,sector,status,created_by,semester) values(trim(details_input->>'title'),upper(details_input->>'ticker'),nullif(upper(trim(details_input->>'exchange')),''),sector_value,'active',actor,term) returning id into result;
else
select to_jsonb(p) into previous from atg_private.pitches p where p.id=result and atg_private.desk_key(p.sector)=sector_value for update;if not found then raise exception 'Choose a stock from this sector';end if;
if (previous->>'semester') is distinct from term then raise exception 'The pitch semester cannot be moved here';end if;
update atg_private.pitches set title=trim(details_input->>'title'),ticker=upper(details_input->>'ticker'),exchange=nullif(upper(trim(details_input->>'exchange')),'') where id=result;
end if;
if details_input ? 'deck' then perform atg_private.validate_material(result,details_input->>'deck');update atg_private.pitches set deck_url=nullif(trim(details_input->>'deck'),'') where id=result;end if;
if details_input ? 'model' then perform atg_private.validate_material(result,details_input->>'model');update atg_private.pitches set model_url=nullif(trim(details_input->>'model'),'') where id=result;end if;
if details_input ? 'stage' then perform public.atg_set_pitch_stage(result,details_input->>'stage');end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'desk.stock_saved',result,jsonb_build_object('sector',sector_value,'previous',previous));return result;
end $$;
create or replace function public.atg_set_pitch_stage(pitch_input uuid,stage_input text) returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();p atg_private.pitches%rowtype;begin
select * into p from atg_private.pitches where id=pitch_input for update;
if not found or not coalesce(atg_private.can_manage_desk(me,p.sector),false) then raise exception 'Board or this sector’s head access required';end if;
if stage_input is null or stage_input not in ('stock_selection','diligence','pitching','voting','investment_committee') then raise exception 'Choose a supported stage';end if;
if p.ic_decision='approved' then raise exception 'This stock is IC-approved; record its fund addition instead';end if;
if exists(select 1 from atg_private.vote_polls where pitch_id=p.id and active and opens_at<=now() and (closes_at is null or closes_at>now())) and stage_input<>'voting' then raise exception 'Member voting is open. Close voting before moving to IC';end if;
if stage_input in ('stock_selection','diligence') and (p.presentation_date is not null or exists(select 1 from atg_private.events where pitch_id=p.id and cancelled_at is null)) then raise exception 'The pitch agenda already places this stock in Pitching or later';end if;
update atg_private.pitches set workflow_stage=stage_input where id=p.id;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'pitch.stage.updated',p.id,jsonb_build_object('previous',p.workflow_stage,'stage',stage_input));end $$;
create or replace function public.atg_save_pitch_materials_v2(pitch_input uuid,deck_input text,model_input text,team_input text,exchange_input text) returns void language plpgsql security definer set search_path='' as $$
declare p atg_private.pitches%rowtype;begin select * into p from atg_private.pitches where id=pitch_input;if not found then raise exception 'Pitch not found';end if;perform public.atg_desk_save_pitch(p.id,p.sector,jsonb_build_object('title',p.title,'ticker',p.ticker,'semester',p.semester,'exchange',exchange_input,'deck',deck_input,'model',model_input));end $$;
create or replace function public.atg_board_create_pitch_v3(title_input text,ticker_input text,sector_input text,date_input date,status_input text,members_input jsonb,semester_input text,deck_input text,model_input text,exchange_input text) returns uuid language plpgsql security definer set search_path='' as $$
declare result uuid;begin perform atg_private.require_board();result:=public.atg_desk_save_pitch(null,sector_input,jsonb_build_object('title',title_input,'ticker',ticker_input,'semester',semester_input,'exchange',exchange_input,'deck',deck_input,'model',model_input));if date_input is not null then update atg_private.pitches set presentation_date=date_input where id=result;end if;return result;end $$;
revoke all on function atg_private.can_manage_desk(uuid,text),atg_private.sync_sector_pitch(uuid),atg_private.inherit_sector_team(),atg_private.validate_material(uuid,text) from public,anon,authenticated;
revoke all on function public.atg_sector_teams(text),public.atg_assign_sector_team(text,jsonb,text),public.atg_desk_save_pitch(uuid,text,jsonb),public.atg_material_access(uuid,boolean) from public,anon,authenticated;
grant execute on function public.atg_sector_teams(text),public.atg_assign_sector_team(text,jsonb,text),public.atg_desk_save_pitch(uuid,text,jsonb),public.atg_material_access(uuid,boolean) to authenticated;

create or replace function atg_private.calendar_participant_ids(event_input uuid) returns table(member_id uuid) language sql stable security definer set search_path='' as $$
select m.id from atg_private.events e join atg_private.members m on m.active and m.class_year between 2027 and 2030 where e.id=event_input and case e.event_type
when 'general' then true when 'pitch' then true when 'recruiting' then true
when 'custom' then exists(select 1 from atg_private.custom_event_members c where c.event_id=e.id and c.member_id=m.id)
when 'board_meeting' then m.board_member
when 'sector_meeting' then exists(select 1 from atg_private.calendar_group_members g where g.group_key='heads' and g.member_id=m.id)
when 'ic_meeting' then exists(select 1 from atg_private.investment_committee ic where ic.member_id=m.id)
when 'education' then (atg_private.education_cohort(m.id,e.semester) is not null and (e.education_track='all' or atg_private.education_cohort(m.id,e.semester)=case when e.education_track='prodev' then 'sophomore' else 'freshman' end)) or exists(select 1 from atg_private.education_managers em where em.member_id=m.id)
when 'desk_meeting' then exists(select 1 from atg_private.sector_team_members sm where sm.member_id=m.id and sm.semester=e.semester and sm.sector=e.desk_key) or exists(select 1 from atg_private.desk_material_editors d where d.member_id=m.id and atg_private.desk_key(d.sector)=e.desk_key) or exists(select 1 from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where t.member_id=m.id and p.semester=e.semester and atg_private.desk_key(p.sector)=e.desk_key)
else e.audience='all' or (e.audience='board' and m.board_member) or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and atg_private.standing_for(m.id,e.semester)='freshman') end
$$;

create or replace function atg_private.sync_member_sector_role() returns trigger language plpgsql security definer set search_path='' as $$
declare term text:=case when extract(year from now())<2027 then 'Winter 2027' else (case when extract(month from now())<=4 then 'Winter ' when extract(month from now())<=8 then 'Summer ' else 'Fall ' end)||extract(year from now())::int end;desk text;stock record;begin
if new.active and new.sector_head and new.role like '% Sector Head' then
 desk:=atg_private.desk_key(regexp_replace(new.role,' Sector Head$',''));
 if desk in ('TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities') then
 insert into atg_private.sector_team_members(sector,semester,member_id,team_role,assigned_by) values(desk,term,new.id,'sector_head',coalesce(atg_private.current_member_id(),new.id)) on conflict(sector,semester,member_id) do update set team_role='sector_head';
 for stock in select id from atg_private.pitches where atg_private.desk_key(sector)=desk and semester=term and ic_decision='pending' loop perform atg_private.sync_sector_pitch(stock.id);end loop;
 end if;
elsif old.sector_head and not new.sector_head then
 update atg_private.sector_team_members set team_role='member' where member_id=new.id and semester=term;
 update atg_private.pitch_team_members t set team_role='member' from atg_private.pitches p where p.id=t.pitch_id and p.semester=term and t.member_id=new.id and t.team_role='sector_head';
 delete from atg_private.calendar_group_members where group_key='heads' and member_id=new.id;
end if;return new;end $$;
revoke all on function atg_private.sync_member_sector_role() from public,anon,authenticated;
drop trigger if exists atg_member_sector_role on atg_private.members;
create trigger atg_member_sector_role after update of role,sector_head on atg_private.members for each row execute function atg_private.sync_member_sector_role();

create or replace function public.atg_update_group_roster(member_input uuid,group_input text,enabled_input boolean,semester_input text,detail_input text default '') returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();m atg_private.members%rowtype;before_value jsonb;desk text;begin
if not atg_private.is_roster_manager() then raise exception 'President, VP Internal or VP Operations access required';end if;
if enabled_input is null or group_input is null or semester_input is null or group_input not in ('general','board','education','ic','heads','advisors','chairs') or semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' then raise exception 'Choose a valid group and semester';end if;
select * into m from atg_private.members where id=member_input for update;if not found then raise exception 'Choose a person from the membership database';end if;
if group_input<>'general' and not m.active then raise exception 'Restore general membership before adding this person to a group';end if;
if group_input in ('general','board','heads','advisors','chairs') and (m.id=actor or m.role='President') then raise exception 'Your own organization role and the President are protected';end if;
before_value:=jsonb_build_object('role',m.role,'active',m.active,'groups',atg_private.roster_groups(m.id,semester_input));
case group_input
when 'general' then
 if enabled_input and (m.class_year is null or m.class_year not between 2027 and 2030) then raise exception 'Only Classes of 2027–2030 can be restored to current membership';end if;
 update atg_private.members set active=enabled_input where id=m.id;
when 'board' then
 if enabled_input then
 if detail_input not in ('VP Professional Development','VP Investments','VP Operations','VP Recruitment','VP Internal Relations','VP External Relations','VP Education') then raise exception 'Choose a Board title';end if;
 update atg_private.members set role=detail_input,board_member=true,sector_head=false where id=m.id;
 else update atg_private.members set board_member=false,role=case when role like 'VP %' then 'Member' else role end where id=m.id;end if;
when 'education' then
 if not enabled_input and exists(select 1 from atg_private.education_managers where member_id=m.id) then raise exception 'Education instructors retain manager access; manage their staff permissions separately';end if;
 if enabled_input and detail_input not in ('freshman','sophomore') then raise exception 'Choose an Education track';end if;
 insert into atg_private.education_participants(member_id,semester,cohort,active) values(m.id,semester_input,case when detail_input='sophomore' then 'sophomore' else 'freshman' end,enabled_input) on conflict(member_id,semester) do update set active=excluded.active,cohort=case when enabled_input then excluded.cohort else atg_private.education_participants.cohort end;
when 'ic' then
 if enabled_input then insert into atg_private.investment_committee(member_id) values(m.id) on conflict do nothing;else delete from atg_private.investment_committee where member_id=m.id;end if;
when 'heads' then
 if enabled_input then
 if detail_input not in ('TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities') then raise exception 'Choose a sector';end if;
 if m.board_member then raise exception 'Remove the Board role before assigning an organization sector-head role';end if;
 delete from atg_private.desk_material_editors where member_id=m.id and sector<>detail_input;
 desk:=case detail_input when 'Fixed Income / Special Situations' then 'Fixed Income' when 'Industrials / Energy' then 'Industrials' else detail_input end;
 update atg_private.members set sector_head=true,role=desk||' Sector Head' where id=m.id;
 insert into atg_private.calendar_group_members values('heads',m.id) on conflict do nothing;
 insert into atg_private.desk_material_editors(member_id,sector,assigned_by) values(m.id,detail_input,actor) on conflict(member_id,sector) do nothing;
 else
 update atg_private.members set sector_head=false,role=case when role like '% Sector Head' then 'Member' else role end where id=m.id;
 delete from atg_private.calendar_group_members where group_key='heads' and member_id=m.id;
 update atg_private.sector_team_members set team_role='member' where member_id=m.id and semester=semester_input;
 delete from atg_private.desk_material_editors where member_id=m.id;
 update atg_private.pitch_team_members t set team_role='member' from atg_private.pitches p where t.pitch_id=p.id and p.semester=semester_input and t.member_id=m.id and t.team_role='sector_head';
 end if;
 insert into atg_private.member_terms(member_id,semester,standing,sector_head) select m.id,semester_input,atg_private.standing_for(m.id,semester_input),enabled_input where atg_private.standing_for(m.id,semester_input) is not null on conflict(member_id,semester) do update set sector_head=excluded.sector_head;
when 'advisors' then
 if enabled_input and (m.board_member or m.sector_head) then raise exception 'Remove the current Board or sector-head role before assigning Senior Advisor';end if;
 update atg_private.members set role=case when enabled_input then 'Senior Advisor' when role='Senior Advisor' then 'Member' else role end where id=m.id;
when 'chairs' then
 if enabled_input then
 if detail_input not in ('Social Media Chair','Events Chair','Operations Chair','Recruitment Chair') then raise exception 'Choose a Chair title';end if;
 if m.board_member or m.sector_head then raise exception 'Remove the current Board or sector-head role before assigning a Chair';end if;
 update atg_private.members set role=detail_input where id=m.id;
 else update atg_private.members set role=case when role like '% Chair' then 'Member' else role end where id=m.id;end if;
end case;
if group_input='board' and enabled_input and m.sector_head then
 delete from atg_private.desk_material_editors where member_id=m.id;
 update atg_private.member_terms set sector_head=false where member_id=m.id and semester=semester_input;
 update atg_private.pitch_team_members t set team_role='member' from atg_private.pitches p where p.id=t.pitch_id and p.semester=semester_input and t.member_id=m.id and t.team_role='sector_head';
end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'roster.updated',m.id,jsonb_build_object('group',group_input,'enabled',enabled_input,'semester',semester_input,'detail',detail_input,'previous',before_value));
end $$;
notify pgrst,'reload schema';
commit;
