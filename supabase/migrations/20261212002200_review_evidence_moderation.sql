create function academy.tc_review_derivative_is_canonical(p_key text, p_revision_id uuid, p_id uuid, p_media_type text)
returns boolean language sql immutable set search_path = '' as $$
    select coalesce(case p_media_type
        when 'image/png' then p_key = 'display/' || p_revision_id || '/' || p_id || '.png'
        when 'image/jpeg' then p_key in ('display/' || p_revision_id || '/' || p_id || '.jpg',
            'display/' || p_revision_id || '/' || p_id || '.jpeg')
        when 'image/webp' then p_key = 'display/' || p_revision_id || '/' || p_id || '.webp'
        else false end, false);
$$;
revoke all on function academy.tc_review_derivative_is_canonical(text, uuid, uuid, text)
    from public, anon, authenticated, service_role;
grant execute on function academy.tc_review_derivative_is_canonical(text, uuid, uuid, text)
    to tradecortex_review_admin, tradecortex_review_moderator;

grant select (id, revision_id, invitation_id, display_key, media_type, state, approved_at)
    on academy.evidence_objects to tradecortex_review_admin, tradecortex_review_moderator;
grant select (id, review_id, used_at) on academy.review_invitations to tradecortex_review_moderator;

create policy review_admin_submitted_evidence on academy.evidence_objects for select to tradecortex_review_admin
    using (state = 'ready' and (select academy.current_admission_founder()) is not null and exists (
        select 1 from academy.review_revisions revision join academy.reviews review
            on review.id = revision.review_id and review.latest_revision_id = revision.id
        where revision.id = evidence_objects.revision_id and revision.submitted_at is not null
    ));
create policy review_moderator_used_invitation on academy.review_invitations for select to tradecortex_review_moderator
    using (used_at is not null and (select academy.current_admission_founder()) is not null);

alter policy review_moderator_evidence_clear on academy.evidence_objects
    with check ((approved_at is null or state = 'ready') and (select academy.current_admission_founder()) is not null);

create function public.read_tc_admin_review_evidence(p_review_id uuid, p_evidence_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    if academy.current_admission_founder() is null then raise insufficient_privilege; end if;
    return coalesce((
        select jsonb_build_object('outcome', 'ok', 'displayKey', e.display_key,
            'mediaType', e.media_type, 'revisionId', revision.id)
        from academy.reviews review
        join academy.review_revisions revision on revision.id = review.latest_revision_id and revision.review_id = review.id
        join academy.evidence_objects e on e.revision_id = revision.id
        where review.id = p_review_id and e.id = p_evidence_id and revision.submitted_at is not null and e.state = 'ready'
            and academy.tc_review_derivative_is_canonical(e.display_key, revision.id, e.id, e.media_type)
    ), jsonb_build_object('outcome', 'unavailable'));
end;
$$;
grant create on schema public to tradecortex_review_admin;
alter function public.read_tc_admin_review_evidence(uuid, uuid) owner to tradecortex_review_admin;
revoke create on schema public from tradecortex_review_admin;
revoke all on function public.read_tc_admin_review_evidence(uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function public.read_tc_admin_review_evidence(uuid, uuid) to authenticated;

create or replace function academy.tc_admin_review_document(p_review_id uuid) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object('id', review.id, 'state', review.state, 'eligibility', jsonb_strip_nulls(jsonb_build_object(
        'relationshipKind', review.relationship_kind, 'mentorshipEntryId', review.mentorship_entry_id, 'enrolmentId', review.enrolment_id)),
        'verifiedAt', academy.admission_timestamp(review.verified_at), 'updatedAt', academy.admission_timestamp(review.updated_at),
        'latestSubmission', case when revision.id is not null then jsonb_build_object(
            'id', revision.id, 'displayName', revision.public_name, 'feedback', revision.body,
            'submittedAt', academy.admission_timestamp(revision.submitted_at), 'consentVersion', revision.consent_version,
            'consentedAt', academy.admission_timestamp(revision.consented_at),
            'consentRevokedAt', academy.admission_timestamp(revision.consent_revoked_at), 'evidence', coalesce((
                select jsonb_agg(jsonb_build_object('id', e.id, 'previewPath',
                    '/api/v1/admin/reviews/' || review.id || '/evidence/' || e.id,
                    'approved', e.approved_at is not null) order by e.id)
                from academy.evidence_objects e where e.revision_id = revision.id and e.state = 'ready'
                    and academy.tc_review_derivative_is_canonical(e.display_key, revision.id, e.id, e.media_type)
            ), '[]'::jsonb)) end,
        'publishedRevisionId', review.published_revision_id)
    from academy.reviews review
    left join academy.review_revisions revision on revision.id = review.latest_revision_id
        and revision.review_id = review.id and revision.submitted_at is not null
    where review.id = p_review_id;
$$;

create or replace function public.moderate_tc_review(
    p_review_id uuid, p_version text, p_action text, p_revision_id uuid, p_approved_evidence_ids uuid[]
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    selected_review record;
    selected_revision record;
    current_version text;
    current_consent boolean;
    resulting_state text;
    audit_action text;
    decided_at timestamptz;
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_action is null or p_action not in ('publish', 'return_for_edits', 'withdraw', 'record_consent_withdrawal')
        or p_revision_id is null
        or (p_action = 'publish' and p_approved_evidence_ids is null)
        or (p_action <> 'publish' and coalesce(cardinality(p_approved_evidence_ids), 0) <> 0) then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    -- Use the same parent lock as contributor submission and invitation issuance.
    select id, state, latest_revision_id, published_revision_id, mentorship_entry_id, version
    into selected_review from academy.reviews where id = p_review_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if p_version is distinct from selected_review.version::text then return jsonb_build_object('outcome', 'stale'); end if;
    if p_revision_id is distinct from selected_review.latest_revision_id then return jsonb_build_object('outcome', 'conflict'); end if;

    select public_name, body, submitted_at, consent_version, consented_at, consent_revoked_at into selected_revision
    from academy.review_revisions where id = p_revision_id and review_id = p_review_id and submitted_at is not null;
    if not found then return jsonb_build_object('outcome', 'conflict'); end if;
    decided_at := clock_timestamp();
    current_consent := selected_revision.consent_version is not null
        and selected_revision.consent_version ~ '[^[:space:]]'
        and isfinite(selected_revision.consented_at) and selected_revision.consented_at <= decided_at
        and selected_revision.consent_revoked_at is null;

    case p_action
        when 'publish' then
            if selected_review.state <> 'pending' then return jsonb_build_object('outcome', 'conflict'); end if;
            if current_consent is not true then return jsonb_build_object('outcome', 'consent_required'); end if;
            if (select count(*) from academy.evidence_objects e
                join academy.review_invitations invite on invite.id = e.invitation_id and invite.review_id = p_review_id
                where e.revision_id = p_revision_id and e.id = any(p_approved_evidence_ids)
                    and e.state = 'ready' and invite.used_at = selected_revision.submitted_at
                    and academy.tc_review_derivative_is_canonical(e.display_key, p_revision_id, e.id, e.media_type)
            ) <> cardinality(p_approved_evidence_ids) then return jsonb_build_object('outcome', 'evidence_not_ready'); end if;
            if not isfinite(selected_revision.submitted_at) or selected_revision.submitted_at > decided_at
                or char_length(selected_revision.public_name) not between 1 and 100
                or selected_revision.public_name !~ '[^[:space:]]'
                or char_length(selected_revision.body) not between 1 and 6000 or selected_revision.body !~ '[^[:space:]]'
                or (selected_review.mentorship_entry_id is not null and not exists (
                    select 1 from academy.content_entries where id = selected_review.mentorship_entry_id
                )) then return jsonb_build_object('outcome', 'conflict'); end if;
            update academy.evidence_objects e set approved_at = case when e.id = any(p_approved_evidence_ids) then decided_at end
            where e.revision_id = p_revision_id and (e.approved_at is not null or e.id = any(p_approved_evidence_ids));
            resulting_state := 'published';
            audit_action := 'review.published';
        when 'return_for_edits' then
            if selected_review.state <> 'pending' then return jsonb_build_object('outcome', 'conflict'); end if;
            resulting_state := 'returned';
            audit_action := 'review.returned';
        when 'withdraw' then
            if selected_review.state <> 'published' or selected_review.published_revision_id is distinct from p_revision_id then
                return jsonb_build_object('outcome', 'conflict');
            end if;
            resulting_state := 'withdrawn';
            audit_action := 'review.withdrawn';
        when 'record_consent_withdrawal' then
            if selected_review.state not in ('pending', 'returned', 'published', 'withdrawn')
                or (selected_review.state = 'published' and selected_review.published_revision_id is distinct from p_revision_id)
                or current_consent is not true then
                return jsonb_build_object('outcome', 'conflict');
            end if;
            update academy.review_revisions set consent_revoked_at = decided_at where id = p_revision_id and review_id = p_review_id;
            resulting_state := 'withdrawn';
            audit_action := 'review.consent_withdrawal_recorded';
    end case;

    update academy.reviews set state = resulting_state,
        published_revision_id = case when resulting_state = 'published' then p_revision_id end,
        published_at = case when resulting_state = 'published' then decided_at end
    where id = p_review_id returning version::text into current_version;
    if resulting_state = 'withdrawn' then
        update academy.evidence_objects set state = 'purge_due', approved_at = null,
            purge_after = greatest(decided_at, purge_after, upload_grant_expires_at)
        where revision_id = p_revision_id and state <> 'purged';
    end if;
    insert into academy.admin_activity (
        actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state
    ) values (founder, 'founder', audit_action, 'review', p_review_id, p_revision_id, selected_review.state, resulting_state);
    return jsonb_build_object('outcome', 'updated', 'review', academy.tc_admin_review_document(p_review_id),
        'version', current_version);
end;
$$;
