do $$
declare pres uuid;pa uuid;head uuid:=gen_random_uuid();ha uuid:=gen_random_uuid();ordinary uuid:=gen_random_uuid();oa uuid:=gen_random_uuid();p1 uuid;p2 uuid;p3 uuid;blocked boolean;details jsonb:='{"title":"Desk rollback verification","ticker":"VERIFY","exchange":"NYSE","semester":"Winter 2027","stage":"stock_selection"}'::jsonb;obj text;
begin
select id into pres from atg_private.members where active and role='President';select id into pa from auth.users where email=(select email from atg_private.members where id=pres);
insert into atg_private.members(id,email,full_name,class_year,role) values(head,'desk.head.'||left(head::text,8)||'@umich.edu','Desk Verification Head',2029,'Member'),(ordinary,'desk.member.'||left(ordinary::text,8)||'@umich.edu','Desk Verification Member',2030,'Member');
insert into auth.users(id,email,email_confirmed_at,aud,role) select v.auth_id,m.email,now(),'authenticated','authenticated' from(values(head,ha),(ordinary,oa)) v(member_id,auth_id) join atg_private.members m on m.id=v.member_id;
insert into atg_private.member_terms(member_id,semester,standing) values(head,'Winter 2027','sophomore'),(ordinary,'Winter 2027','freshman');
perform set_config('request.jwt.claim.sub',pa::text,true);p1:=public.atg_desk_save_pitch(null,'Healthcare',details);p2:=public.atg_desk_save_pitch(null,'Healthcare',details||'{"ticker":"VERIFY2"}');
perform public.atg_assign_sector_team('Healthcare',jsonb_build_array(jsonb_build_object('member_id',head,'team_role','sector_head'),jsonb_build_object('member_id',ordinary,'team_role','member')),'Winter 2027');
if (select count(*) from atg_private.pitch_team_members where pitch_id in(p1,p2))<>4 then raise exception 'Sector assignment did not update active stocks';end if;
if not exists(select 1 from atg_private.members where id=head and sector_head and role='Healthcare Sector Head') then raise exception 'Sector-head title did not follow assignment';end if;
perform set_config('request.jwt.claim.sub',ha::text,true);p3:=public.atg_desk_save_pitch(null,'Healthcare',details||'{"ticker":"VERIFY3"}');if (select count(*) from atg_private.pitch_team_members where pitch_id=p3)<>2 then raise exception 'New stock did not inherit sector team';end if;
blocked:=false;begin perform public.atg_desk_save_pitch(null,'TMT',details);exception when others then blocked:=true;end;if not blocked then raise exception 'Head edited another sector';end if;
perform public.atg_set_pitch_stage(p3,'diligence');if (select workflow_stage from atg_private.pitches where id=p3)<>'diligence' then raise exception 'Head could not set stage';end if;
obj:=p3||'/'||gen_random_uuid()||'.pdf';insert into storage.objects(bucket_id,name) values('pitch-materials',obj);perform public.atg_desk_save_pitch(p3,'Healthcare',details||jsonb_build_object('deck','storage:pitch-materials/'||obj));if (select deck_url from atg_private.pitches where id=p3) not like 'storage:pitch-materials/%' then raise exception 'Uploaded material not attached';end if;
if not public.atg_material_access(p3,true) then raise exception 'Head cannot upload to own stock';end if;
perform set_config('request.jwt.claim.sub',oa::text,true);if public.atg_material_access(p3,true) or not public.atg_material_access(p3,false) then raise exception 'Material read/write boundaries failed';end if;
blocked:=false;begin perform public.atg_assign_sector_team('Healthcare','[]','Winter 2027');exception when others then blocked:=true;end;if not blocked then raise exception 'Ordinary member assigned sector';end if;
perform set_config('request.jwt.claim.sub',pa::text,true);perform public.atg_assign_sector_team('Healthcare','[]','Winter 2027');if exists(select 1 from atg_private.desk_material_editors where member_id=head and sector='Healthcare') or exists(select 1 from atg_private.pitch_team_members where pitch_id in(p1,p2,p3)) then raise exception 'Clearing sector did not clear active teams and head access';end if;
end $$;
select 'Passed: sector-wide assignment; future stock inheritance; sector-head title/access; own-sector stock editing; stage updates; private material attachments; read/write boundaries; Board-only team management.' as verification;
