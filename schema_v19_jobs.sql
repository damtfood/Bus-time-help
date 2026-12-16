-- Run once in Supabase > SQL Editor (after schema_v17_limits_block.sql)
-- Jobs & Manpower: employers post vacancies (kind='job'), workers post profiles (kind='worker').
-- Anyone logged in can SEE the summary. Phone / address stay hidden until the viewer pays the unlock fee.
-- Money is confirmed only by the server (Razorpay signature / webhook) using the service_role key.

-- 1) public summary of every post ------------------------------------------------
create table if not exists job_posts (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('job','worker')),
  title text not null check (char_length(title) between 3 and 100),
  category text not null default 'Other' check (char_length(category) <= 40),
  place text not null check (char_length(place) between 2 and 80),
  salary text check (char_length(salary) <= 60),
  vacancies int check (vacancies between 1 and 999),
  description text check (char_length(description) <= 600),
  user_id uuid not null default auth.uid(),
  user_name text default (auth.jwt() -> 'user_metadata' ->> 'full_name'),
  status text not null default 'pending' check (status in ('pending','approved','rejected','closed')),
  admin_note text,
  created_at timestamptz default now(),
  reviewed_at timestamptz
);
create index if not exists job_posts_list_idx on job_posts (status, kind, created_at desc);
alter table job_posts enable row level security;
drop policy if exists "jp insert" on job_posts;
drop policy if exists "jp select" on job_posts;
drop policy if exists "jp admin update" on job_posts;
drop policy if exists "jp delete" on job_posts;
create policy "jp insert" on job_posts for insert to authenticated
  with check (user_id = auth.uid() and status = 'pending');
create policy "jp select" on job_posts for select to authenticated
  using (status = 'approved' or user_id = auth.uid() or is_admin());
create policy "jp admin update" on job_posts for update to authenticated
  using (is_admin()) with check (is_admin());
create policy "jp delete" on job_posts for delete to authenticated
  using (user_id = auth.uid() or is_admin());

-- owner can close his own post (cannot edit anything else after submit)
create or replace function close_my_post(pid uuid) returns void
language sql security definer set search_path = public as $$
  update job_posts set status = 'closed' where id = pid and user_id = auth.uid() and status in ('approved','pending');
$$;
grant execute on function close_my_post(uuid) to authenticated;

-- 2) private contact details (the thing people pay for) ----------------------------
create table if not exists job_contacts (
  post_id uuid primary key references job_posts(id) on delete cascade,
  contact_name text check (char_length(contact_name) <= 80),
  phone text not null check (phone ~ '^\+?[0-9 -]{8,15}$'),
  whatsapp text check (whatsapp is null or whatsapp = '' or whatsapp ~ '^\+?[0-9 -]{8,15}$'),
  address text check (char_length(address) <= 200),
  extra text check (char_length(extra) <= 300)
);
alter table job_contacts enable row level security;

-- 3) who has paid for which post (written ONLY by the server) -----------------------
create table if not exists job_unlocks (
  user_id uuid not null,
  post_id uuid not null references job_posts(id) on delete cascade,
  payment_id uuid,
  created_at timestamptz default now(),
  primary key (user_id, post_id)
);
alter table job_unlocks enable row level security;
drop policy if exists "ju read own" on job_unlocks;
create policy "ju read own" on job_unlocks for select to authenticated
  using (user_id = auth.uid() or is_admin());

drop policy if exists "jc insert owner" on job_contacts;
drop policy if exists "jc select" on job_contacts;
drop policy if exists "jc update owner" on job_contacts;
create policy "jc insert owner" on job_contacts for insert to authenticated
  with check (exists (select 1 from job_posts p where p.id = post_id and p.user_id = auth.uid()));
create policy "jc select" on job_contacts for select to authenticated
  using (
    is_admin()
    or exists (select 1 from job_posts p where p.id = post_id and p.user_id = auth.uid())
    or exists (select 1 from job_unlocks u where u.post_id = job_contacts.post_id and u.user_id = auth.uid())
  );
create policy "jc update owner" on job_contacts for update to authenticated
  using (exists (select 1 from job_posts p where p.id = post_id and p.user_id = auth.uid()))
  with check (exists (select 1 from job_posts p where p.id = post_id and p.user_id = auth.uid()));

-- 4) payment log ----------------------------------------------------------------------
create table if not exists job_payments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  user_email text,
  post_id uuid not null references job_posts(id) on delete cascade,
  amount_paise int not null check (amount_paise >= 100),
  status text not null default 'created' check (status in ('created','paid','failed')),
  rzp_order_id text unique not null,
  rzp_payment_id text,
  created_at timestamptz default now(),
  paid_at timestamptz
);
create index if not exists job_payments_user_idx on job_payments (user_id, created_at desc);
alter table job_payments enable row level security;
drop policy if exists "jpay read" on job_payments;
create policy "jpay read" on job_payments for select to authenticated
  using (user_id = auth.uid() or is_admin());
-- (no insert / update policy: only the server with the service_role key writes here)

-- 5) fees (admin can change them in /admin-jobs). Rupees per unlock. -------------------
insert into settings (key, value) values ('job_fee_job', '49')    on conflict do nothing;  -- job seeker pays to see employer contact
insert into settings (key, value) values ('job_fee_worker', '99') on conflict do nothing;  -- employer pays to see worker contact

-- 6) spam guard: blocked users, max 5 waiting, max 10 per day ---------------------------
create or replace function job_posts_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from blocked_users where lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))) then
    raise exception 'Your account is blocked by the admin.';
  end if;
  if (select count(*) from job_posts where user_id = new.user_id and status = 'pending') >= 5 then
    raise exception 'You already have 5 posts waiting for approval.';
  end if;
  if (select count(*) from job_posts where user_id = new.user_id and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Daily limit reached. Please try again tomorrow.';
  end if;
  return new;
end $$;
drop trigger if exists job_posts_limit_trg on job_posts;
create trigger job_posts_limit_trg before insert on job_posts
  for each row execute function job_posts_limit();

notify pgrst, 'reload schema';
