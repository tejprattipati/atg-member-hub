begin;
alter table atg_private.pitches add column if not exists ic_opened_at timestamptz;
-- Server time, not the visitor's clock, controls both voting windows.
create or replace function atg_private.pitch_single_current() returns trigger language plpgsql security definer set search_path='' as $$
begin
perform pg_advisory_xact_lock(hashtext('current-pitch:'||coalesce(atg_private.desk_key(new.sector),'')||coalesce(new.semester,'')));
if new.added_to_fund_at is null and new.ic_decision<>'declined' and exists(select 1 from atg_private.pitches p where p.id<>new.id and atg_private.desk_key(p.sector)=atg_private.desk_key(new.sector) and p.semester is not distinct from new.semester and p.added_to_fund_at is null and p.ic_decision<>'declined') then raise exception 'This desk already has a current pitch. Update that pitch before selecting another stock.';end if;return new;end $$;
drop trigger if exists pitch_single_current on atg_private.pitches;
create trigger pitch_single_current before insert or update of sector,semester,ic_decision,added_to_fund_at on atg_private.pitches for each row execute function atg_private.pitch_single_current();
create or replace function public.atg_manage_pitch_vote(pitch_input uuid,action_input text) returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();p atg_private.pitches%rowtype;begin
select * into p from atg_private.pitches where id=pitch_input for update;if not found then raise exception 'Pitch not found';end if;
if me is null or not atg_private.can_manage_desk(me,p.sector) then raise exception 'Board or respective sector-head access required';end if;
if p.ic_decision<>'pending' then raise exception 'This pitch already has an IC decision';end if;
if action_input='open' then
if exists(select 1 from atg_private.vote_polls where pitch_id=p.id) then raise exception 'This pitch already has a member ballot';end if;
insert into atg_private.vote_polls(title,ticker,sector,pitch_id,opens_at,closes_at,active)values(p.title,p.ticker,p.sector,p.id,now(),now()+interval '7 days',true);
update atg_private.pitches set workflow_stage='voting' where id=p.id;
elsif action_input='close' then
update atg_private.vote_polls set active=false,closes_at=least(coalesce(closes_at,now()),now()) where pitch_id=p.id and active;
update atg_private.pitches set ic_opened_at=coalesce(ic_opened_at,now()),workflow_stage='investment_committee' where id=p.id;
else raise exception 'Choose open or close';end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details)values(me,'pitch.vote.'||action_input,p.id,'{}');end $$;
create or replace function public.atg_open_ic_voting(pitch_input uuid) returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();begin
if me is null or not exists(select 1 from atg_private.investment_committee where member_id=me)then raise exception 'Investment Committee access required';end if;
update atg_private.pitches set ic_opened_at=coalesce(ic_opened_at,now()) where id=pitch_input and ic_decision='pending';if not found then raise exception 'Choose a pitch awaiting an IC decision';end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details)values(me,'pitch.ic.opened',pitch_input,'{}');end $$;
revoke all on function public.atg_open_ic_voting(uuid) from public,anon,authenticated;grant execute on function public.atg_open_ic_voting(uuid) to authenticated;
create or replace function atg_private.advance_pitch_voting() returns void language plpgsql security definer set search_path='' as $$
begin
update atg_private.pitches p set ic_opened_at=coalesce(p.ic_opened_at,v.closes_at),workflow_stage='investment_committee' from atg_private.vote_polls v where v.pitch_id=p.id and v.closes_at<=now() and p.ic_decision='pending' and (p.ic_opened_at is null or p.workflow_stage<>'investment_committee');
update atg_private.vote_polls set active=false where active and closes_at<=now();end $$;
revoke all on function atg_private.advance_pitch_voting() from public,anon,authenticated;
-- Legacy unlimited ballots get a seven-day deadline. Existing votes are preserved.
update atg_private.vote_polls set closes_at=opens_at+interval '7 days' where closes_at is null;
create or replace function atg_private.pitch_workspace_internal() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); board boolean; president boolean; result jsonb;
begin
 if me is null then raise exception 'Member access required';end if;
 select board_member,role='President' into board,president from atg_private.members where id=me;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc),'[]'::jsonb) into result from (
 select p.id,p.title,p.ticker,p.exchange,p.semester,atg_private.desk_key(p.sector) as sector,p.presentation_date,p.status,p.team,p.deck_url,p.model_url,p.created_at,p.ic_decision,p.ic_opened_at,p.added_to_fund_at,p.ic_recorded_at,(select m.full_name from atg_private.members m where m.id=p.ic_recorded_by) as ic_recorded_by_name,
 coalesce((select jsonb_agg(jsonb_build_object('member_id',m.id,'full_name',m.full_name,'photo_url',m.photo_url,'class_year',m.class_year,'team_role',t.team_role,'standing',atg_private.standing_for(m.id,p.semester),'position',case when t.team_role='sector_head' then 'Sector Head' when atg_private.standing_for(m.id,p.semester)='sophomore' then 'Senior Analyst' when atg_private.standing_for(m.id,p.semester)='freshman' then 'Analyst' else coalesce(m.role,'Member') end) order by case when t.team_role='sector_head' then 0 when atg_private.standing_for(m.id,p.semester)='sophomore' then 1 else 2 end,m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id and m.active where t.pitch_id=p.id),'[]'::jsonb) as team_members,
 case when p.ic_decision='approved' then 'portfolio' when poll.active and poll.opens_at<=now() and (poll.closes_at is null or poll.closes_at>now()) then 'voting' when p.ic_decision='declined' or p.workflow_stage='investment_committee' or (poll.id is not null and (not poll.active or poll.closes_at<=now())) then 'investment_committee' when p.workflow_stage='voting' then 'voting' when exists(select 1 from atg_private.events e where e.pitch_id=p.id and e.cancelled_at is null and e.event_type in ('general','pitch')) or p.presentation_date is not null then 'pitching' else p.workflow_stage end as stage,
 (board or exists(select 1 from atg_private.desk_material_editors d where d.member_id=me and d.sector=atg_private.desk_key(p.sector))) as can_edit,
 poll.id as poll_id,poll.active as poll_active,poll.closes_at as vote_closes_at,votes.yes_count,votes.no_count,votes.abstain_count
 from atg_private.pitches p left join lateral(select v.* from atg_private.vote_polls v where v.pitch_id=p.id order by v.opens_at desc limit 1) poll on true
 left join lateral(select count(*) filter(where v.choice='yes') as yes_count,count(*) filter(where v.choice='no') as no_count,count(*) filter(where v.choice='abstain') as abstain_count from atg_private.member_votes v where v.poll_id=poll.id) votes on true
 ) q;
 return jsonb_build_object('pitches',result,'is_president',president,'is_board',board,'is_ic',exists(select 1 from atg_private.investment_committee where member_id=me));
end $$;

revoke all on function atg_private.pitch_workspace_internal() from public,anon,authenticated;
create or replace function public.atg_pitch_workspace() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb:=atg_private.pitch_workspace_internal();me uuid:=atg_private.current_member_id();items jsonb;begin
select coalesce(jsonb_agg(item||jsonb_build_object('my_choice',choice,'results_visible',choice is not null,'yes_count',case when choice is not null then item->'yes_count' else 'null'::jsonb end,'no_count',case when choice is not null then item->'no_count' else 'null'::jsonb end,'abstain_count',case when choice is not null then item->'abstain_count' else 'null'::jsonb end,'ic_open',item->>'ic_opened_at' is not null or (item->>'poll_id' is not null and (not coalesce((item->>'poll_active')::boolean,false) or (item->>'vote_closes_at')::timestamptz<=now())))),'[]') into items from jsonb_array_elements(result->'pitches')item left join lateral(select v.choice from atg_private.member_votes v where v.poll_id=(item->>'poll_id')::uuid and v.member_id=me) own on true;
return result||jsonb_build_object('pitches',items,'server_time',now());end $$;
create or replace function public.atg_record_ic_decision(pitch_input uuid,decision_input text) returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();previous text;begin
if me is null or not exists(select 1 from atg_private.investment_committee where member_id=me)then raise exception 'Investment Committee access required';end if;
if decision_input is null or decision_input not in ('approved','declined')then raise exception 'Choose approve or decline';end if;
perform 1 from atg_private.pitches where id=pitch_input for update;
if not exists(select 1 from jsonb_array_elements(public.atg_pitch_workspace()->'pitches')p where p->>'id'=pitch_input::text and (p->>'ic_open')::boolean)then raise exception 'IC vote is not open';end if;
if exists(select 1 from atg_private.pitches where id=pitch_input and added_to_fund_at is not null)then raise exception 'The stock is already recorded in the fund';end if;
select ic_decision into previous from atg_private.pitches where id=pitch_input;
update atg_private.pitches set ic_decision=decision_input,ic_recorded_at=now(),ic_recorded_by=me where id=pitch_input;
insert into atg_private.audit_log(actor_id,action,subject_id,details)values(me,'pitch.ic.decided',pitch_input,jsonb_build_object('previous',previous,'decision',decision_input));end $$;
-- Curated historical summaries are separate from individual member ballots.
create table if not exists atg_private.pitch_history_summaries(id text primary key,title text not null,ticker text not null,exchange text,sector text,presentation_month date not null,yes_count integer not null check(yes_count>=0),no_count integer not null check(no_count>=0),ic_decision text not null check(ic_decision in ('approved','declined')),illustrative boolean not null default false);
alter table atg_private.pitch_history_summaries enable row level security;
revoke all on atg_private.pitch_history_summaries from public,anon,authenticated;
insert into atg_private.pitch_history_summaries values('preview-vista','Vista Energy','VIST','NYSE','Global Equities','2026-12-01',17,3,'approved',true),('preview-palantir','Palantir Technologies','PLTR','NASDAQ','TMT','2024-02-01',24,7,'approved',true)on conflict(id)do update set presentation_month=excluded.presentation_month,yes_count=excluded.yes_count,no_count=excluded.no_count,ic_decision=excluded.ic_decision;
create or replace function public.atg_pitch_history() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;begin if atg_private.current_member_id()is null then raise exception 'Member access required';end if;
select coalesce(jsonb_agg(to_jsonb(q)order by q.presentation_month desc),'[]')into result from(
select h.id,h.title,h.ticker,h.exchange,h.sector,h.presentation_month,h.yes_count::bigint,h.no_count::bigint,h.ic_decision from atg_private.pitch_history_summaries h
union all select p.id::text,p.title,p.ticker,p.exchange,atg_private.desk_key(p.sector),date_trunc('month',coalesce(p.presentation_date::timestamptz,p.ic_recorded_at))::date,(select count(*)from atg_private.member_votes where poll_id=v.id and choice='yes'),(select count(*)from atg_private.member_votes where poll_id=v.id and choice='no'),p.ic_decision from atg_private.pitches p left join lateral(select id from atg_private.vote_polls where pitch_id=p.id order by opens_at desc limit 1)v on true where p.ic_decision in('approved','declined')and(p.added_to_fund_at is not null or p.ic_decision='declined')
)q;return result;end $$;
revoke all on function public.atg_pitch_history() from public,anon,authenticated;grant execute on function public.atg_pitch_history()to authenticated;
create or replace function atg_private.vote_reminder_due_at(closes_input timestamptz) returns timestamptz language sql immutable set search_path='' as $$select (((closes_input at time zone 'America/Detroit')::date-1)+time '10:30')at time zone 'America/Detroit'$$;
revoke all on function atg_private.vote_reminder_due_at(timestamptz)from public,anon,authenticated;
create or replace function atg_private.collect_vote_reminders()returns void language plpgsql security definer set search_path='' as $$
declare r record;begin perform atg_private.advance_pitch_voting();perform pg_advisory_xact_lock(hashtext('atg-vote-reminders'));
for r in select v.id,v.pitch_id,v.title,v.ticker,v.closes_at,p.semester,m.id as member_id from atg_private.vote_polls v join atg_private.pitches p on p.id=v.pitch_id cross join atg_private.members m where m.active and m.class_year between 2027 and 2030 and v.active and v.opens_at<=now() and v.closes_at>now() and now()>=atg_private.vote_reminder_due_at(v.closes_at) and not exists(select 1 from atg_private.member_votes x where x.poll_id=v.id and x.member_id=m.id)loop
perform atg_private.queue_notice(r.member_id,'vote_reminder','vote-closing-reminder:'||r.id||':'||r.member_id,jsonb_build_object('poll_id',r.id,'pitch_id',r.pitch_id,'title',r.title,'ticker',r.ticker,'semester',r.semester,'closes_at',r.closes_at));end loop;end $$;
-- Backstop runs independently of browsers; reads also derive IC readiness from the deadline.
create extension if not exists pg_cron;
select cron.schedule('atg-pitch-voting-clock','* * * * *','select atg_private.advance_pitch_voting();');
notify pgrst,'reload schema';
commit;
