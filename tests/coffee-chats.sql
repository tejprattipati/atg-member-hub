do $$
declare pres uuid;pres_auth uuid;f uuid:=gen_random_uuid();fa uuid:=gen_random_uuid();winter uuid:=gen_random_uuid();wa uuid:=gen_random_uuid();host uuid:=gen_random_uuid();ha uuid:=gen_random_uuid();outsider uuid:=gen_random_uuid();oa uuid:=gen_random_uuid();w date:=date_trunc('week',now()at time zone 'America/Detroit')::date;a uuid;strike uuid;lid uuid;appeal uuid;e uuid;n int;data jsonb;blocked boolean;token text:=repeat('c',64);
begin
select id into pres from atg_private.members where active and role='President';select id into pres_auth from auth.users where email=(select email from atg_private.members where id=pres);
insert into atg_private.members(id,email,full_name,class_year,role)values(f,'coffee.test.fall@umich.edu','Verification Fall',2030,'Member'),(winter,'coffee.test.winter@umich.edu','Verification Winter',2030,'Member'),(host,'coffee.test.host@umich.edu','Verification Host',2028,'Member'),(outsider,'coffee.test.other@umich.edu','Verification Other',2028,'Member');
insert into auth.users(id,email,email_confirmed_at,aud,role)values(fa,'coffee.test.fall@umich.edu',now(),'authenticated','authenticated'),(wa,'coffee.test.winter@umich.edu',now(),'authenticated','authenticated'),(ha,'coffee.test.host@umich.edu',now(),'authenticated','authenticated'),(oa,'coffee.test.other@umich.edu',now(),'authenticated','authenticated');
insert into atg_private.member_terms(member_id,semester,standing)values(f,'Winter 2090','freshman'),(winter,'Winter 2090','freshman'),(host,'Winter 2090','junior');
insert into atg_private.coffee_terms values('Winter 2090',w,w+30,true);
insert into atg_private.coffee_enrollment values(f,'Winter 2090','fall',true),(winter,'Winter 2090','winter',true);
update atg_private.coffee_hosts set active=false;
insert into atg_private.coffee_hosts(member_id,firm,position)values(host,'Verified Bank','Incoming analyst'),(pres,'ATG Board','President')on conflict(member_id)do update set active=true;
n:=atg_private.coffee_generate('Winter 2090',w);if n<>3 then raise exception 'Wrong weekly targets: %',n;end if;
if(select count(*)from atg_private.coffee_assignments where student_id=f and week_of=w)<>1 or(select count(*)from atg_private.coffee_assignments where student_id=winter and week_of=w)<>2 then raise exception 'Fall/Winter quotas failed';end if;
if(select count(*)from atg_private.coffee_assignments where host_id=host and week_of=w)>1 then raise exception 'Non-Board host overbooked';end if;
if atg_private.coffee_generate('Winter 2090',w)<>0 then raise exception 'Duplicate weekly generation';end if;
perform set_config('request.jwt.claim.sub',fa::text,true);data:=public.atg_coffee_workspace('Winter 2090');if jsonb_array_length(data->'assignments')<>1 or jsonb_array_length(data->'students')<>0 then raise exception 'Student workspace leaked other assignments or private cohorts';end if;
select id into a from atg_private.coffee_assignments where student_id=f and week_of=w;perform public.atg_coffee_confirm(a,true);
if(select host_confirmed_at from atg_private.coffee_assignments where id=a)is not null then raise exception 'Student confirmed host';end if;
perform set_config('request.jwt.claim.sub',oa::text,true);blocked:=false;begin perform public.atg_coffee_confirm(a,true);exception when others then blocked:=true;end;if not blocked then raise exception 'Unrelated member confirmed chat';end if;
blocked:=false;begin perform public.atg_coffee_config('Winter 2090','student',f,'{"intake":"winter","active":true}');exception when others then blocked:=true;end;if not blocked then raise exception 'Non-Board changed private intake';end if;
-- Three unconfirmed, unexcused past chats yield exactly one strike; the first two do not.
insert into atg_private.coffee_assignments(semester,week_of,student_id,host_id,slot,due_at)select 'Winter 2090',w-i*7,f,pres,1,now()-i*interval '7 days'from generate_series(1,3)i;
perform atg_private.coffee_tick();select count(*)into n from atg_private.manual_strikes where member_id=f and semester='Winter 2090'and source_kind='coffee'and voided_at is null;if n<>1 then raise exception 'Expected one coffee strike, got %',n;end if;
select id into strike from atg_private.manual_strikes where member_id=f and source_kind='coffee'and voided_at is null;
insert into atg_private.strike_appeal_links(member_id,semester,category,token_hash)values(f,'Winter 2090','membership',encode(extensions.digest(token,'sha256'),'hex'))returning id into lid;
blocked:=false;begin perform public.atg_strike_appeal_context(token);exception when others then blocked:=true;end;if not blocked then raise exception 'Appeal link accepted wrong account';end if;
perform set_config('request.jwt.claim.sub',fa::text,true);appeal:=public.atg_submit_strike_appeal(token,strike,'Please review this verification strike.');
blocked:=false;begin perform public.atg_submit_strike_appeal(token,strike,'Duplicate appeal must not be accepted.');exception when others then blocked:=true;end;if not blocked then raise exception 'Duplicate appeal accepted';end if;
perform set_config('request.jwt.claim.sub',pres_auth::text,true);perform public.atg_review_strike_appeal(appeal,'approved','Verification: completion was documented.');if(select voided_at from atg_private.manual_strikes where id=strike)is null then raise exception 'Approved appeal did not void strike';end if;
perform atg_private.coffee_tick();if(select voided_at from atg_private.manual_strikes where id=strike)is null then raise exception 'Clock resurrected Board-voided strike';end if;
-- Roll-call finalization only fills missing attendees; approved and pending excuses are respected.
e:=public.atg_create_event_v5('Verification roll call','general',now()-interval '3 days',null,'Ross','Winter 2090',true,null,'freshman');
insert into atg_private.excuse_requests(event_id,member_id,reason,status)values(e,winter,'Verification approved absence','approved');
data:=public.atg_finalize_attendance(e);if(select status from atg_private.attendance where event_id=e and member_id=f)<>'unexcused' or(select status from atg_private.attendance where event_id=e and member_id=winter)<>'excused'then raise exception 'Automatic attendance filling failed';end if;
if has_table_privilege('authenticated','atg_private.coffee_enrollment','select')or has_table_privilege('authenticated','atg_private.strike_appeal_links','select')then raise exception 'Private tables exposed';end if;
end $$;
select 'Passed: weekly targets, host capacity, deduplication, private cohorts, participant confirmations, third-miss strike, member-bound appeals, duplicate appeals, Board correction, roll-call filling and table protections.'as verification;
