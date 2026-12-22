create role tradecortex_review_moderator nologin noinherit nobypassrls;
grant tradecortex_review_moderator to postgres;
grant usage on schema academy, public to tradecortex_review_moderator;
grant execute on function academy.current_admission_founder(), academy.tc_admin_review_document(uuid),
    academy.admission_timestamp(timestamptz)
    to tradecortex_review_moderator;

grant select (id, kind, slug, published_revision_id) on academy.content_entries to tradecortex_review_moderator;
grant select (id, relationship_kind, mentorship_entry_id, enrolment_id, verified_at, state,
    latest_revision_id, published_revision_id, updated_at, version),
    update (state, published_revision_id, published_at) on academy.reviews to tradecortex_review_moderator;
grant select (id, review_id, public_name, body, submitted_at, consent_version, consented_at, consent_revoked_at),
    update (consent_revoked_at) on academy.review_revisions to tradecortex_review_moderator;
grant select (revision_id, state, approved_at, purge_after, upload_grant_expires_at),
    update (state, approved_at, purge_after) on academy.evidence_objects to tradecortex_review_moderator;
grant insert (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    on academy.admin_activity to tradecortex_review_moderator;

create policy review_moderator_mentorship on academy.content_entries for select to tradecortex_review_moderator
    using (kind = 'mentorship' and published_revision_id is not null
        and char_length(slug) between 1 and 100 and slug collate "C" ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
        and (select academy.current_admission_founder()) is not null);
create policy review_moderator_read on academy.reviews for select to tradecortex_review_moderator
    using ((select academy.current_admission_founder()) is not null);
create policy review_moderator_decide on academy.reviews for update to tradecortex_review_moderator
    using ((select academy.current_admission_founder()) is not null)
    with check (state in ('returned', 'published', 'withdrawn') and (select academy.current_admission_founder()) is not null);
create policy review_moderator_submitted_revision on academy.review_revisions for select to tradecortex_review_moderator
    using (submitted_at is not null and (select academy.current_admission_founder()) is not null);
create policy review_moderator_revoke_consent on academy.review_revisions for update to tradecortex_review_moderator
    using (submitted_at is not null and consented_at is not null and consent_revoked_at is null
        and (select academy.current_admission_founder()) is not null)
    with check (consented_at is not null and consent_revoked_at is not null
        and (select academy.current_admission_founder()) is not null);
create policy review_moderator_evidence_read on academy.evidence_objects for select to tradecortex_review_moderator
    using (exists (
        select 1 from academy.review_revisions revision join academy.reviews review
            on review.id = revision.review_id and review.latest_revision_id = revision.id
        where revision.id = evidence_objects.revision_id
    ));
create policy review_moderator_evidence_clear on academy.evidence_objects for update to tradecortex_review_moderator
    using ((select academy.current_admission_founder()) is not null)
    with check (approved_at is null and (select academy.current_admission_founder()) is not null);
create policy review_moderator_audit on academy.admin_activity for insert to tradecortex_review_moderator
    with check (actor_kind = 'founder' and actor_profile_id = (select academy.current_admission_founder())
        and target_kind = 'review' and action in (
            'review.published', 'review.returned', 'review.withdrawn', 'review.consent_withdrawal_recorded'
        ));

create function public.moderate_tc_review(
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
            if cardinality(p_approved_evidence_ids) <> 0 then return jsonb_build_object('outcome', 'evidence_not_ready'); end if;
            if not isfinite(selected_revision.submitted_at) or selected_revision.submitted_at > decided_at
                or char_length(selected_revision.public_name) not between 1 and 100
                or selected_revision.public_name !~ '[^[:space:]]'
                or char_length(selected_revision.body) not between 1 and 6000 or selected_revision.body !~ '[^[:space:]]'
                or (selected_review.mentorship_entry_id is not null and not exists (
                    select 1 from academy.content_entries where id = selected_review.mentorship_entry_id
                )) then return jsonb_build_object('outcome', 'conflict'); end if;
            -- Text publication must not expose an old evidence approval on this revision.
            update academy.evidence_objects set approved_at = null where revision_id = p_revision_id and approved_at is not null;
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

grant create on schema public to tradecortex_review_moderator;
alter function public.moderate_tc_review(uuid, text, text, uuid, uuid[]) owner to tradecortex_review_moderator;
revoke create on schema public from tradecortex_review_moderator;
revoke all on function public.moderate_tc_review(uuid, text, text, uuid, uuid[]) from public, anon, authenticated, service_role;
grant execute on function public.moderate_tc_review(uuid, text, text, uuid, uuid[]) to authenticated;
