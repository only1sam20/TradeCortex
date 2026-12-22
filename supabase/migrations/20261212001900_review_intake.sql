alter table academy.reviews add column version bigint not null default 1 check (version > 0);

-- Record the notice a contributor accepted or declined without implying publication consent.
alter table academy.review_revisions add column submission_notice_version text
    check (submission_notice_version is null
        or (char_length(submission_notice_version) between 1 and 80 and submission_notice_version ~ '[^[:space:]]'));

create function academy.bump_review_version() returns trigger
language plpgsql set search_path = '' as $$
begin
    new.version := old.version + 1;
    new.updated_at := clock_timestamp();
    return new;
end;
$$;
revoke all on function academy.bump_review_version() from public, anon, authenticated, service_role;
create trigger bump_review_version before update on academy.reviews
    for each row execute function academy.bump_review_version();

create index admin_review_position_idx on academy.reviews (updated_at desc, id desc);

create role tradecortex_review_admin nologin noinherit nobypassrls;
create role tradecortex_review_contributor nologin noinherit nobypassrls;
grant tradecortex_review_admin, tradecortex_review_contributor to postgres;
grant usage on schema academy, public to tradecortex_review_admin, tradecortex_review_contributor;
grant execute on function academy.current_admission_founder() to tradecortex_review_admin;
grant execute on function academy.admission_timestamp(timestamptz) to tradecortex_review_admin, tradecortex_review_contributor;

grant select (id, kind) on academy.content_entries to tradecortex_review_admin;
grant select (id) on academy.enrolments to tradecortex_review_admin;
grant select (id, relationship_kind, mentorship_entry_id, enrolment_id, verified_at, state,
    latest_revision_id, published_revision_id, updated_at, version),
    insert (id, relationship_kind, mentorship_entry_id, enrolment_id, verified_by),
    update (updated_at) on academy.reviews to tradecortex_review_admin;
grant select (id, review_id, public_name, body, submitted_at, consent_version, consented_at, consent_revoked_at)
    on academy.review_revisions to tradecortex_review_admin;
grant select (id, review_id, generation, used_at, superseded_at),
    insert (review_id, generation, token_digest, issued_at, expires_at), update (superseded_at)
    on academy.review_invitations to tradecortex_review_admin;

grant select (id, state), update (state, latest_revision_id) on academy.reviews to tradecortex_review_contributor;
grant select (id, review_id, generation, token_digest, expires_at, used_at, superseded_at),
    update (used_at) on academy.review_invitations to tradecortex_review_contributor;
grant select (id, review_id, revision_no, submitted_at),
    insert (review_id, revision_no, public_name, body, submitted_at, submission_notice_version, consent_version, consented_at),
    update (public_name, body, submitted_at, submission_notice_version, consent_version, consented_at)
    on academy.review_revisions to tradecortex_review_contributor;
grant select (revision_id) on academy.evidence_objects to tradecortex_review_contributor;

grant insert (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    on academy.admin_activity to tradecortex_review_admin, tradecortex_review_contributor;

create policy review_admin_mentorship_lookup on academy.content_entries for select to tradecortex_review_admin
    using (kind = 'mentorship' and (select academy.current_admission_founder()) is not null);
create policy review_admin_enrolment_lookup on academy.enrolments for select to tradecortex_review_admin
    using ((select academy.current_admission_founder()) is not null);
create policy review_admin_read on academy.reviews for select to tradecortex_review_admin
    using ((select academy.current_admission_founder()) is not null);
create policy review_admin_register on academy.reviews for insert to tradecortex_review_admin
    with check (state = 'invited' and verified_by = (select academy.current_admission_founder()));
create policy review_admin_touch on academy.reviews for update to tradecortex_review_admin
    using (state in ('invited', 'returned') and (select academy.current_admission_founder()) is not null)
    with check (state in ('invited', 'returned') and (select academy.current_admission_founder()) is not null);
create policy review_admin_revision_read on academy.review_revisions for select to tradecortex_review_admin
    using (submitted_at is not null and (select academy.current_admission_founder()) is not null);
create policy review_admin_invitation_read on academy.review_invitations for select to tradecortex_review_admin
    using ((select academy.current_admission_founder()) is not null);
create policy review_admin_invitation_issue on academy.review_invitations for insert to tradecortex_review_admin
    with check ((select academy.current_admission_founder()) is not null and exists (
        select 1 from academy.reviews where id = review_invitations.review_id and state in ('invited', 'returned')
    ));
create policy review_admin_invitation_replace on academy.review_invitations for update to tradecortex_review_admin
    using (used_at is null and superseded_at is null and (select academy.current_admission_founder()) is not null)
    with check (used_at is null and superseded_at is not null and (select academy.current_admission_founder()) is not null);
create policy review_admin_intake_audit on academy.admin_activity for insert to tradecortex_review_admin
    with check (actor_profile_id = (select academy.current_admission_founder()) and actor_kind = 'founder'
        and action in ('review.eligibility_registered', 'review.invitation_issued') and target_kind = 'review');

create policy review_contributor_read on academy.reviews for select to tradecortex_review_contributor
    using (state in ('invited', 'returned', 'pending'));
create policy review_contributor_to_pending on academy.reviews for update to tradecortex_review_contributor
    using (state in ('invited', 'returned'))
    with check (state = 'pending' and latest_revision_id is not null);
create policy review_contributor_current_invitation on academy.review_invitations for select to tradecortex_review_contributor
    using (superseded_at is null and (used_at is null
        or encode(token_digest, 'hex') = current_setting('tc_review.consume_digest', true)));
create policy review_contributor_consume_invitation on academy.review_invitations for update to tradecortex_review_contributor
    using (used_at is null and superseded_at is null
        and encode(token_digest, 'hex') = current_setting('tc_review.consume_digest', true))
    with check (used_at is not null and superseded_at is null
        and encode(token_digest, 'hex') = current_setting('tc_review.consume_digest', true));
create policy review_contributor_revision_identity on academy.review_revisions for select to tradecortex_review_contributor
    using (exists (select 1 from academy.reviews where id = review_revisions.review_id and state in ('invited', 'returned')));
create policy review_contributor_seal_new_revision on academy.review_revisions for insert to tradecortex_review_contributor
    with check (submitted_at is not null and submission_notice_version is not null
        and exists (select 1 from academy.reviews where id = review_revisions.review_id and state in ('invited', 'returned')));
create policy review_contributor_seal_open_revision on academy.review_revisions for update to tradecortex_review_contributor
    using (submitted_at is null)
    with check (submitted_at is not null and submission_notice_version is not null
        and exists (select 1 from academy.reviews where id = review_revisions.review_id and state in ('invited', 'returned')));
create policy review_contributor_has_evidence on academy.evidence_objects for select to tradecortex_review_contributor
    using (exists (select 1 from academy.review_revisions where id = evidence_objects.revision_id and submitted_at is null));
create policy review_contributor_submission_audit on academy.admin_activity for insert to tradecortex_review_contributor
    with check (actor_profile_id is null and actor_kind = 'system'
        and action = 'review.submitted' and target_kind = 'review' and new_state = 'pending');

create function academy.tc_admin_review_document(p_review_id uuid) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object('id', review.id, 'state', review.state, 'eligibility', jsonb_strip_nulls(jsonb_build_object(
        'relationshipKind', review.relationship_kind, 'mentorshipEntryId', review.mentorship_entry_id, 'enrolmentId', review.enrolment_id)),
        'verifiedAt', academy.admission_timestamp(review.verified_at), 'updatedAt', academy.admission_timestamp(review.updated_at),
        'latestSubmission', case when revision.id is not null then jsonb_build_object(
            'id', revision.id, 'displayName', revision.public_name, 'feedback', revision.body,
            'submittedAt', academy.admission_timestamp(revision.submitted_at), 'consentVersion', revision.consent_version,
            'consentedAt', academy.admission_timestamp(revision.consented_at),
            'consentRevokedAt', academy.admission_timestamp(revision.consent_revoked_at), 'evidence', '[]'::jsonb) end,
        'publishedRevisionId', review.published_revision_id)
    from academy.reviews review
    left join academy.review_revisions revision on revision.id = review.latest_revision_id
        and revision.review_id = review.id and revision.submitted_at is not null
    where review.id = p_review_id;
$$;
revoke all on function academy.tc_admin_review_document(uuid) from public, anon, authenticated, service_role;
grant execute on function academy.tc_admin_review_document(uuid) to tradecortex_review_admin;

create function public.list_tc_admin_reviews(p_state text, p_after_updated_at timestamptz, p_after_id uuid, p_limit integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    if academy.current_admission_founder() is null then raise insufficient_privilege; end if;
    if p_limit is null or p_limit not between 1 and 50
        or (p_state is not null and p_state not in ('invited', 'pending', 'returned', 'published', 'withdrawn'))
        or (p_after_updated_at is null) <> (p_after_id is null)
        or (p_after_updated_at is not null and not isfinite(p_after_updated_at)) then
        return jsonb_build_object('outcome', 'invalid');
    end if;
    return (
        with candidates as materialized (
            select id, updated_at from academy.reviews
            where (p_state is null or state = p_state)
                and (p_after_updated_at is null or (updated_at, id) < (p_after_updated_at, p_after_id))
            order by updated_at desc, id desc limit p_limit + 1
        ), page as (
            select id, updated_at from candidates order by updated_at desc, id desc limit p_limit
        )
        select jsonb_build_object('outcome', 'ok', 'items', coalesce(jsonb_agg(
            academy.tc_admin_review_document(id) order by updated_at desc, id desc), '[]'::jsonb),
            'nextPosition', case when (select count(*) from candidates) > p_limit then (
                select jsonb_build_array(academy.admission_timestamp(updated_at), id)
                from page order by updated_at, id limit 1
            ) end)
        from page
    );
end;
$$;

create function public.read_tc_admin_review(p_review_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    if academy.current_admission_founder() is null then raise insufficient_privilege; end if;
    return coalesce((
        select jsonb_build_object('outcome', 'ok', 'review', academy.tc_admin_review_document(id), 'version', version::text)
        from academy.reviews where id = p_review_id
    ), jsonb_build_object('outcome', 'missing'));
end;
$$;

create function public.register_tc_review_eligibility(
    p_review_id uuid, p_relationship_kind text, p_mentorship_entry_id uuid, p_enrolment_id uuid
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    outcome text;
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_review_id is null or p_relationship_kind is null
        or p_relationship_kind not in ('prior_mentorship', 'personal_guidance') then
        return jsonb_build_object('outcome', 'invalid');
    end if;
    if (p_mentorship_entry_id is not null and not exists (
        select 1 from academy.content_entries where id = p_mentorship_entry_id and kind = 'mentorship'
    )) or (p_enrolment_id is not null and not exists (
        select 1 from academy.enrolments where id = p_enrolment_id
    )) then return jsonb_build_object('outcome', 'missing'); end if;

    insert into academy.reviews (id, relationship_kind, mentorship_entry_id, enrolment_id, verified_by)
    values (p_review_id, p_relationship_kind, p_mentorship_entry_id, p_enrolment_id, founder)
    on conflict (id) do nothing;
    if found then
        outcome := 'created';
        insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, new_state)
        values (founder, 'founder', 'review.eligibility_registered', 'review', p_review_id, 'invited');
    else
        if not exists (
            select 1 from academy.reviews where id = p_review_id and relationship_kind = p_relationship_kind
                and mentorship_entry_id is not distinct from p_mentorship_entry_id and enrolment_id is not distinct from p_enrolment_id
        ) then return jsonb_build_object('outcome', 'conflict'); end if;
        outcome := 'reused';
    end if;
    return (
        select jsonb_build_object('outcome', outcome, 'review', academy.tc_admin_review_document(id), 'version', version::text)
        from academy.reviews where id = p_review_id
    );
end;
$$;

create function public.issue_tc_review_invitation(
    p_review_id uuid, p_version text, p_token_digest text, p_valid_seconds integer
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    selected_state text;
    current_version text;
    invitation_id uuid;
    v_issued_at timestamptz;
    v_expires_at timestamptz;
begin
    if founder is null then raise insufficient_privilege; end if;
    select state, version::text into selected_state, current_version from academy.reviews where id = p_review_id;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if selected_state not in ('invited', 'returned') then return jsonb_build_object('outcome', 'conflict'); end if;
    select state, version::text into selected_state, current_version from academy.reviews where id = p_review_id for update;
    if not found then return jsonb_build_object('outcome', 'conflict'); end if;
    if p_version is distinct from current_version then return jsonb_build_object('outcome', 'stale'); end if;
    if p_token_digest is null or p_token_digest collate "C" !~ '^[a-f0-9]{64}$'
        or p_valid_seconds is null or p_valid_seconds not between 900 and 604800 then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    v_issued_at := clock_timestamp();
    v_expires_at := v_issued_at + make_interval(secs => p_valid_seconds);
    begin
        update academy.review_invitations set superseded_at = v_issued_at
        where review_id = p_review_id and used_at is null and superseded_at is null;
        insert into academy.review_invitations (review_id, generation, token_digest, issued_at, expires_at)
        select p_review_id, coalesce(max(generation), 0) + 1, decode(p_token_digest, 'hex'), v_issued_at, v_expires_at
        from academy.review_invitations where review_id = p_review_id returning id into invitation_id;
    exception when unique_violation then
        return jsonb_build_object('outcome', 'conflict');
    end;
    update academy.reviews set updated_at = v_issued_at where id = p_review_id returning version::text into current_version;
    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, new_state)
    values (founder, 'founder', 'review.invitation_issued', 'review', p_review_id, invitation_id, selected_state);
    return jsonb_build_object('outcome', 'issued', 'reviewId', p_review_id, 'version', current_version,
        'expiresAt', academy.admission_timestamp(v_expires_at));
end;
$$;

create function public.read_tc_review_form(p_token_digest text) returns jsonb
language sql stable security definer set search_path = '' as $$
    select coalesce((
        select jsonb_build_object('outcome', 'ok', 'expiresAt', academy.admission_timestamp(invite.expires_at))
        from academy.review_invitations invite
        join academy.reviews review on review.id = invite.review_id
        where invite.token_digest = case when p_token_digest collate "C" ~ '^[a-f0-9]{64}$' then decode(p_token_digest, 'hex') end
            and invite.used_at is null and invite.superseded_at is null and invite.expires_at > statement_timestamp()
            and review.state in ('invited', 'returned')
    ), jsonb_build_object('outcome', 'unavailable'));
$$;

create function public.submit_tc_review(p_token_digest text, p_display_name text, p_feedback text,
    p_granted boolean, p_notice_version text, p_current_notice_version text, p_evidence_ids uuid[])
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    selected_invite uuid;
    selected_review uuid;
    selected_state text;
    selected_revision uuid;
    digest bytea;
    v_submitted_at timestamptz;
begin
    if p_token_digest is null or p_token_digest collate "C" !~ '^[a-f0-9]{64}$' then
        return jsonb_build_object('outcome', 'unavailable');
    end if;
    digest := decode(p_token_digest, 'hex');
    select id, review_id into selected_invite, selected_review from academy.review_invitations
    where token_digest = digest and expires_at > clock_timestamp();
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;

    -- Match the founder's lock order and recheck expiry and generation after acquiring the review lock.
    select state into selected_state from academy.reviews where id = selected_review for update;
    if not found or selected_state not in ('invited', 'returned') or not exists (
        select 1 from academy.review_invitations where id = selected_invite and token_digest = digest
            and review_id = selected_review and used_at is null and superseded_at is null and expires_at > clock_timestamp()
    ) then return jsonb_build_object('outcome', 'unavailable'); end if;

    if p_granted is null or p_display_name is null or char_length(p_display_name) not between 1 and 100
        or p_display_name !~ '[^[:space:]]' or p_display_name ~ '[[:cntrl:]]'
        or p_feedback is null or char_length(p_feedback) not between 1 and 6000 or p_feedback !~ '[^[:space:]]'
        or p_notice_version is null or char_length(p_notice_version) not between 1 and 80
        or p_notice_version !~ '[^[:space:]]' or p_evidence_ids is null then
        return jsonb_build_object('outcome', 'invalid');
    end if;
    if p_current_notice_version is distinct from p_notice_version then
        return jsonb_build_object('outcome', 'consent_notice_changed');
    end if;

    select id into selected_revision from academy.review_revisions
    where review_id = selected_review and academy.review_revisions.submitted_at is null;
    if cardinality(p_evidence_ids) <> 0 or exists (
        select 1 from academy.evidence_objects where revision_id = selected_revision
    ) then return jsonb_build_object('outcome', 'evidence_not_ready'); end if;

    v_submitted_at := clock_timestamp();
    if selected_revision is null then
        insert into academy.review_revisions (review_id, revision_no, public_name, body, submitted_at,
            submission_notice_version, consent_version, consented_at)
        select selected_review, coalesce(max(revision_no), 0) + 1, btrim(p_display_name), btrim(p_feedback), v_submitted_at,
            p_notice_version, case when p_granted then p_notice_version end, case when p_granted then v_submitted_at end
        from academy.review_revisions where review_id = selected_review returning id into selected_revision;
    else
        update academy.review_revisions set public_name = btrim(p_display_name), body = btrim(p_feedback),
            submitted_at = v_submitted_at, submission_notice_version = p_notice_version,
            consent_version = case when p_granted then p_notice_version end,
            consented_at = case when p_granted then v_submitted_at end
        where id = selected_revision;
    end if;
    -- PostgreSQL rechecks the read policy on the written row. Expose only the verified
    -- invitation digest for this transition and close that scope before returning.
    perform set_config('tc_review.consume_digest', p_token_digest, true);
    update academy.review_invitations set used_at = v_submitted_at
    where id = selected_invite and token_digest = digest and used_at is null and superseded_at is null;
    perform set_config('tc_review.consume_digest', '', true);
    update academy.reviews set state = 'pending', latest_revision_id = selected_revision where id = selected_review;
    insert into academy.admin_activity (actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    values ('system', 'review.submitted', 'review', selected_review, selected_revision, selected_state, 'pending');
    return jsonb_build_object('outcome', 'submitted', 'submittedAt', academy.admission_timestamp(v_submitted_at));
end;
$$;

grant create on schema public to tradecortex_review_admin, tradecortex_review_contributor;
alter function public.list_tc_admin_reviews(text, timestamptz, uuid, integer) owner to tradecortex_review_admin;
alter function public.read_tc_admin_review(uuid) owner to tradecortex_review_admin;
alter function public.register_tc_review_eligibility(uuid, text, uuid, uuid) owner to tradecortex_review_admin;
alter function public.issue_tc_review_invitation(uuid, text, text, integer) owner to tradecortex_review_admin;
alter function public.read_tc_review_form(text) owner to tradecortex_review_contributor;
alter function public.submit_tc_review(text, text, text, boolean, text, text, uuid[]) owner to tradecortex_review_contributor;
revoke create on schema public from tradecortex_review_admin, tradecortex_review_contributor;

revoke all on function public.list_tc_admin_reviews(text, timestamptz, uuid, integer), public.read_tc_admin_review(uuid),
    public.register_tc_review_eligibility(uuid, text, uuid, uuid), public.issue_tc_review_invitation(uuid, text, text, integer),
    public.read_tc_review_form(text), public.submit_tc_review(text, text, text, boolean, text, text, uuid[])
    from public, anon, authenticated, service_role;
grant execute on function public.list_tc_admin_reviews(text, timestamptz, uuid, integer), public.read_tc_admin_review(uuid),
    public.register_tc_review_eligibility(uuid, text, uuid, uuid), public.issue_tc_review_invitation(uuid, text, text, integer)
    to authenticated;
grant execute on function public.read_tc_review_form(text), public.submit_tc_review(text, text, text, boolean, text, text, uuid[])
    to service_role;

create or replace function public.take_tc_account_attempt(p_purpose text, p_network text, p_subject text) returns integer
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
        when 'review_prepare' then v_subject_cap := 10; v_network_cap := 30;
        when 'review_submit' then v_subject_cap := 8; v_network_cap := 30;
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
