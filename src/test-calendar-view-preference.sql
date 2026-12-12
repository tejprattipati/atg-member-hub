do $$
declare a uuid:=gen_random_uuid();aa uuid:=gen_random_uuid();b uuid:=gen_random_uuid();ba uuid:=gen_random_uuid();blocked boolean;begin
insert into atg_private.members(id,email,full_name,class_year,role)values(a,'view.a.'||left(a::text,8)||'@umich.edu','View Verification A',2029,'Member'),(b,'view.b.'||left(b::text,8)||'@umich.edu','View Verification B',2029,'Member');
insert into auth.users(id,email,email_confirmed_at,aud,role)select v.auth_id,m.email,now(),'authenticated','authenticated'from(values(a,aa),(b,ba))v(member_id,auth_id)join atg_private.members m on m.id=v.member_id;
perform set_config('request.jwt.claim.sub',aa::text,true);if public.atg_calendar_view_preference()->>'view'<>'month' then raise exception 'New member did not default to Month';end if;perform public.atg_calendar_view_preference('save','week');if public.atg_calendar_view_preference()->>'view'<>'week' then raise exception 'Week not saved';end if;
perform set_config('request.jwt.claim.sub',ba::text,true);if public.atg_calendar_view_preference()->>'view'<>'month' then raise exception 'Another member’s preference leaked';end if;perform public.atg_calendar_view_preference('save','day');if public.atg_calendar_view_preference()->>'view'<>'day' then raise exception 'Day not saved';end if;
blocked:=false;begin perform public.atg_calendar_view_preference('save','invalid');exception when others then blocked:=true;end;if not blocked then raise exception 'Invalid view accepted';end if;
if has_function_privilege('anon','public.atg_calendar_view_preference(text,text)','execute') or has_table_privilege('authenticated','atg_private.calendar_preferences','select') then raise exception 'Unsafe preference access';end if;
end $$;
select 'Passed: Month default, Week/Day persistence, per-member isolation, invalid-view rejection and private grants.' as verification;
