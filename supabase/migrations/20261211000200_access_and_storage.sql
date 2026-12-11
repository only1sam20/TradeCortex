-- This owner can read only the academy fields required for current access.
create role tradecortex_access_reader nologin noinherit nobypassrls;
grant tradecortex_access_reader to postgres;
grant usage on schema academy, public to tradecortex_access_reader;
grant select (id, auth_user_id, email) on academy.profiles to tradecortex_access_reader;
grant select (profile_id, role) on academy.role_assignments to tradecortex_access_reader;
grant select (profile_id, cohort_id, state) on academy.enrolments to tradecortex_access_reader;
grant select (id, code) on academy.cohorts to tradecortex_access_reader;

-- Supabase manages Auth privileges. These adapters use the migration owner's existing
-- access and delegate specific answers to the non-login access reader.
create function academy.current_auth_subject() returns uuid
language sql stable security definer set search_path = ''
as $$
    select auth.uid();
$$;

create function academy.verified_auth_email(subject uuid) returns text
language sql stable security definer set search_path = ''
as $$
    select pg_catalog.lower(pg_catalog.btrim(identity.email))
    from auth.users as identity
    where identity.id = subject
      and identity.email_confirmed_at is not null
      and identity.deleted_at is null
      and not identity.is_anonymous;
$$;

revoke all on function academy.current_auth_subject() from public, anon, authenticated, service_role;
revoke all on function academy.verified_auth_email(uuid) from public, anon, authenticated, service_role;
grant execute on function academy.current_auth_subject(), academy.verified_auth_email(uuid)
    to tradecortex_access_reader;

create policy read_current_profile on academy.profiles
    for select to tradecortex_access_reader using (auth_user_id = (select academy.current_auth_subject()));
create policy read_current_roles on academy.role_assignments
    for select to tradecortex_access_reader using (profile_id in (select id from academy.profiles));
create policy read_current_enrolments on academy.enrolments
    for select to tradecortex_access_reader using (profile_id in (select id from academy.profiles));
create policy read_current_cohorts on academy.cohorts
    for select to tradecortex_access_reader using (
        id in (select cohort_id from academy.enrolments where state = 'active')
    );

create function academy.verify_profile_auth_link() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
    if new.auth_user_id is not null
        and academy.verified_auth_email(new.auth_user_id) is distinct from new.email then
        raise exception 'A profile link requires a verified Auth identity for its intended email.'
            using errcode = '23514';
    end if;
    return new;
end;
$$;

create trigger verify_profile_auth_link
    before insert or update of auth_user_id, email on academy.profiles
    for each row execute function academy.verify_profile_auth_link();

-- Available only to an authenticated JWT. Expose access state for the JWT subject alone.
create function public.current_access() returns jsonb
language sql stable security definer set search_path = ''
as $$
    with current_profile as (
        select profile.id
        from academy.profiles as profile
        where profile.auth_user_id = (select academy.current_auth_subject())
          and academy.verified_auth_email(profile.auth_user_id) = profile.email
    )
    select pg_catalog.jsonb_build_object(
        'founderAdmin', exists (
            select 1 from academy.role_assignments as assignment
            join current_profile as profile on profile.id = assignment.profile_id
            where assignment.role = 'founder_admin'
        ),
        'activeCohortCodes', (
            select coalesce(pg_catalog.jsonb_agg(cohort.code order by cohort.code), '[]'::jsonb)
            from academy.enrolments as enrolment
            join current_profile as profile on profile.id = enrolment.profile_id
            join academy.cohorts as cohort on cohort.id = enrolment.cohort_id
            where enrolment.state = 'active'
        )
    );
$$;

grant create on schema academy, public to tradecortex_access_reader;
alter function academy.verify_profile_auth_link() owner to tradecortex_access_reader;
alter function public.current_access() owner to tradecortex_access_reader;
revoke create on schema academy, public from tradecortex_access_reader;

revoke all on function academy.verify_profile_auth_link() from public, anon, authenticated, service_role;
revoke all on function public.current_access() from public, anon, authenticated, service_role;
grant execute on function public.current_access() to authenticated;

-- The future review service signs a single reserved object and streams validated derivatives.
-- The bucket stays outside ordinary browser Storage read, list, write and delete policies.
insert into storage.buckets (id, name, public)
values ('review-evidence', 'review-evidence', false)
on conflict (id) do update set public = false;

create policy block_direct_review_evidence_access on storage.objects
    as restrictive for all to anon, authenticated
    using (bucket_id <> 'review-evidence')
    with check (bucket_id <> 'review-evidence');
