begin;
do $$
declare m record; uid uuid; payload jsonb; blocked boolean; member_id uuid:=gen_random_uuid(); auth_id uuid:=gen_random_uuid();
begin
 for m in select * from atg_private.members where active and full_name in ('Tej Prattipati','Chris Louie','Ava Goldsmith','Amelia Kayi') loop
  select id into uid from auth.users where lower(email)=lower(m.email);
  if uid is null then uid:=gen_random_uuid();insert into auth.users(id,email,email_confirmed_at,aud,role) values(uid,m.email,now(),'authenticated','authenticated');end if;
  perform set_config('request.jwt.claim.sub',uid::text,true);
  payload:=public.atg_ops_access('Winter 2027');
  if (payload->>'education_manager')::boolean is not true or (payload->>'education_visible')::boolean is not true then raise exception 'Missing Education manager: %',m.full_name;end if;
  if m.full_name in ('Ava Goldsmith','Amelia Kayi') and (payload->>'org_manager')::boolean is not true then raise exception 'Missing full access: %',m.full_name;end if;
  if (public.atg_education_dashboard('Winter 2027')->>'is_manager')::boolean is not true then raise exception 'Missing Education response access';end if;
 end loop;
 if (select count(*) from atg_private.members where active and full_name in ('Tej Prattipati','Chris Louie','Ava Goldsmith','Amelia Kayi'))<>4 then raise exception 'Expected all four managers';end if;
 insert into atg_private.members(id,email,full_name,class_year,role,board_member) values(member_id,'education.access.test@umich.edu','Education Access Test',2029,'VP Investments',true);
 insert into auth.users(id,email,email_confirmed_at,aud,role) values(auth_id,'education.access.test@umich.edu',now(),'authenticated','authenticated');
 perform set_config('request.jwt.claim.sub',auth_id::text,true);
 if (public.atg_ops_access('Winter 2027')->>'education_visible')::boolean then raise exception 'Unenrolled Board member saw Education';end if;
 blocked:=false;begin perform public.atg_education_dashboard('Winter 2027');exception when others then if sqlerrm='Education participant access required' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'Unenrolled Board member could fetch Education';end if;
 insert into atg_private.education_participants(member_id,semester,cohort) values(member_id,'Winter 2027','sophomore');
 payload:=public.atg_education_dashboard('Winter 2027');
 if (payload->>'is_manager')::boolean or jsonb_array_length(payload->'results')<>0 or jsonb_array_length(payload->'participants')<>0 then raise exception 'Participant saw private manager data';end if;
 if has_table_privilege('authenticated','atg_private.portal_full_access','select') then raise exception 'Private management tag exposed';end if;
end $$;
select 'PASSED: four Education managers, explicit full access, untagged Board denial, participant privacy' as result;
rollback;
