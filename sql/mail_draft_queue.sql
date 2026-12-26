-- Draft queue: any Claude chat with the Supabase connector inserts a row here;
-- the website (api/ai-leaders.mjs, action "draft_queue") puts it in Ashish's Outlook Drafts.
-- Nothing is ever sent. Only the database owner (service role / Supabase connector) can add rows.

create table if not exists public.mail_draft_queue (
  id bigint generated always as identity primary key,
  to_email text not null,               -- one or more addresses, comma-separated
  to_name text,
  cc text,
  bcc text,
  subject text not null,
  body_text text,                       -- plain text, or
  body_html text,                       -- HTML (used when present)
  category text default 'Claude',       -- Outlook category shown on the draft
  source text,                          -- which chat or job added it
  status text not null default 'queued' check (status in ('queued','processing','created','failed')),
  attempts int not null default 0,
  error text,
  outlook_id text,
  created_at timestamptz not null default now(),
  created_in_outlook_at timestamptz
);
alter table public.mail_draft_queue enable row level security; -- no policies: not reachable with the public key

-- ask the website to process the queue straight after new rows arrive
create or replace function public.mail_draft_queue_kick() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform net.http_post(
    url := 'https://duadesk.com/api/ai-leaders',
    body := jsonb_build_object('action', 'draft_queue'),
    headers := '{"Content-Type":"application/json"}'::jsonb);
  return null;
end $$;
drop trigger if exists mail_draft_queue_kick on public.mail_draft_queue;
create trigger mail_draft_queue_kick after insert on public.mail_draft_queue
  for each statement execute function public.mail_draft_queue_kick();

-- safety net every 10 minutes: release rows stuck in 'processing' and retry anything still queued
select cron.schedule('mail-draft-queue', '*/10 * * * *', $cron$
  update public.mail_draft_queue set status = 'queued' where status = 'processing' and created_at < now() - interval '10 minutes';
  select net.http_post(url := 'https://duadesk.com/api/ai-leaders', body := jsonb_build_object('action','draft_queue'), headers := '{"Content-Type":"application/json"}'::jsonb)
  where exists (select 1 from public.mail_draft_queue where status = 'queued');
$cron$);
