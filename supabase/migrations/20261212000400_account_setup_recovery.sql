create role tradecortex_student_setup nologin noinherit nobypassrls;
create role tradecortex_account_recovery nologin noinherit nobypassrls;
grant tradecortex_student_setup, tradecortex_account_recovery to postgres;
grant usage on schema academy, public to tradecortex_student_setup, tradecortex_account_recovery;

grant execute on function academy.verified_auth_email(uuid) to tradecortex_student_setup;
grant select (id, auth_user_id, email), update (auth_user_id) on academy.profiles to tradecortex_student_setup;
grant select (id, profile_id, cohort_id, state), update (state, state_changed_at) on academy.enrolments to tradecortex_student_setup;
grant select (id, code) on academy.cohorts to tradecortex_student_setup;
grant select, update (claim_id, claim_until, used_at) on academy.student_invitations to tradecortex_student_setup;
grant select (invitation_id, state), update (state, ciphertext, key_ref, next_attempt_at, lease_id, lease_until, final_at)
    on academy.delivery_outbox to tradecortex_student_setup;
grant insert on academy.admin_activity to tradecortex_student_setup;

create policy setup_profile_read on academy.profiles for select to tradecortex_student_setup using (true);
create policy setup_profile_bind on academy.profiles for update to tradecortex_student_setup
    using (true) with check (academy.verified_auth_email(auth_user_id) = email);
create policy setup_enrolment_read on academy.enrolments for select to tradecortex_student_setup using (true);
create policy setup_enrolment_activate on academy.enrolments for update to tradecortex_student_setup
    using (state = 'invited') with check (state = 'active');
create policy setup_cohort_read on academy.cohorts for select to tradecortex_student_setup using (true);
create policy setup_invitation_read on academy.student_invitations for select to tradecortex_student_setup using (true);
create policy setup_invitation_claim on academy.student_invitations for update to tradecortex_student_setup
    using (used_at is null and superseded_at is null) with check (superseded_at is null);
create policy setup_outbox_read on academy.delivery_outbox for select to tradecortex_student_setup using (true);
create policy setup_outbox_cancel on academy.delivery_outbox for update to tradecortex_student_setup
    using (state not in ('accepted', 'cancelled')) with check (state = 'cancelled');
create policy setup_audit on academy.admin_activity for insert to tradecortex_student_setup
    with check (actor_kind = 'system' and action = 'enrolment.activated' and target_kind = 'enrolment');

create function public.prepare_tc_student_setup(p_digest text) returns timestamptz
language sql stable security definer set search_path = '' as $$
    select least(invite.expires_at, statement_timestamp() + interval '15 minutes')
    from academy.student_invitations as invite
    join academy.enrolments as enrolment on enrolment.id = invite.enrolment_id
    join academy.profiles as profile on profile.id = enrolment.profile_id
    where invite.token_digest = case when p_digest ~ '^[a-f0-9]{64}$' then decode(p_digest, 'hex') end
      and invite.used_at is null and invite.superseded_at is null and invite.expires_at > statement_timestamp()
      and enrolment.state = 'invited' and profile.email = invite.recipient_email;
$$;

-- Lock in admission order and re-read the generation while holding the same enrolment lock.
create function academy.lock_tc_setup_invitation(p_digest text) returns academy.student_invitations
language plpgsql volatile set search_path = '' as $$
declare
    v_invitation_id uuid;
    v_enrolment_id uuid;
    v_profile_id uuid;
    v_email text;
    v_state text;
    v_invite academy.student_invitations;
begin
    if p_digest is null or p_digest !~ '^[a-f0-9]{64}$' then return null; end if;
    select invite.id, enrolment.id, enrolment.profile_id into v_invitation_id, v_enrolment_id, v_profile_id
    from academy.student_invitations as invite join academy.enrolments as enrolment on enrolment.id = invite.enrolment_id
    where invite.token_digest = decode(p_digest, 'hex');
    if not found then return null; end if;

    select profile.email into v_email from academy.profiles as profile where profile.id = v_profile_id for update;
    select enrolment.state into v_state from academy.enrolments as enrolment where enrolment.id = v_enrolment_id for update;
    if v_state is distinct from 'invited' then return null; end if;
    select invite.* into v_invite from academy.student_invitations as invite where invite.id = v_invitation_id for update;
    if not found or v_invite.used_at is not null or v_invite.superseded_at is not null
        or v_invite.expires_at <= clock_timestamp() or v_invite.recipient_email is distinct from v_email then
        return null;
    end if;
    return v_invite;
end;
$$;
revoke all on function academy.lock_tc_setup_invitation(text) from public, anon, authenticated, service_role;
grant execute on function academy.lock_tc_setup_invitation(text) to tradecortex_student_setup;

create function public.claim_tc_student_setup(p_digest text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    v_invite academy.student_invitations := academy.lock_tc_setup_invitation(p_digest);
    v_claim uuid := gen_random_uuid();
    v_now timestamptz := clock_timestamp();
begin
    if v_invite.id is null then return jsonb_build_object('kind', 'unavailable'); end if;
    if v_invite.claim_until > v_now then return jsonb_build_object('kind', 'busy'); end if;
    update academy.student_invitations set claim_id = v_claim,
        claim_until = least(v_invite.expires_at, v_now + interval '2 minutes') where id = v_invite.id;
    return jsonb_build_object('kind', 'claimed', 'claimId', v_claim, 'recipientEmail', v_invite.recipient_email);
end;
$$;

create function public.release_tc_student_setup(p_digest text, p_claim uuid) returns boolean
language sql volatile security definer set search_path = '' as $$
    with released as (
        update academy.student_invitations set claim_id = null, claim_until = null
        where token_digest = case when p_digest ~ '^[a-f0-9]{64}$' then decode(p_digest, 'hex') end
          and claim_id = p_claim and used_at is null and superseded_at is null
        returning id
    ) select exists(select from released);
$$;

create function public.activate_tc_student_setup(p_digest text, p_claim uuid, p_identity uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    v_invite academy.student_invitations := academy.lock_tc_setup_invitation(p_digest);
    v_profile uuid;
    v_linked uuid;
    v_cohort text;
    v_now timestamptz := clock_timestamp();
begin
    if v_invite.id is null or p_claim is null or v_invite.claim_id is distinct from p_claim
        or v_invite.claim_until <= v_now then return jsonb_build_object('kind', 'unavailable'); end if;
    if academy.verified_auth_email(p_identity) is distinct from v_invite.recipient_email then
        return jsonb_build_object('kind', 'identity_mismatch');
    end if;

    select enrolment.profile_id, profile.auth_user_id, cohort.code into v_profile, v_linked, v_cohort
    from academy.enrolments as enrolment join academy.profiles as profile on profile.id = enrolment.profile_id
    join academy.cohorts as cohort on cohort.id = enrolment.cohort_id where enrolment.id = v_invite.enrolment_id;
    if v_linked is not null and v_linked <> p_identity then return jsonb_build_object('kind', 'identity_mismatch'); end if;
    if v_linked is null then update academy.profiles set auth_user_id = p_identity where id = v_profile; end if;
    update academy.enrolments set state = 'active', state_changed_at = v_now where id = v_invite.enrolment_id;
    update academy.student_invitations set used_at = v_now, claim_id = null, claim_until = null where id = v_invite.id;
    update academy.delivery_outbox set state = 'cancelled', ciphertext = null, key_ref = null, final_at = v_now,
        next_attempt_at = null, lease_id = null, lease_until = null
    where invitation_id = v_invite.id and state not in ('accepted', 'cancelled');
    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    values (v_profile, 'system', 'enrolment.activated', 'enrolment', v_invite.enrolment_id, v_invite.id, 'invited', 'active');
    return jsonb_build_object('kind', 'activated', 'enrolmentId', v_invite.enrolment_id, 'cohortCode', v_cohort);
end;
$$;

create table academy.account_recovery_sessions (
    token_digest bytea primary key check (octet_length(token_digest) = 32),
    auth_user_id uuid not null unique references auth.users(id) on delete cascade,
    ciphertext bytea not null check (octet_length(ciphertext) between 29 and 16384),
    expires_at timestamptz not null,
    claim_id uuid,
    claim_until timestamptz,
    check ((claim_id is null) = (claim_until is null)),
    check (claim_until <= expires_at)
);
create index account_recovery_expiry on academy.account_recovery_sessions (expires_at);
alter table academy.account_recovery_sessions enable row level security;
alter table academy.account_recovery_sessions force row level security;
revoke all on academy.account_recovery_sessions from public, anon, authenticated, service_role;
grant select, insert, delete, update on academy.account_recovery_sessions to tradecortex_account_recovery;
create policy recovery_service_sessions on academy.account_recovery_sessions for all to tradecortex_account_recovery
    using (true) with check (true);
grant select, insert, update (request_count), delete on academy.abuse_counters to tradecortex_account_recovery;
create policy account_recovery_counters on academy.abuse_counters for all to tradecortex_account_recovery
    using (starts_with(purpose, 'tc_account_')) with check (starts_with(purpose, 'tc_account_'));

create function academy.count_tc_account_attempt(bucket text, digest bytea, bucket_start timestamptz, cap integer)
returns boolean language sql volatile set search_path = '' as $$
    insert into academy.abuse_counters as counters (purpose, subject_digest, window_started_at, expires_at, request_count)
    values (bucket, digest, bucket_start, bucket_start + interval '15 minutes', 1)
    on conflict (purpose, subject_digest, window_started_at) do update
    set request_count = counters.request_count + 1 where counters.request_count < cap
    returning true;
$$;
revoke all on function academy.count_tc_account_attempt(text, bytea, timestamptz, integer) from public, anon, authenticated, service_role;
grant execute on function academy.count_tc_account_attempt(text, bytea, timestamptz, integer) to tradecortex_account_recovery;

-- A rejection commits its counters. SQL callers receive the same bounded retry feedback for both scopes.
create function public.take_tc_account_attempt(p_purpose text, p_network text, p_subject text) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
    v_now timestamptz := statement_timestamp();
    v_bucket timestamptz := date_bin(interval '15 minutes', v_now, timestamptz '2000-01-01 00:00:00+00');
    v_subject_cap integer;
    v_network_cap integer;
begin
    case p_purpose
        when 'setup_prepare' then v_subject_cap := 10; v_network_cap := 30;
        when 'setup_accept' then v_subject_cap := 8; v_network_cap := 30;
        when 'recovery_request' then v_subject_cap := 5; v_network_cap := 20;
        when 'recovery_verify' then v_subject_cap := 8; v_network_cap := 20;
        when 'recovery_complete' then v_subject_cap := 8; v_network_cap := 20;
        else raise exception 'Invalid account attempt';
    end case;
    if p_network is null or p_subject is null or p_network !~ '^[a-f0-9]{64}$' or p_subject !~ '^[a-f0-9]{64}$' then
        raise exception 'Invalid account attempt';
    end if;
    delete from academy.abuse_counters as counter where (counter.purpose, counter.subject_digest, counter.window_started_at) in (
        select purpose, subject_digest, window_started_at from academy.abuse_counters
        where expires_at <= v_now order by expires_at limit 100 for update skip locked
    );
    if coalesce(academy.count_tc_account_attempt('tc_account_' || p_purpose || '_network', decode(p_network, 'hex'), v_bucket, v_network_cap), false)
       and coalesce(academy.count_tc_account_attempt('tc_account_' || p_purpose || '_subject', decode(p_subject, 'hex'), v_bucket, v_subject_cap), false) then
        return 0;
    end if;
    return greatest(1, ceil(extract(epoch from v_bucket + interval '15 minutes' - v_now))::integer);
end;
$$;

create function public.issue_tc_account_recovery(p_digest text, p_identity uuid, p_ciphertext bytea, p_expires timestamptz)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare
    v_now timestamptz := clock_timestamp();
begin
    if p_digest is null or p_digest !~ '^[a-f0-9]{64}$' or p_expires is null
        or p_expires <= v_now or p_expires > v_now + interval '10 minutes' then return false; end if;
    delete from academy.account_recovery_sessions where token_digest in (
        select token_digest from academy.account_recovery_sessions where expires_at <= v_now
        order by expires_at limit 100 for update skip locked
    );
    insert into academy.account_recovery_sessions as flow (token_digest, auth_user_id, ciphertext, expires_at)
    values (decode(p_digest, 'hex'), p_identity, p_ciphertext, p_expires)
    on conflict (auth_user_id) do update set token_digest = excluded.token_digest, ciphertext = excluded.ciphertext,
        expires_at = excluded.expires_at, claim_id = null, claim_until = null
    where flow.claim_until is null or flow.claim_until <= v_now;
    return found;
end;
$$;

create function public.claim_tc_account_recovery(p_digest text) returns jsonb
language sql volatile security definer set search_path = '' as $$
    with claimed as (
        update academy.account_recovery_sessions set claim_id = gen_random_uuid(),
            claim_until = least(expires_at, statement_timestamp() + interval '2 minutes')
        where token_digest = case when p_digest ~ '^[a-f0-9]{64}$' then decode(p_digest, 'hex') end
          and expires_at > statement_timestamp() and (claim_until is null or claim_until <= statement_timestamp())
        returning auth_user_id, claim_id, ciphertext
    ) select jsonb_build_object('identity', auth_user_id, 'claimId', claim_id, 'ciphertext', ciphertext) from claimed;
$$;

create function public.finish_tc_account_recovery(p_digest text, p_claim uuid, p_consume boolean) returns boolean
language plpgsql volatile security definer set search_path = '' as $$
begin
    if p_consume then
        delete from academy.account_recovery_sessions
        where token_digest = case when p_digest ~ '^[a-f0-9]{64}$' then decode(p_digest, 'hex') end and claim_id = p_claim;
    else
        update academy.account_recovery_sessions set claim_id = null, claim_until = null
        where token_digest = case when p_digest ~ '^[a-f0-9]{64}$' then decode(p_digest, 'hex') end and claim_id = p_claim;
    end if;
    return found;
end;
$$;

grant create on schema public to tradecortex_student_setup, tradecortex_account_recovery;
alter function public.prepare_tc_student_setup(text) owner to tradecortex_student_setup;
alter function public.claim_tc_student_setup(text) owner to tradecortex_student_setup;
alter function public.release_tc_student_setup(text, uuid) owner to tradecortex_student_setup;
alter function public.activate_tc_student_setup(text, uuid, uuid) owner to tradecortex_student_setup;
alter function public.take_tc_account_attempt(text, text, text) owner to tradecortex_account_recovery;
alter function public.issue_tc_account_recovery(text, uuid, bytea, timestamptz) owner to tradecortex_account_recovery;
alter function public.claim_tc_account_recovery(text) owner to tradecortex_account_recovery;
alter function public.finish_tc_account_recovery(text, uuid, boolean) owner to tradecortex_account_recovery;
revoke create on schema public from tradecortex_student_setup, tradecortex_account_recovery;

revoke all on function public.prepare_tc_student_setup(text), public.claim_tc_student_setup(text),
    public.release_tc_student_setup(text, uuid), public.activate_tc_student_setup(text, uuid, uuid),
    public.take_tc_account_attempt(text, text, text), public.issue_tc_account_recovery(text, uuid, bytea, timestamptz),
    public.claim_tc_account_recovery(text), public.finish_tc_account_recovery(text, uuid, boolean)
    from public, anon, authenticated, service_role;
grant execute on function public.prepare_tc_student_setup(text), public.claim_tc_student_setup(text),
    public.release_tc_student_setup(text, uuid), public.activate_tc_student_setup(text, uuid, uuid),
    public.take_tc_account_attempt(text, text, text), public.issue_tc_account_recovery(text, uuid, bytea, timestamptz),
    public.claim_tc_account_recovery(text), public.finish_tc_account_recovery(text, uuid, boolean) to service_role;
