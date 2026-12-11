begin;
-- Private Education roster controls. Only the two existing education managers can use them.
create or replace function public.atg_education_roster(semester_input text) returns jsonb language plpgsql security definer set search_path='' as $$
declare participants jsonb;candidates jsonb;begin
if not atg_private.is_education_manager() then raise exception 'Education manager access required';end if;
perform atg_private.ensure_education_participants(semester_input);
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'cohort',p.cohort,'class_year',m.class_year) order by m.full_name),'[]'::jsonb) into participants from atg_private.education_participants p join atg_private.members m on m.id=p.member_id where p.semester=semester_input and p.active and m.active;
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'cohort',atg_private.standing_for(m.id,semester_input),'class_year',m.class_year) order by m.full_name),'[]'::jsonb) into candidates from atg_private.members m where m.active and atg_private.standing_for(m.id,semester_input) in ('freshman','sophomore') and not exists(select 1 from atg_private.education_participants p where p.member_id=m.id and p.semester=semester_input and p.active);
return jsonb_build_object('participants',participants,'candidates',candidates);end $$;

create or replace function public.atg_set_education_participant(member_input uuid,semester_input text,active_input boolean,reason_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();cohort_value text;previous jsonb;begin
if not atg_private.is_education_manager() then raise exception 'Education manager access required';end if;
if semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' or active_input is null or length(trim(coalesce(reason_input,''))) not between 5 and 2000 then raise exception 'Choose a semester and include a reason';end if;
perform 1 from atg_private.members where id=member_input and active for update;if not found then raise exception 'Active member not found';end if;
cohort_value:=atg_private.standing_for(member_input,semester_input);if cohort_value is null or cohort_value not in ('freshman','sophomore') then raise exception 'Education participants must be freshmen or sophomores';end if;
select to_jsonb(p) into previous from atg_private.education_participants p where p.member_id=member_input and p.semester=semester_input;
insert into atg_private.education_participants(member_id,semester,cohort,active) values(member_input,semester_input,cohort_value,active_input) on conflict(member_id,semester) do update set active=excluded.active,cohort=excluded.cohort;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'education.participant_updated',member_input,jsonb_build_object('semester',semester_input,'active',active_input,'cohort',cohort_value,'previous',previous,'reason',trim(reason_input)));end $$;

create or replace function public.atg_board_notifications(semester_input text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare items jsonb;begin perform atg_private.require_board();
select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc),'[]'::jsonb) into items from(select o.id,m.full_name as recipient_name,o.category,o.created_at,o.sent_at,o.cancelled_at,o.attempts,o.available_at,o.last_error,case when o.sent_at is not null then 'sent' when o.cancelled_at is not null then 'cancelled' when o.attempts>=8 then 'failed' when o.claimed_at>now()-interval '20 minutes' then 'sending' when o.last_error is not null then 'deferred' else 'queued' end as status from atg_private.notification_outbox o join atg_private.members m on m.id=o.recipient_member_id left join atg_private.excuse_requests r on o.category='excuse_denied' and r.id=o.source_id left join atg_private.events e on e.id=r.event_id where coalesce(o.payload->>'semester',e.semester)=semester_input order by o.created_at desc limit 200) q;
return items;end $$;

create or replace function public.atg_retry_notification(notification_input uuid,reason_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();r atg_private.notification_outbox%rowtype;begin
if length(trim(coalesce(reason_input,''))) not between 5 and 2000 then raise exception 'Include a retry reason';end if;
select * into r from atg_private.notification_outbox where id=notification_input for update;
if not found or r.sent_at is not null or r.cancelled_at is not null then raise exception 'Only an unsent active notice can be retried';end if;
if r.claimed_at>now()-interval '20 minutes' then raise exception 'This notice is already being sent';end if;
update atg_private.notification_outbox set attempts=0,available_at=now(),claimed_at=null,claim_token=null,last_error=null where id=r.id;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'notification.retry_requested',r.recipient_member_id,jsonb_build_object('notification_id',r.id,'reason',trim(reason_input)));end $$;

create or replace function public.atg_role_activity() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare items jsonb;begin if not atg_private.is_org_manager() then raise exception 'President or VP Internal Relations access required';end if;
select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc),'[]'::jsonb) into items from(select a.created_at,m.full_name as member_name,actor.full_name as actor_name,a.details->>'previous' as previous_role,a.details->>'role' as role,a.details->>'semester' as semester from atg_private.audit_log a join atg_private.members m on m.id=a.subject_id left join atg_private.members actor on actor.id=a.actor_id where a.action='member.role_updated' order by a.created_at desc limit 50) q;return items;end $$;
revoke all on function public.atg_education_roster(text),public.atg_set_education_participant(uuid,text,boolean,text),public.atg_board_notifications(text),public.atg_retry_notification(uuid,text),public.atg_role_activity() from public,anon;
grant execute on function public.atg_education_roster(text),public.atg_set_education_participant(uuid,text,boolean,text),public.atg_board_notifications(text),public.atg_retry_notification(uuid,text),public.atg_role_activity() to authenticated;
notify pgrst,'reload schema';
commit;
