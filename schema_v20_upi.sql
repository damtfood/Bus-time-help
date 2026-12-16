-- Run once in Supabase > SQL Editor (after schema_v19_jobs.sql)
-- Direct UPI mode: admin sets his own UPI ID, customer pays in any UPI app, sends the UTR number, admin confirms.
insert into settings (key, value) values ('pay_mode', 'upi') on conflict do nothing;  -- 'razorpay' = auto confirm, 'upi' = direct to admin UPI ID
insert into settings (key, value) values ('upi_id', '')           on conflict do nothing;
insert into settings (key, value) values ('upi_name', '')         on conflict do nothing;

create table if not exists job_upi_claims (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid(),
  user_email text default (auth.jwt() ->> 'email'),
  post_id uuid not null references job_posts(id) on delete cascade,
  amount_paise int not null default 0,
  utr text not null check (utr ~ '^[0-9A-Za-z]{8,30}$'),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  admin_note text,
  created_at timestamptz default now(),
  reviewed_at timestamptz
);
create unique index if not exists job_upi_claims_utr_uq on job_upi_claims (upper(utr));  -- one UTR can be used only once
alter table job_upi_claims enable row level security;
drop policy if exists "uc insert" on job_upi_claims;
drop policy if exists "uc select" on job_upi_claims;
drop policy if exists "uc admin update" on job_upi_claims;
drop policy if exists "uc admin delete" on job_upi_claims;
create policy "uc insert" on job_upi_claims for insert to authenticated with check (user_id = auth.uid() and status = 'pending');
create policy "uc select" on job_upi_claims for select to authenticated using (user_id = auth.uid() or is_admin());
create policy "uc admin update" on job_upi_claims for update to authenticated using (is_admin()) with check (is_admin());
create policy "uc admin delete" on job_upi_claims for delete to authenticated using (is_admin());

-- the amount is always taken from the admin's fee setting, never from the browser
create or replace function job_upi_claim_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare p job_posts%rowtype; f int;
begin
  if exists (select 1 from blocked_users where lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))) then
    raise exception 'Your account is blocked by the admin.';
  end if;
  select * into p from job_posts where id = new.post_id and status = 'approved';
  if not found then raise exception 'Post not available'; end if;
  if p.user_id = new.user_id then raise exception 'This is your own post'; end if;
  if exists (select 1 from job_unlocks where user_id = new.user_id and post_id = new.post_id) then raise exception 'Already unlocked'; end if;
  if (select count(*) from job_upi_claims where user_id = new.user_id and status = 'pending') >= 10 then
    raise exception 'Too many payments waiting for confirmation.';
  end if;
  select nullif(value, '')::int into f from settings where key = case when p.kind = 'job' then 'job_fee_job' else 'job_fee_worker' end;
  if coalesce(f, 0) < 1 then raise exception 'Fee is not set'; end if;
  new.amount_paise := f * 100; new.status := 'pending';
  return new;
end $$;
drop trigger if exists job_upi_claim_guard_trg on job_upi_claims;
create trigger job_upi_claim_guard_trg before insert on job_upi_claims for each row execute function job_upi_claim_guard();

-- admin presses Confirm: payment is logged and the contact is unlocked for that customer
create or replace function approve_upi_claim(cid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare c job_upi_claims%rowtype; pid uuid;
begin
  if not is_admin() then raise exception 'admin only'; end if;
  select * into c from job_upi_claims where id = cid for update;
  if not found then raise exception 'not found'; end if;
  if c.status = 'approved' then return; end if;
  insert into job_payments (user_id, user_email, post_id, amount_paise, status, rzp_order_id, rzp_payment_id, paid_at)
    values (c.user_id, c.user_email, c.post_id, c.amount_paise, 'paid', 'upi_' || upper(c.utr), c.utr, now())
    on conflict (rzp_order_id) do nothing returning id into pid;
  insert into job_unlocks (user_id, post_id, payment_id) values (c.user_id, c.post_id, pid) on conflict do nothing;
  update job_upi_claims set status = 'approved', reviewed_at = now() where id = cid;
end $$;
grant execute on function approve_upi_claim(uuid) to authenticated;
update settings set value = 'upi' where key = 'pay_mode' and value = 'razorpay';  -- no Razorpay: use the admin UPI ID
notify pgrst, 'reload schema';
