alter table academy.evidence_objects
    add column invitation_id uuid references academy.review_invitations(id) on delete restrict,
    add column verification_id uuid,
    add column verification_until timestamptz,
    add check ((verification_id is null) = (verification_until is null));

create index review_evidence_invitation_idx on academy.evidence_objects (invitation_id, revision_id, state);

grant select (id, invitation_id, original_key, display_key, state, size_bytes, media_type,
    reservation_expires_at, upload_grant_expires_at, verification_id, verification_until, purge_after),
    insert (id, invitation_id, revision_id, original_key, size_bytes, media_type, reservation_expires_at),
    update (state, display_key, upload_grant_expires_at, verification_id, verification_until, purge_after)
    on academy.evidence_objects to tradecortex_review_contributor;

create policy review_contributor_reserve_evidence on academy.evidence_objects for insert to tradecortex_review_contributor
    with check (state = 'reserved' and invitation_id is not null and exists (
        select 1 from academy.review_revisions where id = evidence_objects.revision_id and submitted_at is null
    ));
create policy review_contributor_update_evidence on academy.evidence_objects for update to tradecortex_review_contributor
    using (exists (select 1 from academy.review_revisions where id = evidence_objects.revision_id and submitted_at is null))
    with check (state in ('reserved', 'ready', 'rejected', 'purge_due') and approved_at is null and exists (
        select 1 from academy.review_revisions where id = evidence_objects.revision_id and submitted_at is null
    ));
create policy review_contributor_open_revision on academy.review_revisions for insert to tradecortex_review_contributor
    with check (submitted_at is null and public_name is null and body is null and consent_version is null
        and exists (select 1 from academy.reviews where id = review_revisions.review_id and state in ('invited', 'returned')));

create function academy.lock_tc_review_invitation(p_digest text) returns table (review_id uuid, invitation_id uuid)
language plpgsql volatile set search_path = '' as $$
declare
    selected_review uuid;
    selected_invite uuid;
    digest bytea;
begin
    if p_digest is null or p_digest collate "C" !~ '^[a-f0-9]{64}$' then return; end if;
    digest := decode(p_digest, 'hex');
    select invite.review_id, invite.id into selected_review, selected_invite
    from academy.review_invitations invite where invite.token_digest = digest
        and invite.used_at is null and invite.superseded_at is null and invite.expires_at > clock_timestamp();
    if not found then return; end if;
    perform 1 from academy.reviews r where r.id = selected_review and r.state in ('invited', 'returned') for update;
    if not found then return; end if;
    return query select invite.review_id, invite.id from academy.review_invitations invite
    where invite.id = selected_invite and invite.review_id = selected_review and invite.token_digest = digest
        and invite.used_at is null and invite.superseded_at is null and invite.expires_at > clock_timestamp();
end;
$$;

create function academy.tc_review_evidence_document(p_id uuid, p_state text, p_expires timestamptz) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object('id', p_id, 'state', p_state, 'reservationExpiresAt', academy.admission_timestamp(p_expires));
$$;

create function academy.tc_review_image_extension(p_media_type text) returns text
language sql immutable set search_path = '' as $$
    select case p_media_type when 'image/png' then 'png' when 'image/jpeg' then 'jpg' when 'image/webp' then 'webp' end;
$$;

revoke all on function academy.lock_tc_review_invitation(text), academy.tc_review_evidence_document(uuid, text, timestamptz),
    academy.tc_review_image_extension(text) from public, anon, authenticated, service_role;
grant execute on function academy.lock_tc_review_invitation(text), academy.tc_review_evidence_document(uuid, text, timestamptz),
    academy.tc_review_image_extension(text) to tradecortex_review_contributor;

create or replace function public.read_tc_review_form(p_token_digest text) returns jsonb
language sql stable security definer set search_path = '' as $$
    select coalesce((
        select jsonb_build_object('outcome', 'ok', 'expiresAt', academy.admission_timestamp(invite.expires_at),
            'evidence', coalesce((select jsonb_agg(academy.tc_review_evidence_document(e.id, e.state, e.reservation_expires_at)
                order by e.id) from academy.evidence_objects e
                join academy.review_revisions draft on draft.id = e.revision_id and draft.submitted_at is null
                where e.invitation_id = invite.id and draft.review_id = review.id and e.state not in ('purge_due', 'purged')), '[]'::jsonb))
        from academy.review_invitations invite join academy.reviews review on review.id = invite.review_id
        where invite.token_digest = case when p_token_digest collate "C" ~ '^[a-f0-9]{64}$' then decode(p_token_digest, 'hex') end
            and invite.used_at is null and invite.superseded_at is null and invite.expires_at > statement_timestamp()
            and review.state in ('invited', 'returned')
    ), jsonb_build_object('outcome', 'unavailable'));
$$;

create function public.reserve_tc_review_evidence(p_token_digest text, p_evidence_id uuid, p_media_type text,
    p_size_bytes bigint, p_max_bytes bigint, p_max_count integer, p_reservation_seconds integer) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    scope record;
    draft_id uuid;
    object record;
    extension text := academy.tc_review_image_extension(p_media_type);
    reserved_until timestamptz;
    object_key text;
begin
    select * into scope from academy.lock_tc_review_invitation(p_token_digest);
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;
    if p_evidence_id is null or extension is null or p_size_bytes is null or p_max_bytes is null
        or p_max_bytes not between 1 and 16777216 or p_size_bytes not between 1 and p_max_bytes
        or p_max_count is null or p_max_count not between 1 and 12
        or p_reservation_seconds is null or p_reservation_seconds not between 60 and 1800 then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    select id into draft_id from academy.review_revisions where review_id = scope.review_id and submitted_at is null;
    if found then
        select id, original_key, media_type, size_bytes, reservation_expires_at, state into object
        from academy.evidence_objects where id = p_evidence_id and revision_id = draft_id and invitation_id = scope.invitation_id;
        if found then
            if object.state <> 'reserved' or object.reservation_expires_at <= clock_timestamp()
                or object.media_type <> p_media_type or object.size_bytes <> p_size_bytes then
                return jsonb_build_object('outcome', 'conflict');
            end if;
            return jsonb_build_object('outcome', 'reserved', 'originalKey', object.original_key,
                'reservationExpiresAt', academy.admission_timestamp(object.reservation_expires_at));
        end if;
        if (select count(*) from academy.evidence_objects where revision_id = draft_id and invitation_id = scope.invitation_id
            and (state = 'ready' or (state = 'reserved' and reservation_expires_at > clock_timestamp()))) >= p_max_count then
            return jsonb_build_object('outcome', 'limit_reached');
        end if;
    else
        insert into academy.review_revisions (review_id, revision_no)
        select scope.review_id, coalesce(max(revision_no), 0) + 1 from academy.review_revisions where review_id = scope.review_id
        returning id into draft_id;
    end if;
    object_key := 'original/' || draft_id || '/' || p_evidence_id || '.' || extension;
    reserved_until := clock_timestamp() + make_interval(secs => p_reservation_seconds);
    insert into academy.evidence_objects (id, invitation_id, revision_id, original_key, size_bytes, media_type, reservation_expires_at)
    values (p_evidence_id, scope.invitation_id, draft_id, object_key, p_size_bytes, p_media_type, reserved_until)
    on conflict do nothing;
    if not found then return jsonb_build_object('outcome', 'conflict'); end if;
    return jsonb_build_object('outcome', 'reserved', 'originalKey', object_key,
        'reservationExpiresAt', academy.admission_timestamp(reserved_until));
end;
$$;

create function public.record_tc_review_evidence_grant(p_token_digest text, p_evidence_id uuid,
    p_upload_grant_expires_at timestamptz) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    scope record;
begin
    select * into scope from academy.lock_tc_review_invitation(p_token_digest);
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;
    if p_upload_grant_expires_at is null or p_upload_grant_expires_at <= clock_timestamp()
        or p_upload_grant_expires_at > clock_timestamp() + interval '2 hours 10 minutes' then
        return jsonb_build_object('outcome', 'invalid');
    end if;
    update academy.evidence_objects e
    set upload_grant_expires_at = greatest(e.upload_grant_expires_at, p_upload_grant_expires_at)
    where e.id = p_evidence_id and e.invitation_id = scope.invitation_id and e.state = 'reserved'
        and e.reservation_expires_at > clock_timestamp();
    return jsonb_build_object('outcome', case when found then 'recorded' else 'conflict' end);
end;
$$;

create function public.claim_tc_review_evidence(p_token_digest text, p_evidence_id uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    scope record;
    object record;
    claim_id uuid := gen_random_uuid();
    derivative text;
begin
    select * into scope from academy.lock_tc_review_invitation(p_token_digest);
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;
    select id, revision_id, original_key, media_type, size_bytes, reservation_expires_at, state, verification_until into object
    from academy.evidence_objects where id = p_evidence_id and invitation_id = scope.invitation_id;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if object.state in ('ready', 'rejected') then
        return jsonb_build_object('outcome', object.state, 'evidence', academy.tc_review_evidence_document(
            object.id, object.state, object.reservation_expires_at));
    end if;
    if object.state <> 'reserved' or object.reservation_expires_at <= clock_timestamp()
        or object.verification_until > clock_timestamp() then return jsonb_build_object('outcome', 'conflict'); end if;
    derivative := 'display/' || object.revision_id || '/' || object.id || '.' || academy.tc_review_image_extension(object.media_type);
    update academy.evidence_objects set display_key = derivative, verification_id = claim_id,
        verification_until = clock_timestamp() + interval '2 minutes' where id = object.id;
    return jsonb_build_object('outcome', 'verifying', 'verificationId', claim_id,
        'originalKey', object.original_key, 'displayKey', derivative, 'mediaType', object.media_type, 'sizeBytes', object.size_bytes);
end;
$$;

create function public.finish_tc_review_evidence(p_token_digest text, p_evidence_id uuid, p_verification_id uuid,
    p_result text, p_actual_size_bytes bigint) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    scope record;
    object record;
begin
    select * into scope from academy.lock_tc_review_invitation(p_token_digest);
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;
    if p_result is null or p_result not in ('ready', 'rejected', 'retry') or p_verification_id is null then
        return jsonb_build_object('outcome', 'invalid');
    end if;
    update academy.evidence_objects e set state = case when p_result = 'retry' then 'reserved' else p_result end,
        verification_id = null, verification_until = null,
        purge_after = case when p_result = 'rejected' then greatest(clock_timestamp(), e.upload_grant_expires_at, e.verification_until) end
    where e.id = p_evidence_id and e.invitation_id = scope.invitation_id and e.state = 'reserved'
        and e.verification_id = p_verification_id and e.verification_until > clock_timestamp()
        and (p_result <> 'ready' or p_actual_size_bytes = e.size_bytes)
    returning id, state, reservation_expires_at into object;
    if not found then return jsonb_build_object('outcome', 'conflict'); end if;
    return jsonb_build_object('outcome', p_result, 'evidence', academy.tc_review_evidence_document(
        object.id, object.state, object.reservation_expires_at));
end;
$$;

create function public.discard_tc_review_evidence(p_token_digest text, p_evidence_id uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    scope record;
begin
    select * into scope from academy.lock_tc_review_invitation(p_token_digest);
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;
    if not exists (select 1 from academy.evidence_objects where id = p_evidence_id and invitation_id = scope.invitation_id) then
        return jsonb_build_object('outcome', 'missing');
    end if;
    update academy.evidence_objects e set state = 'purge_due', verification_id = null, verification_until = null,
        purge_after = greatest(clock_timestamp(), e.purge_after, e.upload_grant_expires_at, e.verification_until)
    where e.id = p_evidence_id and e.invitation_id = scope.invitation_id and e.state not in ('purge_due', 'purged');
    return jsonb_build_object('outcome', 'discarded');
end;
$$;

grant create on schema public to tradecortex_review_contributor;
alter function public.reserve_tc_review_evidence(text, uuid, text, bigint, bigint, integer, integer) owner to tradecortex_review_contributor;
alter function public.record_tc_review_evidence_grant(text, uuid, timestamptz) owner to tradecortex_review_contributor;
alter function public.claim_tc_review_evidence(text, uuid) owner to tradecortex_review_contributor;
alter function public.finish_tc_review_evidence(text, uuid, uuid, text, bigint) owner to tradecortex_review_contributor;
alter function public.discard_tc_review_evidence(text, uuid) owner to tradecortex_review_contributor;
revoke create on schema public from tradecortex_review_contributor;
revoke all on function public.reserve_tc_review_evidence(text, uuid, text, bigint, bigint, integer, integer),
    public.record_tc_review_evidence_grant(text, uuid, timestamptz), public.claim_tc_review_evidence(text, uuid),
    public.finish_tc_review_evidence(text, uuid, uuid, text, bigint), public.discard_tc_review_evidence(text, uuid)
    from public, anon, authenticated, service_role;
grant execute on function public.reserve_tc_review_evidence(text, uuid, text, bigint, bigint, integer, integer),
    public.record_tc_review_evidence_grant(text, uuid, timestamptz), public.claim_tc_review_evidence(text, uuid),
    public.finish_tc_review_evidence(text, uuid, uuid, text, bigint), public.discard_tc_review_evidence(text, uuid)
    to service_role;

create or replace function public.submit_tc_review(p_token_digest text, p_display_name text, p_feedback text,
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
    if (select count(*) from academy.evidence_objects
        where revision_id = selected_revision and invitation_id = selected_invite
            and id = any(p_evidence_ids) and state = 'ready') <> cardinality(p_evidence_ids) then
        return jsonb_build_object('outcome', 'evidence_not_ready');
    end if;

    update academy.evidence_objects e set state = 'purge_due',
        verification_id = null, verification_until = null,
        purge_after = greatest(clock_timestamp(), e.purge_after, e.upload_grant_expires_at, e.verification_until)
    where e.revision_id = selected_revision and e.state not in ('purged', 'purge_due')
        and (e.invitation_id is distinct from selected_invite or not (e.id = any(p_evidence_ids)));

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
        when 'review_evidence' then v_subject_cap := 80; v_network_cap := 160;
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
