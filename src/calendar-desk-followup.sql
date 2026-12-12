begin;
create or replace function public.atg_calendar_event_detail(event_input uuid)returns jsonb language plpgsql stable security definer set search_path='' as $$
declare starts timestamptz;result jsonb;begin
if atg_private.current_member_id()is null then raise exception 'Member access required';end if;
select starts_at into starts from atg_private.events where id=event_input and cancelled_at is null;if starts is null then return null;end if;
select e into result from jsonb_array_elements(public.atg_calendar_events(starts-interval '1 second',starts+interval '1 second'))e where e->>'id'=event_input::text;return result;end $$;
revoke all on function public.atg_calendar_event_detail(uuid)from public,anon,authenticated;grant execute on function public.atg_calendar_event_detail(uuid)to authenticated;
alter table atg_private.pitches add column if not exists archived_at timestamptz,add column if not exists archive_reason text;
create or replace function atg_private.pitch_single_current()returns trigger language plpgsql security definer set search_path='' as $$begin
perform pg_advisory_xact_lock(hashtext('current-pitch:'||coalesce(atg_private.desk_key(new.sector),'')));
if new.archived_at is null and new.added_to_fund_at is null and new.ic_decision<>'declined'and exists(select 1 from atg_private.pitches p where p.id<>new.id and atg_private.desk_key(p.sector)=atg_private.desk_key(new.sector)and p.archived_at is null and p.added_to_fund_at is null and p.ic_decision<>'declined')then raise exception 'This desk already has a current pitch. Update or replace it instead.';end if;return new;end $$;
drop trigger if exists pitch_single_current on atg_private.pitches;
create trigger pitch_single_current before insert or update of sector,semester,ic_decision,added_to_fund_at,archived_at on atg_private.pitches for each row execute function atg_private.pitch_single_current();
create or replace function public.atg_replace_desk_pitch(pitch_input uuid,details_input jsonb)returns uuid language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();p atg_private.pitches%rowtype;result uuid;begin
select * into p from atg_private.pitches where id=pitch_input for update;if not found or p.archived_at is not null or p.added_to_fund_at is not null or p.ic_decision='declined'then raise exception 'Choose the desk’s current pitch';end if;
if not coalesce(atg_private.can_manage_desk(me,p.sector),false)then raise exception 'Board or the respective sector head is required';end if;
perform pg_advisory_xact_lock(hashtext('current-pitch:'||atg_private.desk_key(p.sector)));
update atg_private.pitches set archived_at=now(),archive_reason='Replaced stock'where id=p.id;
update atg_private.vote_polls set active=false,closes_at=least(coalesce(closes_at,now()),now())where pitch_id=p.id and active;
result:=public.atg_desk_save_pitch(null,p.sector,details_input);
insert into atg_private.audit_log(actor_id,action,subject_id,details)values(me,'pitch.stock.replaced',p.id,jsonb_build_object('replacement_pitch_id',result));return result;end $$;
revoke all on function public.atg_replace_desk_pitch(uuid,jsonb)from public,anon,authenticated;grant execute on function public.atg_replace_desk_pitch(uuid,jsonb)to authenticated;
create or replace function public.atg_pitch_member_votes(pitch_input uuid)returns jsonb language plpgsql stable security definer set search_path='' as $$
declare poll uuid;people jsonb;begin perform atg_private.require_board();select id into poll from atg_private.vote_polls where pitch_id=pitch_input order by opens_at desc limit 1;
if poll is null then return jsonb_build_object('members','[]'::jsonb,'has_ballot',false);end if;
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'photo_url',m.photo_url,'role',m.role,'class_year',m.class_year,'choice',v.choice,'voted_at',v.updated_at)order by m.full_name),'[]')into people from atg_private.members m left join atg_private.member_votes v on v.member_id=m.id and v.poll_id=poll where(m.active and m.class_year between 2027 and 2030)or v.member_id is not null;
return jsonb_build_object('has_ballot',true,'members',people);end $$;
revoke all on function public.atg_pitch_member_votes(uuid)from public,anon,authenticated;grant execute on function public.atg_pitch_member_votes(uuid)to authenticated;
create or replace function atg_private.pitch_workspace_internal() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); board boolean; president boolean; result jsonb;
begin
 if me is null then raise exception 'Member access required';end if;
 select board_member,role='President' into board,president from atg_private.members where id=me;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc),'[]'::jsonb) into result from (
 select p.id,p.title,p.ticker,p.exchange,p.semester,atg_private.desk_key(p.sector) as sector,p.presentation_date,p.status,p.team,p.deck_url,p.model_url,p.created_at,p.ic_decision,p.ic_opened_at,p.archived_at,p.archive_reason,p.added_to_fund_at,p.ic_recorded_at,(select m.full_name from atg_private.members m where m.id=p.ic_recorded_by) as ic_recorded_by_name,
 coalesce((select jsonb_agg(jsonb_build_object('member_id',m.id,'full_name',m.full_name,'photo_url',m.photo_url,'class_year',m.class_year,'team_role',t.team_role,'standing',atg_private.standing_for(m.id,p.semester),'position',case when t.team_role='sector_head' then 'Sector Head' when atg_private.standing_for(m.id,p.semester)='sophomore' then 'Senior Analyst' when atg_private.standing_for(m.id,p.semester)='freshman' then 'Analyst' else coalesce(m.role,'Member') end) order by case when t.team_role='sector_head' then 0 when atg_private.standing_for(m.id,p.semester)='sophomore' then 1 else 2 end,m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id and m.active where t.pitch_id=p.id),'[]'::jsonb) as team_members,
 case when p.ic_decision='approved' then 'portfolio' when poll.active and poll.opens_at<=now() and (poll.closes_at is null or poll.closes_at>now()) then 'voting' when p.ic_decision='declined' or p.workflow_stage='investment_committee' or (poll.id is not null and (not poll.active or poll.closes_at<=now())) then 'investment_committee' when p.workflow_stage='voting' then 'voting' when exists(select 1 from atg_private.events e where e.pitch_id=p.id and e.cancelled_at is null and e.event_type in ('general','pitch')) or p.presentation_date is not null then 'pitching' else p.workflow_stage end as stage,
 (p.archived_at is null and (board or exists(select 1 from atg_private.desk_material_editors d where d.member_id=me and d.sector=atg_private.desk_key(p.sector)))) as can_edit,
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
create or replace function public.atg_pitch_history() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;begin if atg_private.current_member_id()is null then raise exception 'Member access required';end if;
select coalesce(jsonb_agg(to_jsonb(q)order by q.presentation_month desc),'[]')into result from(
select h.id,h.title,h.ticker,h.exchange,h.sector,h.presentation_month,h.yes_count::bigint,h.no_count::bigint,h.ic_decision from atg_private.pitch_history_summaries h
union all select p.id::text,p.title,p.ticker,p.exchange,atg_private.desk_key(p.sector),date_trunc('month',coalesce(p.presentation_date::timestamptz,p.ic_recorded_at,p.archived_at))::date,(select count(*)from atg_private.member_votes where poll_id=v.id and choice='yes'),(select count(*)from atg_private.member_votes where poll_id=v.id and choice='no'),p.ic_decision from atg_private.pitches p left join lateral(select id from atg_private.vote_polls where pitch_id=p.id order by opens_at desc limit 1)v on true where p.archived_at is not null or(p.ic_decision in('approved','declined')and(p.added_to_fund_at is not null or p.ic_decision='declined'))
)q;return result;end $$;
revoke all on function public.atg_pitch_history() from public,anon,authenticated;grant execute on function public.atg_pitch_history()to authenticated;
create or replace function public.atg_assign_sector_team(sector_input text,members_input jsonb,semester_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();sector_value text:=atg_private.desk_key(sector_input);entry jsonb;previous jsonb;old_heads uuid[];person uuid;head_any boolean;p record;begin
if sector_value is null or sector_value not in ('TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities') or semester_input is null or semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' or jsonb_typeof(members_input) is distinct from 'array' or jsonb_array_length(members_input)>100 then raise exception 'Choose a sector, semester and member profiles';end if;
perform pg_advisory_xact_lock(hashtext(sector_value||semester_input));
for entry in select * from jsonb_array_elements(members_input) loop
if not exists(select 1 from atg_private.members where id::text=entry->>'member_id' and active and class_year between 2027 and 2030) or coalesce(entry->>'team_role','member') not in ('member','sector_head') then raise exception 'Choose active current member profiles and supported roles';end if;end loop;
if jsonb_array_length(members_input)<>(select count(distinct v->>'member_id') from jsonb_array_elements(members_input) v) then raise exception 'Each member can appear once in this sector';end if;
select coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb),coalesce(array_agg(t.member_id) filter(where t.team_role='sector_head'),'{}') into previous,old_heads from atg_private.sector_team_members t where t.sector=sector_value and t.semester=semester_input;
delete from atg_private.sector_team_members where sector=sector_value and semester=semester_input;
insert into atg_private.sector_team_members(sector,semester,member_id,team_role,assigned_by) select sector_value,semester_input,(v->>'member_id')::uuid,coalesce(v->>'team_role','member'),actor from jsonb_array_elements(members_input) v;
-- Sector-head permissions follow the assigned sector, including desks with no stock yet.
for person in select unnest(old_heads) union select (v->>'member_id')::uuid from jsonb_array_elements(members_input) v where v->>'team_role'='sector_head' loop
if exists(select 1 from atg_private.sector_team_members t where t.sector=sector_value and t.semester=semester_input and t.member_id=person and t.team_role='sector_head') then
 insert into atg_private.desk_material_editors(member_id,sector,assigned_by) values(person,sector_value,actor) on conflict do nothing;
else delete from atg_private.desk_material_editors where member_id=person and sector=sector_value;end if;
select exists(select 1 from atg_private.sector_team_members t where t.member_id=person and t.semester=semester_input and t.team_role='sector_head') into head_any;
update atg_private.members set sector_head=head_any,role=case when head_any then (case (select t.sector from atg_private.sector_team_members t where t.member_id=person and t.semester=semester_input and t.team_role='sector_head' order by t.sector limit 1) when 'Fixed Income / Special Situations' then 'Fixed Income' when 'Industrials / Energy' then 'Industrials' else (select t.sector from atg_private.sector_team_members t where t.member_id=person and t.semester=semester_input and t.team_role='sector_head' order by t.sector limit 1) end)||' Sector Head' when role like '% Sector Head' then 'Member' else role end where id=person and not board_member;
insert into atg_private.member_terms(member_id,semester,standing,sector_head) select person,semester_input,atg_private.standing_for(person,semester_input),head_any where atg_private.standing_for(person,semester_input) is not null on conflict(member_id,semester) do update set sector_head=excluded.sector_head;
if head_any then insert into atg_private.calendar_group_members values('heads',person) on conflict do nothing;else delete from atg_private.calendar_group_members where group_key='heads' and member_id=person;end if;
end loop;
for p in select id from atg_private.pitches x where atg_private.desk_key(x.sector)=sector_value and x.semester=semester_input and x.ic_decision='pending' and x.archived_at is null and not exists(select 1 from atg_private.events e join atg_private.attendance a on a.event_id=e.id and a.status<>'pending' where e.pitch_id=x.id and e.starts_at<now()) loop
 delete from atg_private.pitch_team_members where pitch_id=p.id;
 insert into atg_private.pitch_team_members(pitch_id,member_id,team_role,assigned_by) select p.id,t.member_id,t.team_role,actor from atg_private.sector_team_members t where t.sector=sector_value and t.semester=semester_input;
 update atg_private.pitches set team=(select string_agg(m.full_name,', ' order by m.full_name) from atg_private.pitch_team_members t join atg_private.members m on m.id=t.member_id where t.pitch_id=p.id) where id=p.id;
end loop;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'sector.team.assigned',actor,jsonb_build_object('sector',sector_value,'semester',semester_input,'previous',previous,'members',members_input));
end $$;
create or replace function public.atg_manage_pitch_vote(pitch_input uuid,action_input text) returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();p atg_private.pitches%rowtype;begin
select * into p from atg_private.pitches where id=pitch_input for update;if not found then raise exception 'Pitch not found';end if;
if me is null or not atg_private.can_manage_desk(me,p.sector) then raise exception 'Board or respective sector-head access required';end if;
if p.archived_at is not null or p.ic_decision<>'pending' then raise exception 'This pitch already has an IC decision';end if;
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
update atg_private.pitches set ic_opened_at=coalesce(ic_opened_at,now()) where id=pitch_input and ic_decision='pending'and archived_at is null;if not found then raise exception 'Choose a pitch awaiting an IC decision';end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details)values(me,'pitch.ic.opened',pitch_input,'{}');end $$;
revoke all on function public.atg_open_ic_voting(uuid) from public,anon,authenticated;grant execute on function public.atg_open_ic_voting(uuid) to authenticated;
create or replace function public.atg_record_ic_decision(pitch_input uuid,decision_input text) returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();previous text;begin
if me is null or not exists(select 1 from atg_private.investment_committee where member_id=me)then raise exception 'Investment Committee access required';end if;
if decision_input is null or decision_input not in ('approved','declined')then raise exception 'Choose approve or decline';end if;
perform 1 from atg_private.pitches where id=pitch_input for update;
if not exists(select 1 from jsonb_array_elements(public.atg_pitch_workspace()->'pitches')p where p->>'id'=pitch_input::text and p->>'archived_at' is null and (p->>'ic_open')::boolean)then raise exception 'IC vote is not open';end if;
if exists(select 1 from atg_private.pitches where id=pitch_input and added_to_fund_at is not null)then raise exception 'The stock is already recorded in the fund';end if;
select ic_decision into previous from atg_private.pitches where id=pitch_input;
update atg_private.pitches set ic_decision=decision_input,ic_recorded_at=now(),ic_recorded_by=me where id=pitch_input;
insert into atg_private.audit_log(actor_id,action,subject_id,details)values(me,'pitch.ic.decided',pitch_input,jsonb_build_object('previous',previous,'decision',decision_input));end $$;
notify pgrst,'reload schema';
commit;
