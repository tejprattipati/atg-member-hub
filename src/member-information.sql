begin;
create or replace function atg_private.is_org_manager() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from atg_private.members m where m.id=atg_private.current_member_id() and m.active and m.board_member and (m.role in ('President','VP Internal Relations','VP Operations') or exists(select 1 from atg_private.portal_full_access a where a.member_id=m.id)))$$;
revoke all on function atg_private.is_org_manager() from public,anon,authenticated;

create or replace function public.atg_set_member_role(member_input uuid,role_input text,semester_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();m atg_private.members%rowtype;desk text;old_desk text;begin
perform atg_private.require_board();
select * into m from atg_private.members where id=member_input and active for update;
if not found or m.id=actor or m.role='President' then raise exception 'The President and your own role are protected';end if;
if semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' or role_input not in ('Member','Senior Advisor','VP Professional Development','VP Investments','VP Operations','VP Recruitment','VP Internal Relations','VP External Relations','VP Education','TMT Sector Head','Fixed Income Sector Head','Healthcare Sector Head','Industrials Sector Head','REGAL Sector Head','Global Equities Sector Head','Social Media Chair','Events Chair','Operations Chair','Recruitment Chair') then raise exception 'Choose a supported role and semester';end if;
old_desk:=case m.role when 'TMT Sector Head' then 'TMT' when 'Fixed Income Sector Head' then 'Fixed Income / Special Situations' when 'Healthcare Sector Head' then 'Healthcare' when 'Industrials Sector Head' then 'Industrials / Energy' when 'REGAL Sector Head' then 'REGAL' when 'Global Equities Sector Head' then 'Global Equities' end;
desk:=case role_input when 'TMT Sector Head' then 'TMT' when 'Fixed Income Sector Head' then 'Fixed Income / Special Situations' when 'Healthcare Sector Head' then 'Healthcare' when 'Industrials Sector Head' then 'Industrials / Energy' when 'REGAL Sector Head' then 'REGAL' when 'Global Equities Sector Head' then 'Global Equities' end;
update atg_private.members set role=role_input,board_member=role_input like 'VP %',sector_head=desk is not null where id=m.id;
if role_input in ('VP Education','VP Professional Development','VP Internal Relations','VP Operations') then insert into atg_private.education_managers(member_id)values(m.id)on conflict do nothing;
elsif m.role in ('VP Education','VP Professional Development','VP Internal Relations','VP Operations') and not exists(select 1 from atg_private.portal_full_access where member_id=m.id) then delete from atg_private.education_managers where member_id=m.id;end if;

insert into atg_private.member_terms(member_id,semester,standing,sector_head) select m.id,semester_input,atg_private.standing_for(m.id,semester_input),desk is not null where atg_private.standing_for(m.id,semester_input) is not null on conflict(member_id,semester) do update set sector_head=excluded.sector_head;
if old_desk is not null and old_desk is distinct from desk then delete from atg_private.desk_material_editors where member_id=m.id and sector=old_desk;end if;
if desk is not null then insert into atg_private.desk_material_editors(member_id,sector,assigned_by) values(m.id,desk,actor) on conflict(member_id,sector) do nothing;end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'member.role_updated',m.id,jsonb_build_object('previous',m.role,'role',role_input,'semester',semester_input));end $$;
create or replace function public.atg_member_information() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare people jsonb;begin perform atg_private.require_board();select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'role',m.role,'class_year',m.class_year,'active',m.active,'photo_url',m.photo_url,'contact_email',m.contact_email,'phone',m.phone,'linkedin_url',m.linkedin_url) order by m.active desc,m.full_name),'[]'::jsonb) into people from atg_private.members m;return jsonb_build_object('members',people);end $$;
create or replace function public.atg_update_member_information(member_input uuid,details_input jsonb,semester_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();m atg_private.members%rowtype;name_value text:=trim(details_input->>'full_name');year_value int:=(details_input->>'class_year')::int;role_value text:=details_input->>'role';email_value text:=nullif(lower(trim(details_input->>'contact_email')),'');phone_value text:=nullif(trim(details_input->>'phone'),'');linkedin_value text:=nullif(trim(details_input->>'linkedin_url'),'');begin
select * into m from atg_private.members where id=member_input for update;if not found then raise exception 'Choose a member';end if;
if name_value is null or length(name_value) not between 2 and 150 or year_value is null or year_value not between 2015 and 2040 or semester_input is null or semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' or length(coalesce(phone_value,''))>40 or (email_value is not null and email_value !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$') or (linkedin_value is not null and linkedin_value !~ '^https://([a-z]+[.])?linkedin[.]com/in/[^[:space:]]+$') then raise exception 'Check the member’s name, class year and contact details';end if;
if role_value is distinct from m.role then perform public.atg_set_member_role(m.id,role_value,semester_input);end if;
update atg_private.members set full_name=name_value,class_year=year_value,active=active and year_value between 2027 and 2030,contact_email=email_value,phone=phone_value,linkedin_url=linkedin_value where id=m.id;
if year_value is distinct from m.class_year then
 update atg_private.member_terms t set standing=case year_value-(right(t.semester,4)::int+case when t.semester like 'Fall %' then 1 else 0 end) when 0 then 'senior' when 1 then 'junior' when 2 then 'sophomore' when 3 then 'freshman' else t.standing end where t.member_id=m.id and (right(t.semester,4)::int>=2027);
 update atg_private.education_participants set cohort=case when year_value-(right(semester,4)::int+case when semester like 'Fall %' then 1 else 0 end)=3 then 'freshman' else 'sophomore' end where member_id=m.id and active and semester=semester_input and year_value-(right(semester,4)::int+case when semester like 'Fall %' then 1 else 0 end) in (2,3);
end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'member.information_updated',m.id,jsonb_build_object('previous',jsonb_build_object('full_name',m.full_name,'class_year',m.class_year,'role',m.role,'contact_email',m.contact_email,'phone',m.phone,'linkedin_url',m.linkedin_url),'semester',semester_input));end $$;
revoke all on function public.atg_member_information(),public.atg_update_member_information(uuid,jsonb,text) from public,anon,authenticated;grant execute on function public.atg_member_information(),public.atg_update_member_information(uuid,jsonb,text) to authenticated;

notify pgrst,'reload schema';
commit;
