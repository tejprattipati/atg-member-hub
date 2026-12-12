begin;
create or replace function atg_private.is_roster_manager() returns boolean language sql stable security definer set search_path='' as $$
select exists(select 1 from atg_private.members where id=atg_private.current_member_id() and active and board_member and role in ('President','VP Internal Relations','VP Internal','VP Operations','VP Ops'))
$$;
create or replace function atg_private.roster_groups(member_input uuid,semester_input text) returns text[] language sql stable security definer set search_path='' as $$
select array_remove(array[
case when m.active then 'general' end,
case when m.active and m.board_member then 'board' end,
case when m.active and (atg_private.education_cohort(m.id,semester_input) is not null or exists(select 1 from atg_private.education_managers em where em.member_id=m.id)) then 'education' end,
case when m.active and exists(select 1 from atg_private.investment_committee r where r.member_id=m.id) then 'ic' end,
case when m.active and exists(select 1 from atg_private.calendar_group_members r where r.member_id=m.id and r.group_key='heads') then 'heads' end,
case when m.active and m.role='Senior Advisor' then 'advisors' end,
case when m.active and m.role like '% Chair' then 'chairs' end],null) from atg_private.members m where m.id=member_input
$$;
revoke all on function atg_private.is_roster_manager(),atg_private.roster_groups(uuid,text) from public,anon,authenticated;
create or replace function public.atg_group_rosters(semester_input text) returns jsonb language plpgsql security definer set search_path='' as $$
declare people jsonb;activity jsonb;begin
if not atg_private.is_roster_manager() then return jsonb_build_object('can_manage',false,'members','[]'::jsonb,'activity','[]'::jsonb);end if;
if semester_input is null or semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' then raise exception 'Choose a valid semester';end if;
perform atg_private.ensure_education_participants(semester_input);
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'role',m.role,'class_year',m.class_year,'active',m.active,'photo_url',m.photo_url,'groups',atg_private.roster_groups(m.id,semester_input),'education_manager',exists(select 1 from atg_private.education_managers em where em.member_id=m.id),'cohort',atg_private.education_cohort(m.id,semester_input),'protected',m.id=atg_private.current_member_id() or m.role='President') order by m.full_name),'[]'::jsonb) into people from atg_private.members m;
select coalesce(jsonb_agg(to_jsonb(q)),'[]'::jsonb) into activity from(select a.created_at,m.full_name,a.details->>'group' as group_key,a.details->>'enabled' as enabled,actor.full_name as actor_name from atg_private.audit_log a join atg_private.members m on m.id=a.subject_id left join atg_private.members actor on actor.id=a.actor_id where a.action='roster.updated' order by a.created_at desc limit 20) q;
return jsonb_build_object('can_manage',true,'members',people,'activity',activity);end $$;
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
revoke all on function public.atg_group_rosters(text),public.atg_update_group_roster(uuid,text,boolean,text,text) from public,anon,authenticated;
grant execute on function public.atg_group_rosters(text),public.atg_update_group_roster(uuid,text,boolean,text,text) to authenticated;
notify pgrst,'reload schema';
commit;
