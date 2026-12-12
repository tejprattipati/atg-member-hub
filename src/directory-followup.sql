begin;
create table if not exists atg_private.alumni_contacts(alumni_id uuid primary key references atg_private.alumni(id),email text,phone text,former_atg_role text,source_url text,updated_at timestamptz not null default now());
alter table atg_private.alumni_contacts enable row level security;revoke all on atg_private.alumni_contacts from public,anon,authenticated;
create or replace function public.atg_alumni_contact_details(alumni_input uuid)returns jsonb language plpgsql stable security definer set search_path='' as $$begin if atg_private.current_member_id()is null then raise exception 'Member access required';end if;return coalesce((select jsonb_build_object('email',email,'phone',phone,'former_atg_role',former_atg_role)from atg_private.alumni_contacts where alumni_id=alumni_input),'{}');end $$;
revoke all on function public.atg_alumni_contact_details(uuid)from public,anon,authenticated;grant execute on function public.atg_alumni_contact_details(uuid)to authenticated;
notify pgrst,'reload schema';commit;
