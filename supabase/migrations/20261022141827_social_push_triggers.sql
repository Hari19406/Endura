-- Social push notifications: a new follow, reaction or comment calls the
-- `send-social-push` Edge Function (via pg_net), which sends the FCM push to
-- the recipient's profiles.push_token.
--
-- The shared webhook secret lives in Supabase Vault (never in this file):
--   select vault.create_secret('<random string>', 'social_push_webhook_secret');
-- and the same value as the function secret SOCIAL_PUSH_WEBHOOK_SECRET.
-- Until the Vault secret exists the trigger is a silent no-op.

create extension if not exists pg_net with schema extensions;

create or replace function public.notify_social_push()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_secret    text;
  v_type      text;
  v_actor     uuid;
  v_recipient uuid;
  v_run_id    bigint;
  v_comment   text;
begin
  if tg_table_name = 'follows' then
    v_type      := 'follow';
    v_actor     := new.follower_id;
    v_recipient := new.following_id;
  else
    v_actor  := new.user_id;
    v_run_id := new.run_id;
    select r.user_id into v_recipient from public.runs r where r.id = new.run_id;
    if tg_table_name = 'activity_reactions' then
      v_type := 'reaction';
    else
      v_type    := 'comment';
      v_comment := left(new.comment, 140);
    end if;
  end if;

  -- Nobody to notify, or reacting/commenting on your own run.
  if v_recipient is null or v_recipient = v_actor then
    return new;
  end if;

  select decrypted_secret into v_secret
    from vault.decrypted_secrets
   where name = 'social_push_webhook_secret'
   limit 1;
  if v_secret is null then
    return new;
  end if;

  perform net.http_post(
    url     := 'https://ijgycurltaznhcdoclhv.supabase.co/functions/v1/send-social-push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', v_secret
    ),
    body    := jsonb_build_object(
      'type', v_type,
      'actor_id', v_actor,
      'recipient_id', v_recipient,
      'run_id', v_run_id,
      'comment', v_comment
    )
  );
  return new;
exception when others then
  -- A notification must never block the follow/reaction/comment itself.
  raise warning 'notify_social_push(%): %', tg_table_name, sqlerrm;
  return new;
end;
$$;

revoke all on function public.notify_social_push() from public, anon, authenticated;

drop trigger if exists social_push_on_follow on public.follows;
create trigger social_push_on_follow
  after insert on public.follows
  for each row execute function public.notify_social_push();

drop trigger if exists social_push_on_reaction on public.activity_reactions;
create trigger social_push_on_reaction
  after insert on public.activity_reactions
  for each row execute function public.notify_social_push();

drop trigger if exists social_push_on_comment on public.activity_comments;
create trigger social_push_on_comment
  after insert on public.activity_comments
  for each row execute function public.notify_social_push();
