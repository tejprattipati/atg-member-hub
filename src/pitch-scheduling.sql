begin;
alter table atg_private.vote_polls add column if not exists scheduled_event_id uuid references atg_private.events(id),add column if not exists scheduled_cancelled boolean not null default false;
create or replace function atg_private.sync_pitch_schedule(pitch_input uuid)returns void language plpgsql security definer set search_path='' as $$
declare p atg_private.pitches%rowtype;e atg_private.events%rowtype;v atg_private.vote_polls%rowtype;ballots boolean;
begin
 if pitch_input is null then return;end if;
 perform pg_advisory_xact_lock(hashtext('pitch-schedule:'||pitch_input::text));
 select * into p from atg_private.pitches where id=pitch_input for update;
 if not found or p.archived_at is not null or p.ic_decision<>'pending' or p.added_to_fund_at is not null then return;end if;
 select * into e from atg_private.events where pitch_id=p.id and event_type in('general','pitch') and cancelled_at is null order by starts_at,id limit 1;
 select * into v from atg_private.vote_polls where pitch_id=p.id order by opens_at desc limit 1 for update;
 if e.id is null then
  if v.scheduled_event_id is not null and v.opens_at>now() then update atg_private.vote_polls set scheduled_cancelled=true,active=false where id=v.id;end if;
  return;
 end if;
 update atg_private.pitches set presentation_date=(e.starts_at at time zone 'America/Detroit')::date where id=p.id;
 if v.id is null then
  insert into atg_private.vote_polls(title,ticker,sector,pitch_id,opens_at,closes_at,active,scheduled_event_id)values(p.title,p.ticker,p.sector,p.id,e.starts_at,e.starts_at+interval '7 days',now()<e.starts_at+interval '7 days',e.id);
 else
  select exists(select 1 from atg_private.member_votes where poll_id=v.id)into ballots;
  -- A started ballot keeps its votes and deadline. Future schedules can follow event edits.
  if not ballots and (v.opens_at>now() or v.scheduled_event_id is null or v.scheduled_cancelled)then
   update atg_private.vote_polls set opens_at=e.starts_at,closes_at=e.starts_at+interval '7 days',active=now()<e.starts_at+interval '7 days',scheduled_event_id=e.id,scheduled_cancelled=false where id=v.id;
  end if;
 end if;
end $$;
revoke all on function atg_private.sync_pitch_schedule(uuid)from public,anon,authenticated;
create or replace function atg_private.pitch_event_schedule_changed()returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='UPDATE' and old.pitch_id is distinct from new.pitch_id then perform atg_private.sync_pitch_schedule(old.pitch_id);end if;
 perform atg_private.sync_pitch_schedule(new.pitch_id);return new;
end $$;
drop trigger if exists pitch_event_schedule_changed on atg_private.events;
create trigger pitch_event_schedule_changed after insert or update of pitch_id,starts_at,cancelled_at,event_type on atg_private.events for each row execute function atg_private.pitch_event_schedule_changed();
-- Keep the current permissions, team mappings, vote privacy, and IC override behavior.
do $$declare def text;begin
 select pg_get_functiondef('atg_private.pitch_workspace_internal()'::regprocedure)into def;
 if position('poll.opens_at as vote_opens_at' in def)=0 then def:=replace(def,'poll.id as poll_id,','poll.opens_at as vote_opens_at,poll.id as poll_id,');end if;
 if position('poll.scheduled_event_id as scheduled_event_id' in def)=0 then def:=replace(def,'poll.id as poll_id,','poll.scheduled_event_id as scheduled_event_id,poll.id as poll_id,');end if;
 if position('not v.scheduled_cancelled' in def)=0 then def:=replace(def,'where v.pitch_id=p.id order by v.opens_at','where v.pitch_id=p.id and not v.scheduled_cancelled order by v.opens_at');end if;
 execute def;
 select pg_get_functiondef('atg_private.advance_pitch_voting()'::regprocedure)into def;
 if position('not v.scheduled_cancelled' in def)=0 then def:=replace(def,'where v.pitch_id=p.id and','where v.pitch_id=p.id and not v.scheduled_cancelled and');end if;
 execute def;
end $$;
commit;
