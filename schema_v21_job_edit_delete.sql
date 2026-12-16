-- Run once in Supabase > SQL Editor (after schema_v19_jobs.sql and schema_v20_upi.sql)
alter table job_posts add column if not exists delete_requested_at timestamptz;
alter table job_posts add column if not exists deleted_at timestamptz;

-- Users can no longer delete a finished post. (Only the rollback of a half-saved post, with no contact yet.)
drop policy if exists "jp delete" on job_posts;
create policy "jp delete" on job_posts for delete to authenticated
  using (is_admin() or (user_id = auth.uid() and not exists (select 1 from job_contacts c where c.post_id = job_posts.id)));

-- Contact changes must go through edit_job_post, so they are re-approved.
drop policy if exists "jc update owner" on job_contacts;

create or replace function edit_job_post(pid uuid, d jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare adm boolean := coalesce(is_admin(), false);
begin
  if not adm and exists (select 1 from blocked_users where lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))) then
    raise exception 'Your account is blocked by the admin.';
  end if;
  update job_posts set title = d->>'title', category = d->>'category', place = d->>'place',
    salary = nullif(d->>'salary', ''), vacancies = nullif(d->>'vacancies', '')::int,
    description = nullif(d->>'description', ''),
    status = case when adm then status else 'pending' end
  where id = pid and deleted_at is null and (adm or user_id = auth.uid());
  if not found then raise exception 'Post not found or not allowed.'; end if;
  update job_contacts set contact_name = nullif(d->>'contact_name', ''), phone = d->>'phone',
    whatsapp = nullif(d->>'whatsapp', ''), address = nullif(d->>'address', ''), extra = nullif(d->>'extra', '')
  where post_id = pid;
end $$;

create or replace function request_delete_my_post(pid uuid, want boolean) returns void
language sql security definer set search_path = public as $$
  update job_posts set delete_requested_at = case when want then now() end
  where id = pid and user_id = auth.uid() and deleted_at is null;
$$;
grant execute on function edit_job_post(uuid, jsonb), request_delete_my_post(uuid, boolean) to authenticated;
notify pgrst, 'reload schema';
