begin;
alter table atg_private.notification_outbox drop constraint if exists notification_outbox_category_check;
alter table atg_private.notification_outbox add constraint notification_outbox_category_check check(category in ('excuse_denied','attendance_warning','membership_strike','sector_head_strike','membership_review','sector_head_review','discipline_decision','test'));
alter table atg_private.notification_outbox add column if not exists notification_key text,add column if not exists payload jsonb not null default '{}'::jsonb,add column if not exists available_at timestamptz not null default now(),add column if not exists claim_token uuid,add column if not exists claimed_at timestamptz,add column if not exists attempts int not null default 0,add column if not exists last_error text,add column if not exists cancelled_at timestamptz;
create unique index if not exists atg_notification_key on atg_private.notification_outbox(notification_key) where notification_key is not null;

create or replace function atg_private.queue_notice(member_input uuid,category_input text,key_input text,payload_input jsonb) returns void language sql security definer set search_path='' as $$
insert into atg_private.notification_outbox(recipient_member_id,category,source_id,notification_key,payload) values(member_input,category_input,md5(key_input)::uuid,key_input,payload_input) on conflict do nothing
$$;
revoke all on function atg_private.queue_notice(uuid,text,text,jsonb) from public,anon,authenticated;

create or replace function atg_private.collect_attendance_notifications() returns void language plpgsql security definer set search_path='' as $$
declare a record;term record;m record;p jsonb;kind text;n int;c record;b record;begin
perform pg_advisory_xact_lock(hashtext('atg-attendance-notifications'));
for a in select id from atg_private.quiz_attempts where submitted_at is null and expires_at<=now() loop perform atg_private.grade_quiz(a.id);end loop;
for term in select distinct semester from atg_private.events where starts_at<=now() and starts_at>now()-interval '90 days' union select distinct semester from atg_private.manual_strikes where recorded_at>now()-interval '90 days' loop
perform atg_private.refresh_discipline_cases(term.semester);
for m in select id,full_name from atg_private.members where active and atg_private.standing_for(id,term.semester) in ('freshman','sophomore') loop
p:=atg_private.attendance_policy(m.id,term.semester);
foreach kind in array array['excused','unexcused'] loop
n:=coalesce((p->>(kind||'_absences'))::int,0);
if n>=coalesce((p->>(kind||'_limit'))::int,2) then perform atg_private.queue_notice(m.id,'attendance_warning','warning:'||m.id||':'||term.semester||':'||kind,jsonb_build_object('member_name',m.full_name,'semester',term.semester,'allowance',kind,'policy',p));end if;
end loop;
foreach kind in array array['membership','sector_head'] loop
n:=coalesce((p->>(kind||'_strikes'))::int,0);
if n>0 then perform atg_private.queue_notice(m.id,kind||'_strike','strike:'||m.id||':'||term.semester||':'||kind||':'||n,jsonb_build_object('member_name',m.full_name,'semester',term.semester,'count',n,'policy',p));end if;
end loop;end loop;end loop;
for c in select x.*,person.full_name from atg_private.discipline_cases x join atg_private.members person on person.id=x.member_id where x.status='pending' and person.active loop
for b in select id from atg_private.members where active and board_member loop perform atg_private.queue_notice(b.id,c.category||'_review','review:'||c.id||':'||b.id,jsonb_build_object('case_id',c.id,'member_name',c.full_name,'semester',c.semester,'category',c.category,'count',c.trigger_count));end loop;
end loop;
for c in select x.*,person.full_name from atg_private.discipline_cases x join atg_private.members person on person.id=x.member_id where x.status in ('retained','removed') and x.decided_at>now()-interval '30 days' loop
perform atg_private.queue_notice(c.member_id,'discipline_decision','decision:'||c.id,jsonb_build_object('case_id',c.id,'member_name',c.full_name,'semester',c.semester,'category',c.category,'decision',c.status,'note',c.decision_note));end loop;
end $$;
revoke all on function atg_private.collect_attendance_notifications() from public,anon,authenticated;

create or replace function public.atg_notification_batch(limit_input int default 10) returns jsonb language plpgsql security definer set search_path='' as $$
declare r record;p jsonb;items jsonb:='[]'::jsonb;token uuid;valid boolean;begin
perform atg_private.collect_attendance_notifications();
for r in select o.*,m.email,m.full_name,m.active from atg_private.notification_outbox o join atg_private.members m on m.id=o.recipient_member_id where o.sent_at is null and o.cancelled_at is null and o.attempts<8 and o.available_at<=now() and (o.claimed_at is null or o.claimed_at<now()-interval '20 minutes') order by o.created_at for update of o skip locked limit least(greatest(limit_input,1),20) loop
valid:=r.email ~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{1,31}@umich[.]edu$' and (r.active or r.category='discipline_decision');p:=r.payload;
if r.category='excuse_denied' then
select jsonb_build_object('member_name',r.full_name,'event_title',e.title,'semester',e.semester,'note',x.decision_note,'event_date',e.starts_at) into p from atg_private.excuse_requests x join atg_private.events e on e.id=x.event_id where x.id=r.source_id and x.status='denied';valid:=valid and p is not null;
elsif r.category in ('membership_strike','sector_head_strike') then
valid:=valid and coalesce((atg_private.attendance_policy(r.recipient_member_id,p->>'semester')->>case when r.category='membership_strike' then 'membership_strikes' else 'sector_head_strikes' end)::int,0)=coalesce((p->>'count')::int,-1);
elsif r.category='attendance_warning' then
valid:=valid and coalesce((atg_private.attendance_policy(r.recipient_member_id,p->>'semester')->>((p->>'allowance')||'_absences'))::int,0)>=coalesce((p->'policy'->>((p->>'allowance')||'_limit'))::int,2);
elsif r.category in ('membership_review','sector_head_review') then
valid:=valid and exists(select 1 from atg_private.discipline_cases c where c.id=(p->>'case_id')::uuid and c.status='pending');
end if;
if not coalesce(valid,false) then update atg_private.notification_outbox set cancelled_at=now(),last_error='Record no longer eligible' where id=r.id;continue;end if;
token:=gen_random_uuid();update atg_private.notification_outbox set payload=p,claim_token=token,claimed_at=now(),attempts=attempts+1 where id=r.id;
items:=items||jsonb_build_array(jsonb_build_object('id',r.id,'claim_token',token,'email',lower(r.email),'recipient_name',r.full_name,'category',r.category,'payload',p));
end loop;return items;end $$;

create or replace function public.atg_notification_ack(id_input uuid,token_input uuid,sent_input boolean,error_input text default null) returns void language plpgsql security definer set search_path='' as $$
begin update atg_private.notification_outbox set sent_at=case when sent_input then now() else null end,claimed_at=null,claim_token=null,last_error=case when sent_input then null else left(coalesce(error_input,'Delivery deferred'),200) end,available_at=case when sent_input then available_at else now()+least(360,power(2,least(attempts,7))::int*5)*interval '1 minute' end where id=id_input and claim_token=token_input and sent_at is null;end $$;

create or replace function public.atg_notification_test() returns void language plpgsql security definer set search_path='' as $$
declare m record;begin select id,full_name into m from atg_private.members where active and role='President';if not found then raise exception 'President not found';end if;perform atg_private.queue_notice(m.id,'test','test:'||gen_random_uuid(),jsonb_build_object('member_name',m.full_name));end $$;
revoke all on function public.atg_notification_batch(int),public.atg_notification_ack(uuid,uuid,boolean,text),public.atg_notification_test() from public,anon,authenticated;
grant execute on function public.atg_notification_batch(int),public.atg_notification_ack(uuid,uuid,boolean,text),public.atg_notification_test() to service_role;
commit;
