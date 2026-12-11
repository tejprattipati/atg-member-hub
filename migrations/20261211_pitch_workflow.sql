begin;
alter table atg_private.pitches add column if not exists workflow_stage text not null default 'stock_selection' check(workflow_stage in ('stock_selection','diligence','pitching','voting','investment_committee'));
alter table atg_private.pitches add column if not exists ic_decision text not null default 'pending' check(ic_decision in ('pending','approved','declined'));
alter table atg_private.vote_polls add column if not exists pitch_id uuid references atg_private.pitches(id);
alter table atg_private.events add column if not exists pitch_id uuid references atg_private.pitches(id);
create table if not exists atg_private.desk_material_editors(member_id uuid not null references atg_private.members(id),sector text not null check(sector in ('TMT','Fixed Income / Special Situations','Healthcare','Industrials / Energy','REGAL','Global Equities')),assigned_by uuid not null references atg_private.members(id),assigned_at timestamptz not null default now(),primary key(member_id,sector));
alter table atg_private.desk_material_editors enable row level security;
revoke all on atg_private.desk_material_editors from public,anon,authenticated;
create or replace function atg_private.desk_key(value text) returns text language sql immutable set search_path='' as $$ select case lower(regexp_replace(coalesce(value,''),'[^a-zA-Z]','','g')) when 'tmt' then 'TMT' when 'technologymediatelecommunications' then 'TMT' when 'fixedincome' then 'Fixed Income / Special Situations' when 'fixedincomespecialsituations' then 'Fixed Income / Special Situations' when 'healthcare' then 'Healthcare' when 'hc' then 'Healthcare' when 'industrialsenergy' then 'Industrials / Energy' when 'industrials' then 'Industrials / Energy' when 'ie' then 'Industrials / Energy' when 'regal' then 'REGAL' when 'realestategaminglodging' then 'REGAL' when 'globalequities' then 'Global Equities' when 'global' then 'Global Equities' when 'ge' then 'Global Equities' else value end $$;
revoke all on function atg_private.desk_key(text) from public,anon,authenticated;

create or replace function public.atg_pitch_workspace() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); board boolean; president boolean; result jsonb;
begin
 if me is null then raise exception 'Member access required';end if;
 select board_member,role='President' into board,president from atg_private.members where id=me;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc),'[]'::jsonb) into result from (
 select p.id,p.title,p.ticker,atg_private.desk_key(p.sector) as sector,p.presentation_date,p.status,p.team,p.deck_url,p.model_url,p.created_at,p.ic_decision,
 case when p.ic_decision='approved' then 'portfolio' when p.ic_decision='declined' or p.workflow_stage='investment_committee' or (poll.id is not null and (not poll.active or poll.closes_at<=now()) and votes.yes_count>votes.no_count) then 'investment_committee' when poll.id is not null and (not poll.active or poll.closes_at<=now()) then 'voting' when poll.active and poll.opens_at<=now() and (poll.closes_at is null or poll.closes_at>now()) then 'voting' when exists(select 1 from atg_private.events e where e.pitch_id=p.id) or p.presentation_date is not null then 'pitching' else p.workflow_stage end as stage,
 (board or exists(select 1 from atg_private.desk_material_editors d where d.member_id=me and d.sector=atg_private.desk_key(p.sector))) as can_edit,
 poll.id as poll_id,poll.active as poll_active,poll.closes_at as vote_closes_at,votes.yes_count,votes.no_count,votes.abstain_count
 from atg_private.pitches p left join lateral(select v.* from atg_private.vote_polls v where v.pitch_id=p.id order by v.opens_at desc limit 1) poll on true
 left join lateral(select count(*) filter(where v.choice='yes') as yes_count,count(*) filter(where v.choice='no') as no_count,count(*) filter(where v.choice='abstain') as abstain_count from atg_private.member_votes v where v.poll_id=poll.id) votes on true
 ) q;
 return jsonb_build_object('pitches',result,'is_president',president,'is_board',board,'is_ic',exists(select 1 from atg_private.investment_committee where member_id=me));
end $$;

create or replace function public.atg_save_pitch_materials(pitch_input uuid,deck_input text,model_input text,team_input text)
returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); pitch atg_private.pitches%rowtype; previous jsonb;
begin
 select * into pitch from atg_private.pitches where id=pitch_input for update;
 if me is null or not found or not exists(select 1 from atg_private.members m where m.id=me and (m.board_member or exists(select 1 from atg_private.desk_material_editors d where d.member_id=me and d.sector=atg_private.desk_key(pitch.sector)))) then raise exception 'Your desk or board access is required';end if;
 if length(coalesce(deck_input,''))>2000 or length(coalesce(model_input,''))>2000 or length(coalesce(team_input,''))>4000 or (coalesce(deck_input,'')<>'' and deck_input !~ '^https://[^[:space:]]+$') or (coalesce(model_input,'')<>'' and model_input !~ '^https://[^[:space:]]+$') then raise exception 'Use valid HTTPS links and check the team details';end if;
 previous:=jsonb_build_object('deck_url',pitch.deck_url,'model_url',pitch.model_url,'team',pitch.team);
 update atg_private.pitches set deck_url=nullif(trim(deck_input),''),model_url=nullif(trim(model_input),''),team=nullif(trim(team_input),'') where id=pitch_input;
 insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'pitch.materials.updated',me,jsonb_build_object('pitch_id',pitch_input,'previous',previous));
end $$;

create or replace function public.atg_set_pitch_stage(pitch_input uuid,stage_input text)
returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.require_board();
begin
 if stage_input not in ('stock_selection','diligence','pitching','voting','investment_committee') then raise exception 'Invalid stage';end if;
 update atg_private.pitches set workflow_stage=stage_input where id=pitch_input;
 if not found then raise exception 'Pitch not found';end if;
 insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'pitch.stage.updated',me,jsonb_build_object('pitch_id',pitch_input,'stage',stage_input));
end $$;

create or replace function public.atg_link_pitch_meeting(event_input uuid,pitch_input uuid)
returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.require_board();
begin
 if pitch_input is not null and not exists(select 1 from atg_private.pitches where id=pitch_input) then raise exception 'Pitch not found';end if;
 update atg_private.events set pitch_id=pitch_input where id=event_input;
 if not found then raise exception 'Meeting not found';end if;
 insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'pitch.agenda.linked',me,jsonb_build_object('pitch_id',pitch_input,'event_id',event_input));
end $$;

create or replace function public.atg_manage_desk_editor(member_input uuid,sector_input text,enabled_input boolean)
returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();
begin
 if not exists(select 1 from atg_private.members where id=me and role='President' and active) then raise exception 'President access required';end if;
 if not exists(select 1 from atg_private.members where id=member_input and active) then raise exception 'Member not found';end if;
 if enabled_input then insert into atg_private.desk_material_editors(member_id,sector,assigned_by) values(member_input,sector_input,me) on conflict(member_id,sector) do nothing;
 else delete from atg_private.desk_material_editors where member_id=member_input and sector=sector_input;end if;
 insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'pitch.desk_editor.updated',member_input,jsonb_build_object('sector',sector_input,'enabled',enabled_input));
end $$;

create or replace function public.atg_desk_editors() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); result jsonb;
begin
 if not exists(select 1 from atg_private.members where id=me and role='President' and active) then raise exception 'President access required';end if;
 select coalesce(jsonb_agg(jsonb_build_object('member_id',m.id,'member_name',m.full_name,'sector',d.sector)),'[]'::jsonb) into result from atg_private.desk_material_editors d join atg_private.members m on m.id=d.member_id where m.active;return result;
end $$;


create or replace function public.atg_create_event_v4(title_input text,type_input text,starts_input timestamptz,ends_input timestamptz,location_input text,semester_input text,required_input boolean,pitch_input uuid default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare result_id uuid;
begin
 perform atg_private.require_board();
 if pitch_input is not null and not exists(select 1 from atg_private.pitches where id=pitch_input) then raise exception 'Pitch not found';end if;
 result_id:=public.atg_create_event_v3(title_input,type_input,starts_input,ends_input,location_input,semester_input,required_input);
 if pitch_input is not null then perform public.atg_link_pitch_meeting(result_id,pitch_input);end if;
 return result_id;
end $$;
create or replace function public.atg_manage_pitch_vote(pitch_input uuid,action_input text)
returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.require_board(); pitch atg_private.pitches%rowtype;
begin
 select * into pitch from atg_private.pitches where id=pitch_input for update;
 if not found then raise exception 'Pitch not found';end if;
 if action_input='open' then
  if exists(select 1 from atg_private.vote_polls where pitch_id=pitch_input and active and opens_at<=now() and (closes_at is null or closes_at>now())) then raise exception 'Voting is already open';end if;
  insert into atg_private.vote_polls(title,ticker,sector,opens_at,active,pitch_id) values(pitch.title,pitch.ticker,pitch.sector,now(),true,pitch_input);
 elsif action_input='close' then update atg_private.vote_polls set active=false,closes_at=now() where pitch_id=pitch_input and active;
 else raise exception 'Invalid vote action';end if;
 insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'pitch.vote.'||action_input,me,jsonb_build_object('pitch_id',pitch_input));
end $$;
create or replace function public.atg_record_ic_decision(pitch_input uuid,decision_input text)
returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();
begin
 if me is null or not exists(select 1 from atg_private.investment_committee where member_id=me) then raise exception 'Investment Committee access required';end if;
 if decision_input not in ('approved','declined','pending') then raise exception 'Invalid IC decision';end if;
 if not exists(select 1 from jsonb_array_elements(public.atg_pitch_workspace()->'pitches') p where (p->>'id')::uuid=pitch_input and p->>'stage' in ('investment_committee','portfolio')) then raise exception 'Pitch is not at Investment Committee review';end if;
 update atg_private.pitches set ic_decision=decision_input where id=pitch_input;
 insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'pitch.ic.decided',me,jsonb_build_object('pitch_id',pitch_input,'decision',decision_input));
end $$;
revoke all on function public.atg_create_event_v4(text,text,timestamptz,timestamptz,text,text,boolean,uuid),public.atg_manage_pitch_vote(uuid,text),public.atg_record_ic_decision(uuid,text) from public,anon;
grant execute on function public.atg_create_event_v4(text,text,timestamptz,timestamptz,text,text,boolean,uuid),public.atg_manage_pitch_vote(uuid,text),public.atg_record_ic_decision(uuid,text) to authenticated;

-- Connect the already-open Vista poll to the user's existing sample materials.
insert into atg_private.pitches(title,ticker,sector,status,deck_url,model_url,created_by)
select 'Vista Energy','VIST','Global Equities','active','https://atgumich.com/assets/resources/vista-energy-sample-pitch.pdf','https://atgumich.com/assets/resources/vista-energy-sample-model.xlsx',m.id
from atg_private.members m where m.role='President' and not exists(select 1 from atg_private.pitches where ticker='VIST');
update atg_private.vote_polls v set pitch_id=(select p.id from atg_private.pitches p where p.ticker='VIST' order by p.created_at limit 1) where v.ticker='VIST' and v.pitch_id is null;

revoke all on function public.atg_pitch_workspace(),public.atg_save_pitch_materials(uuid,text,text,text),public.atg_set_pitch_stage(uuid,text),public.atg_link_pitch_meeting(uuid,uuid),public.atg_manage_desk_editor(uuid,text,boolean),public.atg_desk_editors() from public,anon;
grant execute on function public.atg_pitch_workspace(),public.atg_save_pitch_materials(uuid,text,text,text),public.atg_set_pitch_stage(uuid,text),public.atg_link_pitch_meeting(uuid,uuid),public.atg_manage_desk_editor(uuid,text,boolean),public.atg_desk_editors() to authenticated;
commit;
