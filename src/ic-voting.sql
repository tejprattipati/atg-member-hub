begin;
alter table atg_private.pitches add column if not exists added_to_fund_at timestamptz,add column if not exists added_to_fund_by uuid references atg_private.members(id),add column if not exists ic_recorded_at timestamptz,add column if not exists ic_recorded_by uuid references atg_private.members(id);
create or replace function public.atg_record_ic_decision(pitch_input uuid,decision_input text) returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();previous text;begin
if me is null or not exists(select 1 from atg_private.investment_committee where member_id=me) then raise exception 'Investment Committee access required';end if;
if decision_input is null or decision_input not in ('approved','declined','pending') then raise exception 'Choose an IC decision';end if;
perform 1 from atg_private.pitches where id=pitch_input for update;
if not exists(select 1 from jsonb_array_elements(public.atg_pitch_workspace()->'pitches') p where p->>'id'=pitch_input::text and p->>'stage' in ('investment_committee','portfolio')) then raise exception 'This pitch must reach IC review first';end if;
if exists(select 1 from atg_private.pitches where id=pitch_input and added_to_fund_at is not null) then raise exception 'The stock is already recorded in the fund';end if;
select ic_decision into previous from atg_private.pitches where id=pitch_input;
update atg_private.pitches set ic_decision=decision_input,ic_recorded_at=now(),ic_recorded_by=me where id=pitch_input;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'pitch.ic.decided',pitch_input,jsonb_build_object('pitch_id',pitch_input,'previous',previous,'decision',decision_input));end $$;
create or replace function public.atg_mark_fund_added(pitch_input uuid) returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.require_board();begin
update atg_private.pitches set added_to_fund_at=now(),added_to_fund_by=me where id=pitch_input and ic_decision='approved' and added_to_fund_at is null;if not found then raise exception 'Only an IC-approved stock awaiting addition can be recorded';end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'pitch.fund_addition_recorded',pitch_input,'{}');end $$;
revoke all on function public.atg_mark_fund_added(uuid) from public,anon,authenticated;grant execute on function public.atg_mark_fund_added(uuid) to authenticated;
-- Existing polls start their new reminder window at activation, avoiding a backdated email burst.
alter table atg_private.vote_polls add column if not exists reminder_window_started_at timestamptz not null default now();
alter table atg_private.notification_outbox drop constraint if exists notification_outbox_category_check;
alter table atg_private.notification_outbox add constraint notification_outbox_category_check check(category in ('excuse_denied','attendance_warning','membership_strike','sector_head_strike','membership_review','sector_head_review','discipline_decision','test','calendar_change','vote_reminder'));
create or replace function atg_private.collect_vote_reminders() returns void language plpgsql security definer set search_path='' as $$
declare r record;begin
perform pg_advisory_xact_lock(hashtext('atg-vote-reminders'));
for r in select v.id,v.title,v.ticker,p.semester,m.id as member_id from atg_private.vote_polls v join atg_private.pitches p on p.id=v.pitch_id cross join atg_private.members m where m.active and m.class_year between 2027 and 2030 and v.active and v.opens_at+interval '7 days'<=now() and v.reminder_window_started_at+interval '7 days'<=now() and (v.closes_at is null or v.closes_at>now()) and not exists(select 1 from atg_private.member_votes x where x.poll_id=v.id and x.member_id=m.id) loop
perform atg_private.queue_notice(r.member_id,'vote_reminder','vote-reminder:'||r.id||':'||r.member_id,jsonb_build_object('poll_id',r.id,'title',r.title,'ticker',r.ticker,'semester',r.semester));end loop;
end $$;
revoke all on function atg_private.collect_vote_reminders() from public,anon,authenticated;

create or replace function public.atg_pitch_workspace() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); board boolean; president boolean; result jsonb;
begin
 if me is null then raise exception 'Member access required';end if;
 select board_member,role='President' into board,president from atg_private.members where id=me;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc),'[]'::jsonb) into result from (
 select p.id,p.title,p.ticker,p.exchange,p.semester,atg_private.desk_key(p.sector) as sector,p.presentation_date,p.status,p.team,p.deck_url,p.model_url,p.created_at,p.ic_decision,p.added_to_fund_at,p.ic_recorded_at,(select m.full_name from atg_private.members m where m.id=p.ic_recorded_by) as ic_recorded_by_name,
 coalesce((select jsonb_agg(jsonb_build_object('member_id',m.id,'full_name',m.full_name,'photo_url',m.photo_url,'class_year',m.class_year,'team_role',t.team_role,'standing',atg_private.standing_for(m.id,p.semester),'position',case when t.team_role='sector_head' then 'Sector Head' when atg_private.standing_for(m.id,p.semester)='sophomore' then 'Senior Analyst' when atg_private.standing_for(m.id,p.semester)='freshman' then 'Analyst' else coalesce(m.role,'Member') end) order by case when t.team_role='sector_head' then 0 when atg_private.standing_for(m.id,p.semester)='sophomore' then 1 else 2 end,m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id and m.active where t.pitch_id=p.id),'[]'::jsonb) as team_members,
 case when p.ic_decision='approved' then 'portfolio' when p.ic_decision='declined' or p.workflow_stage='investment_committee' or (poll.id is not null and (not poll.active or poll.closes_at<=now())) then 'investment_committee' when poll.id is not null and (not poll.active or poll.closes_at<=now()) then 'voting' when poll.active and poll.opens_at<=now() and (poll.closes_at is null or poll.closes_at>now()) then 'voting' when p.workflow_stage='voting' then 'voting' when exists(select 1 from atg_private.events e where e.pitch_id=p.id and e.cancelled_at is null and e.event_type in ('general','pitch')) or p.presentation_date is not null then 'pitching' else p.workflow_stage end as stage,
 (board or exists(select 1 from atg_private.desk_material_editors d where d.member_id=me and d.sector=atg_private.desk_key(p.sector))) as can_edit,
 poll.id as poll_id,poll.active as poll_active,poll.closes_at as vote_closes_at,votes.yes_count,votes.no_count,votes.abstain_count
 from atg_private.pitches p left join lateral(select v.* from atg_private.vote_polls v where v.pitch_id=p.id order by v.opens_at desc limit 1) poll on true
 left join lateral(select count(*) filter(where v.choice='yes') as yes_count,count(*) filter(where v.choice='no') as no_count,count(*) filter(where v.choice='abstain') as abstain_count from atg_private.member_votes v where v.poll_id=poll.id) votes on true
 ) q;
 return jsonb_build_object('pitches',result,'is_president',president,'is_board',board,'is_ic',exists(select 1 from atg_private.investment_committee where member_id=me));
end $$;
create or replace function public.atg_notification_batch(limit_input int default 10) returns jsonb language plpgsql security definer set search_path='' as $$
declare r record;p jsonb;items jsonb:='[]'::jsonb;token uuid;valid boolean;begin
perform atg_private.collect_attendance_notifications();perform atg_private.collect_vote_reminders();
for r in select o.*,m.email,m.full_name,m.active from atg_private.notification_outbox o join atg_private.members m on m.id=o.recipient_member_id where o.sent_at is null and o.cancelled_at is null and o.attempts<8 and o.available_at<=now() and (o.claimed_at is null or o.claimed_at<now()-interval '20 minutes') order by o.created_at for update of o skip locked limit least(greatest(limit_input,1),20) loop
valid:=r.email ~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{1,31}@umich[.]edu$' and (r.active or r.category='discipline_decision');p:=r.payload;
if r.category='excuse_denied' then
select jsonb_build_object('member_name',r.full_name,'event_title',e.title,'semester',e.semester,'note',x.decision_note,'event_date',e.starts_at) into p from atg_private.excuse_requests x join atg_private.events e on e.id=x.event_id where x.id=r.source_id and x.status='denied';valid:=valid and p is not null;
elsif r.category='vote_reminder' then
valid:=valid and exists(select 1 from atg_private.vote_polls v where v.id=(p->>'poll_id')::uuid and v.active and (v.closes_at is null or v.closes_at>now()) and not exists(select 1 from atg_private.member_votes x where x.poll_id=v.id and x.member_id=r.recipient_member_id));
elsif r.category='calendar_change' then
valid:=valid and exists(select 1 from atg_private.calendar_participant_ids((p->>'event_id')::uuid) cp where cp.member_id=r.recipient_member_id);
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
notify pgrst,'reload schema';
commit;
