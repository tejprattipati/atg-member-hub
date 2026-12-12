do $$
declare pres uuid;pa uuid;guest uuid:=gen_random_uuid();ga uuid:=gen_random_uuid();outsider uuid:=gen_random_uuid();oa uuid:=gen_random_uuid();payload jsonb;eid uuid;series uuid;later uuid;blocked boolean;before_count bigint;details jsonb:='{"title":"Custom rollback verification","starts_local":"2027-03-03T18:30","ends_local":"2027-03-03T19:30","location":"Verification room","required":true}'::jsonb;
begin
select id into pres from atg_private.members where active and role='President';select id into pa from auth.users where email=(select email from atg_private.members where id=pres);
insert into atg_private.members(id,email,full_name,class_year,role) values(guest,'custom.guest.'||left(guest::text,8)||'@umich.edu','Custom Verification Guest',2030,'Member'),(outsider,'custom.other.'||left(outsider::text,8)||'@umich.edu','Custom Verification Other',2030,'Member');
insert into auth.users(id,email,email_confirmed_at,aud,role) select v.auth_id,m.email,now(),'authenticated','authenticated' from(values(guest,ga),(outsider,oa))v(member_id,auth_id) join atg_private.members m on m.id=v.member_id;
insert into atg_private.member_terms(member_id,semester,standing) values(guest,'Winter 2027','freshman'),(outsider,'Winter 2027','freshman');
perform set_config('request.jwt.claim.sub',pa::text,true);select count(*) into before_count from atg_private.notification_outbox;
if jsonb_array_length(public.atg_scheduler_preview('custom','Winter 2027')->'members')<>0 then raise exception 'Custom preset did not start empty';end if;
eid:=(public.atg_scheduler_create('custom',details)->>'id')::uuid;if exists(select 1 from atg_private.calendar_participant_ids(eid)) then raise exception 'Empty custom event auto-invited members';end if;
payload:=public.atg_scheduler_create('custom',details||jsonb_build_object('guest_ids',jsonb_build_array(guest::text)),'{"frequency":"weekly","count":2}');eid:=(payload->>'id')::uuid;series:=(payload->>'series_id')::uuid;
if (select count(*) from atg_private.custom_event_members c join atg_private.events e on e.id=c.event_id where e.series_id=series)<>2 then raise exception 'Series guests not copied';end if;
if not atg_private.calendar_event_visible(guest,eid) or atg_private.calendar_event_visible(outsider,eid) then raise exception 'Custom guest visibility failed';end if;
if not exists(select 1 from atg_private.session_roster(eid) where member_id=guest) or exists(select 1 from atg_private.session_roster(eid) where member_id=outsider) then raise exception 'Custom attendance roster did not follow guests';end if;
perform set_config('request.jwt.claim.sub',ga::text,true);perform public.atg_scheduler_respond(eid,'yes');blocked:=false;begin perform public.atg_scheduler_edit(eid,'update','this',details||jsonb_build_object('guest_ids',jsonb_build_array(outsider::text)));exception when others then blocked:=true;end;if not blocked then raise exception 'Guest edited their own invitation';end if;
perform set_config('request.jwt.claim.sub',pa::text,true);select id into later from atg_private.events where series_id=series and id<>eid;
perform public.atg_scheduler_edit(later,'update','following',details||jsonb_build_object('starts_local','2027-03-10T18:30','ends_local','2027-03-10T19:30','guest_ids',jsonb_build_array(outsider::text)));
if not exists(select 1 from atg_private.calendar_participant_ids(eid) where member_id=guest) or exists(select 1 from atg_private.calendar_participant_ids(later) where member_id=guest) or not exists(select 1 from atg_private.calendar_participant_ids(later) where member_id=outsider) then raise exception 'Guest edit scope changed wrong occurrence';end if;
if (select count(*) from atg_private.notification_outbox)<>before_count then raise exception 'Guest-only changes sent unrequested email';end if;
blocked:=false;begin perform public.atg_scheduler_create('custom',details||'{"guest_ids":["invalid"]}');exception when others then blocked:=true;end;if not blocked then raise exception 'Invalid guest accepted';end if;
perform set_config('request.jwt.claim.sub',oa::text,true);blocked:=false;begin perform public.atg_scheduler_create('custom',details);exception when others then blocked:=true;end;if not blocked then raise exception 'Ordinary member created unrestricted custom event';end if;
end $$;
select 'Passed: Custom starts empty; selected guests only; recurring guest lists; private visibility; RSVP and attendance; scoped guest edits; invalid-guest rejection; Board-only management; no routine emails.' as verification;
