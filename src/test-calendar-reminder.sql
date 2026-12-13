begin;
do $$declare uid uuid;first_token text;second_token text;data jsonb;begin
select a.id into uid from auth.users a join atg_private.members m on lower(m.email)=lower(a.email)where m.active and m.role='President'limit 1;
if uid is null then raise exception 'Verification account missing';end if;
perform set_config('request.jwt.claim.sub',uid::text,true);
perform public.atg_calendar_prompt_preference('reset');if(public.atg_calendar_prompt_preference('get')->>'dismissed')::boolean then raise exception 'Reminder reset failed';end if;
perform public.atg_calendar_prompt_preference('dismiss');if not(public.atg_calendar_prompt_preference('get')->>'dismissed')::boolean then raise exception 'Reminder persistence failed';end if;
perform public.atg_calendar_subscription('revoke');data:=public.atg_calendar_subscription('create');first_token:=data->>'token';if(data->>'linked')::boolean then raise exception 'New link incorrectly marked connected';end if;
second_token:=public.atg_calendar_subscription('create')->>'token';if first_token is distinct from second_token then raise exception 'Create rotated an existing subscription';end if;
perform public.atg_calendar_subscription('confirm_link');if not(public.atg_calendar_subscription('status')->>'linked')::boolean then raise exception 'Linked confirmation did not persist';end if;
perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
begin perform public.atg_calendar_prompt_preference('dismiss');raise exception 'Anonymous preference write allowed';exception when others then if sqlerrm='Anonymous preference write allowed'then raise;end if;end;
end $$;
rollback;
select 'Calendar reminder, stable link and connected-state checks passed. Test changes rolled back.' as result;
