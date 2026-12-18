create role tradecortex_admission_admin nologin noinherit nobypassrls;
grant tradecortex_admission_admin to postgres;
grant usage on schema academy, public to tradecortex_admission_admin;

-- Reuse the existing verified-founder check under the enquiry reader's scoped identity.
-- This keeps its profile lookup independent of the admissions profile policies.
create function academy.current_admission_founder() returns uuid
language sql stable security definer set search_path = '' as $$
    select academy.current_enquiry_founder();
$$;
grant create on schema academy to tradecortex_enquiry_admin;
alter function academy.current_admission_founder() owner to tradecortex_enquiry_admin;
revoke create on schema academy from tradecortex_enquiry_admin;
revoke all on function academy.current_admission_founder() from public, anon, authenticated, service_role;
grant execute on function academy.current_admission_founder() to tradecortex_admission_admin;

grant select (id, name, email), insert (name, email), update (name)
    on academy.profiles to tradecortex_admission_admin;
grant select (id, code) on academy.cohorts to tradecortex_admission_admin;
grant select (id, profile_id, cohort_id, state, replay_state, replay_from, replay_until, created_at, state_changed_at),
    insert (profile_id, cohort_id), update (state_changed_at) on academy.enrolments to tradecortex_admission_admin;
grant select (id, name, email, state, enrolment_id), update (state, enrolment_id, handled_at, handled_by)
    on academy.enquiries to tradecortex_admission_admin;
grant select (id, enrolment_id, generation, expires_at, used_at, superseded_at, claim_id, claim_until),
    insert (id, enrolment_id, recipient_email, generation, token_digest, expires_at),
    update (superseded_at, claim_id, claim_until) on academy.student_invitations to tradecortex_admission_admin;
grant select (id, invitation_id, state, ciphertext, first_attempt_at, next_attempt_at, attempts, lease_id, lease_until, final_at),
    insert (invitation_id, ciphertext, key_ref, next_attempt_at),
    update (state, ciphertext, key_ref, next_attempt_at, lease_id, lease_until, final_at, last_error_code)
    on academy.delivery_outbox to tradecortex_admission_admin;
grant select (id, cohort_id, retired_at) on academy.telegram_class_groups to tradecortex_admission_admin;
grant select (enrolment_id, class_group_id, state, changed_at) on academy.telegram_memberships to tradecortex_admission_admin;
grant insert (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    on academy.admin_activity to tradecortex_admission_admin;

create policy admissions_profiles on academy.profiles for select to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null);
create policy admissions_profile_insert on academy.profiles for insert to tradecortex_admission_admin
    with check ((select academy.current_admission_founder()) is not null and auth_user_id is null);
create policy admissions_profile_lock on academy.profiles for update to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null) with check (false);
create policy admissions_cohorts on academy.cohorts for select to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null);
create policy admissions_enrolments on academy.enrolments for select to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null);
create policy admissions_enrolment_insert on academy.enrolments for insert to tradecortex_admission_admin
    with check ((select academy.current_admission_founder()) is not null and state = 'invited');
create policy admissions_enrolment_lock on academy.enrolments for update to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null) with check (false);
create policy admissions_enquiries on academy.enquiries for select to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null);
create policy admissions_enquiry_link on academy.enquiries for update to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null)
    with check (state = 'linked' and enrolment_id is not null and handled_by = (select academy.current_admission_founder()));
create policy admissions_invitations on academy.student_invitations for select to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null);
create policy admissions_invitation_insert on academy.student_invitations for insert to tradecortex_admission_admin
    with check ((select academy.current_admission_founder()) is not null);
create policy admissions_invitation_replace on academy.student_invitations for update to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null)
    with check (superseded_at is not null and claim_id is null);
create policy admissions_outbox on academy.delivery_outbox for select to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null);
create policy admissions_outbox_insert on academy.delivery_outbox for insert to tradecortex_admission_admin
    with check ((select academy.current_admission_founder()) is not null and state = 'queued');
create policy admissions_outbox_recover on academy.delivery_outbox for update to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null)
    with check (state in ('queued', 'cancelled'));
create policy admissions_class_groups on academy.telegram_class_groups for select to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null);
create policy admissions_memberships on academy.telegram_memberships for select to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null);
create policy admissions_activity on academy.admin_activity for insert to tradecortex_admission_admin
    with check (actor_kind = 'founder' and actor_profile_id = (select academy.current_admission_founder()) and (
        (action = 'enrolment.approved' and target_kind = 'enrolment')
        or (action = 'enquiry.linked' and target_kind = 'enquiry')
        or (action in ('invitation.replaced', 'invitation.delivery_retried') and target_kind = 'invitation')
    ));

create index enrolments_recent on academy.enrolments (cohort_id, created_at desc, id desc);

create function academy.admission_timestamp(p_instant timestamptz) returns text
language sql immutable strict set search_path = '' as $$
    select to_char(p_instant at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"');
$$;

create function academy.admission_enrolment_document(p_id uuid) returns jsonb
language sql stable set search_path = '' as $$
    select document.value || jsonb_build_object(
        'cursorCreatedAt', academy.admission_timestamp(enrolment.created_at),
        'version', encode(sha256(convert_to(jsonb_build_array(document.value, academy.admission_timestamp(enrolment.state_changed_at),
            invite.id, academy.admission_timestamp(invite.used_at), academy.admission_timestamp(invite.superseded_at),
            invite.claim_id, academy.admission_timestamp(invite.claim_until), invite.attempts,
            academy.admission_timestamp(invite.first_attempt_at), academy.admission_timestamp(invite.next_attempt_at),
            invite.lease_id, academy.admission_timestamp(invite.lease_until), academy.admission_timestamp(invite.final_at))::text, 'UTF8')), 'hex')
    )
    from academy.enrolments as enrolment
    join academy.profiles as profile on profile.id = enrolment.profile_id
    join academy.cohorts as cohort on cohort.id = enrolment.cohort_id
    left join lateral (
        select invitation.id, invitation.generation, invitation.expires_at, invitation.used_at,
            invitation.superseded_at, invitation.claim_id, invitation.claim_until,
            delivery.state, delivery.attempts, delivery.first_attempt_at, delivery.next_attempt_at,
            delivery.lease_id, delivery.lease_until, delivery.final_at
        from academy.student_invitations as invitation
        left join academy.delivery_outbox as delivery on delivery.invitation_id = invitation.id
        where invitation.enrolment_id = enrolment.id
        order by invitation.generation desc
        limit 1
    ) as invite on true
    cross join lateral (
        select jsonb_build_object(
            'id', enrolment.id, 'profileId', profile.id, 'cohortCode', cohort.code,
            'name', profile.name, 'email', profile.email, 'state', enrolment.state,
            'replayEntitlement', jsonb_build_object('state', enrolment.replay_state,
                'startsAt', academy.admission_timestamp(enrolment.replay_from),
                'endsAt', academy.admission_timestamp(enrolment.replay_until)),
            'invitation', case when invite.state is not null then jsonb_build_object('generation', invite.generation,
                'expiresAt', academy.admission_timestamp(invite.expires_at), 'state', invite.state) end,
            'currentClassGroupId', (select class_group.id from academy.telegram_class_groups as class_group
                where class_group.cohort_id = enrolment.cohort_id and class_group.retired_at is null),
            'memberships', (select coalesce(jsonb_agg(jsonb_build_object('groupId', membership.class_group_id,
                'state', membership.state, 'changedAt', academy.admission_timestamp(membership.changed_at))
                order by membership.class_group_id), '[]'::jsonb)
                from academy.telegram_memberships as membership where membership.enrolment_id = enrolment.id)
        ) as value
    ) as document
    where enrolment.id = p_id;
$$;

create function academy.admission_invitation_payload_valid(p_token_digest text, p_ciphertext text, p_key_ref text,
    p_valid_for_seconds integer) returns boolean
language sql immutable set search_path = '' as $$
    select coalesce(p_token_digest ~ '^[a-f0-9]{64}$'
        and char_length(p_ciphertext) between 2 and 32768 and p_ciphertext ~ '^[a-f0-9]+$'
        and char_length(p_ciphertext) % 2 = 0
        and char_length(btrim(p_key_ref)) between 1 and 100
        and p_valid_for_seconds > 0, false);
$$;

create function academy.queue_admission_invitation(p_enrolment_id uuid, p_email text, p_generation integer,
    p_token_digest text, p_ciphertext text, p_key_ref text, p_valid_for_seconds integer) returns uuid
language plpgsql volatile set search_path = '' as $$
declare
    invitation_id uuid := gen_random_uuid();
    current_time_at timestamptz := clock_timestamp();
begin
    insert into academy.student_invitations (id, enrolment_id, recipient_email, generation, token_digest, expires_at)
    values (invitation_id, p_enrolment_id, p_email, p_generation, decode(p_token_digest, 'hex'),
        current_time_at + make_interval(secs => p_valid_for_seconds));
    insert into academy.delivery_outbox (invitation_id, ciphertext, key_ref, next_attempt_at)
    values (invitation_id, decode(p_ciphertext, 'hex'), p_key_ref, current_time_at);
    return invitation_id;
end;
$$;

revoke all on function academy.admission_timestamp(timestamptz), academy.admission_enrolment_document(uuid),
    academy.admission_invitation_payload_valid(text, text, text, integer),
    academy.queue_admission_invitation(uuid, text, integer, text, text, text, integer)
    from public, anon, authenticated, service_role;
grant execute on function academy.admission_timestamp(timestamptz), academy.admission_enrolment_document(uuid),
    academy.admission_invitation_payload_valid(text, text, text, integer),
    academy.queue_admission_invitation(uuid, text, integer, text, text, text, integer)
    to tradecortex_admission_admin;

create function public.approve_tc27_enrolment(p_cohort_code text, p_enquiry_id uuid, p_name text, p_email text,
    p_token_digest text, p_ciphertext text, p_key_ref text, p_valid_for_seconds integer) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    target_cohort uuid;
    applicant_name text;
    applicant_email text;
    applicant_id uuid;
    source_state text;
    source_enrolment uuid;
    target_enrolment uuid;
    new_invitation uuid;
    outcome text := 'existing';
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_cohort_code is null or p_cohort_code !~ '^[A-Z0-9][A-Z0-9-]{1,23}$'
        or (p_enquiry_id is not null and (p_name is not null or p_email is not null)) then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    select id into target_cohort from academy.cohorts where code = p_cohort_code;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;

    if p_enquiry_id is null then
        applicant_name := btrim(p_name);
        applicant_email := lower(btrim(p_email));
    else
        select name, email, state, enrolment_id into applicant_name, applicant_email, source_state, source_enrolment
        from academy.enquiries where id = p_enquiry_id for update;
        if not found then return jsonb_build_object('outcome', 'missing'); end if;
        if source_enrolment is not null then
            select enrolment.id into target_enrolment from academy.enrolments as enrolment
            join academy.profiles as profile on profile.id = enrolment.profile_id
            where enrolment.id = source_enrolment and enrolment.cohort_id = target_cohort and profile.email = applicant_email;
            if not found then return jsonb_build_object('outcome', 'conflict'); end if;
            return jsonb_build_object('outcome', 'existing', 'entry', academy.admission_enrolment_document(target_enrolment));
        end if;
        if source_state = 'closed' then return jsonb_build_object('outcome', 'conflict'); end if;
    end if;

    if coalesce(char_length(applicant_name), 0) not between 1 and 120
        or coalesce(char_length(applicant_email), 0) not between 1 and 254
        or applicant_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
        or not academy.admission_invitation_payload_valid(p_token_digest, p_ciphertext, p_key_ref, p_valid_for_seconds) then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    insert into academy.profiles (name, email) values (applicant_name, applicant_email) on conflict (email) do nothing;
    select id into applicant_id from academy.profiles where email = applicant_email for update;
    select id into target_enrolment from academy.enrolments
        where profile_id = applicant_id and cohort_id = target_cohort for update;
    if not found then
        insert into academy.enrolments (profile_id, cohort_id) values (applicant_id, target_cohort)
        on conflict (profile_id, cohort_id) do nothing returning id into target_enrolment;
        if found then
            new_invitation := academy.queue_admission_invitation(target_enrolment, applicant_email, 1,
                p_token_digest, p_ciphertext, p_key_ref, p_valid_for_seconds);
            insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, new_state)
            values (founder, 'founder', 'enrolment.approved', 'enrolment', target_enrolment, new_invitation, 'invited');
            outcome := 'created';
        else
            select id into strict target_enrolment from academy.enrolments
            where profile_id = applicant_id and cohort_id = target_cohort for update;
        end if;
    end if;

    if p_enquiry_id is not null then
        update academy.enquiries set state = 'linked', enrolment_id = target_enrolment,
            handled_at = clock_timestamp(), handled_by = founder where id = p_enquiry_id;
        insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
        values (founder, 'founder', 'enquiry.linked', 'enquiry', p_enquiry_id, target_enrolment, source_state, 'linked');
    end if;
    return jsonb_build_object('outcome', outcome, 'entry', academy.admission_enrolment_document(target_enrolment));
end;
$$;

create function public.list_tc27_enrolments(p_cohort_code text, p_state text, p_limit integer,
    p_before timestamptz, p_before_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    target_cohort uuid;
begin
    if academy.current_admission_founder() is null then raise insufficient_privilege; end if;
    if p_limit is null or p_limit not between 1 and 51
        or (p_state is not null and p_state not in ('invited', 'active', 'paused', 'ended'))
        or (p_before is null) <> (p_before_id is null) then
        raise exception 'Invalid enrolment list parameters' using errcode = '22023';
    end if;
    select id into target_cohort from academy.cohorts where code = p_cohort_code;
    if not found then return null; end if;

    return (select coalesce(jsonb_agg(academy.admission_enrolment_document(page.id)
        order by page.created_at desc, page.id desc), '[]'::jsonb) from (
        select enrolment.id, enrolment.created_at from academy.enrolments as enrolment
        where enrolment.cohort_id = target_cohort and (p_state is null or enrolment.state = p_state)
            and (p_before is null or (enrolment.created_at, enrolment.id) < (p_before, p_before_id))
        order by enrolment.created_at desc, enrolment.id desc limit p_limit
    ) as page);
end;
$$;

create function public.read_tc27_enrolment(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    if academy.current_admission_founder() is null then raise insufficient_privilege; end if;
    return academy.admission_enrolment_document(p_id);
end;
$$;

create function public.recover_tc27_invitation(p_id uuid, p_version text, p_action text, p_token_digest text,
    p_ciphertext text, p_key_ref text, p_valid_for_seconds integer) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    applicant_id uuid;
    applicant_email text;
    enrolment_state text;
    invitation record;
    delivery record;
    next_generation integer;
    new_invitation uuid;
    checked_at timestamptz;
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_action is null or p_action not in ('retry_delivery', 'replace')
        or (p_action = 'replace' and not academy.admission_invitation_payload_valid(
            p_token_digest, p_ciphertext, p_key_ref, p_valid_for_seconds)) then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    select profile_id into applicant_id from academy.enrolments where id = p_id;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    select email into strict applicant_email from academy.profiles where id = applicant_id for update;
    select state into enrolment_state from academy.enrolments where id = p_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    select id, generation, claim_until, expires_at into invitation from academy.student_invitations
    where enrolment_id = p_id and used_at is null and superseded_at is null for update;
    if invitation.id is not null then
        select id, state, ciphertext is not null as has_ciphertext, first_attempt_at into delivery
        from academy.delivery_outbox where invitation_id = invitation.id for update;
    end if;

    if p_version is distinct from (academy.admission_enrolment_document(p_id) ->> 'version') then
        return jsonb_build_object('outcome', 'stale');
    end if;
    checked_at := clock_timestamp();
    if enrolment_state <> 'invited' or invitation.claim_until > checked_at then
        return jsonb_build_object('outcome', 'conflict');
    end if;

    if p_action = 'retry_delivery' then
        if invitation.id is null then return jsonb_build_object('outcome', 'invitation_replacement_required'); end if;
        if delivery.state is null or invitation.expires_at <= checked_at
            or (delivery.state in ('failed', 'uncertain') and (not delivery.has_ciphertext
                or checked_at >= delivery.first_attempt_at + interval '23 hours 59 minutes')) then
            return jsonb_build_object('outcome', 'invitation_replacement_required');
        end if;
        if delivery.state not in ('failed', 'uncertain') then
            return jsonb_build_object('outcome', 'delivery_retry_unavailable');
        end if;
        update academy.delivery_outbox set state = 'queued', next_attempt_at = checked_at, final_at = null,
            last_error_code = null where id = delivery.id;
        insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
        values (founder, 'founder', 'invitation.delivery_retried', 'invitation', invitation.id, p_id, delivery.state, 'queued');
    else
        select coalesce(max(generation), 0) + 1 into next_generation from academy.student_invitations where enrolment_id = p_id;
        if invitation.id is not null then
            update academy.student_invitations set superseded_at = checked_at, claim_id = null, claim_until = null where id = invitation.id;
            update academy.delivery_outbox set state = 'cancelled', ciphertext = null, key_ref = null, next_attempt_at = null,
                lease_id = null, lease_until = null, final_at = checked_at, last_error_code = null
            where invitation_id = invitation.id and state not in ('accepted', 'cancelled');
        end if;
        new_invitation := academy.queue_admission_invitation(p_id, applicant_email, next_generation,
            p_token_digest, p_ciphertext, p_key_ref, p_valid_for_seconds);
        insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, new_state)
        values (founder, 'founder', 'invitation.replaced', 'invitation', new_invitation, invitation.id, 'queued');
    end if;
    return jsonb_build_object('outcome', 'queued', 'entry', academy.admission_enrolment_document(p_id));
end;
$$;

grant create on schema public to tradecortex_admission_admin;
alter function public.approve_tc27_enrolment(text, uuid, text, text, text, text, text, integer) owner to tradecortex_admission_admin;
alter function public.list_tc27_enrolments(text, text, integer, timestamptz, uuid) owner to tradecortex_admission_admin;
alter function public.read_tc27_enrolment(uuid) owner to tradecortex_admission_admin;
alter function public.recover_tc27_invitation(uuid, text, text, text, text, text, integer) owner to tradecortex_admission_admin;
revoke create on schema public from tradecortex_admission_admin;

revoke all on function public.approve_tc27_enrolment(text, uuid, text, text, text, text, text, integer),
    public.list_tc27_enrolments(text, text, integer, timestamptz, uuid), public.read_tc27_enrolment(uuid),
    public.recover_tc27_invitation(uuid, text, text, text, text, text, integer) from public, anon, authenticated, service_role;
grant execute on function public.approve_tc27_enrolment(text, uuid, text, text, text, text, text, integer),
    public.list_tc27_enrolments(text, text, integer, timestamptz, uuid), public.read_tc27_enrolment(uuid),
    public.recover_tc27_invitation(uuid, text, text, text, text, text, integer) to authenticated;
