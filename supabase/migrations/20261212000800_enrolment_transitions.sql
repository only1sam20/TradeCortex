grant select (auth_user_id) on academy.profiles to tradecortex_admission_admin;
grant execute on function academy.verified_auth_email(uuid) to tradecortex_admission_admin;
grant update (state) on academy.enrolments to tradecortex_admission_admin;

create policy admissions_enrolment_transition on academy.enrolments for update to tradecortex_admission_admin
    using (state in ('active', 'paused') and (select academy.current_admission_founder()) is not null)
    with check (state in ('active', 'paused', 'ended') and (select academy.current_admission_founder()) is not null);
create policy admissions_enrolment_transition_activity on academy.admin_activity for insert to tradecortex_admission_admin
    with check (actor_kind = 'founder' and actor_profile_id = (select academy.current_admission_founder())
        and target_kind = 'enrolment' and action = 'enrolment.state_changed');

create function public.update_tc27_enrolment_state(p_id uuid, p_version text, p_state text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    target_profile uuid;
    linked_identity uuid;
    profile_email text;
    previous_state text;
    checked_at timestamptz;
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_state is null or p_state not in ('active', 'paused', 'ended') then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    -- Restoration locks the profile before the enrolment, matching the account setup lock order.
    if p_state = 'active' then
        select profile_id into target_profile from academy.enrolments where id = p_id;
        if not found then return jsonb_build_object('outcome', 'missing'); end if;
        select auth_user_id, email into linked_identity, profile_email
        from academy.profiles where id = target_profile for share;
    end if;

    select state into previous_state from academy.enrolments where id = p_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if academy.admission_enrolment_document(p_id) ->> 'version' is distinct from p_version then
        return jsonb_build_object('outcome', 'stale');
    end if;

    if not ((previous_state = 'active' and p_state in ('paused', 'ended'))
        or (previous_state = 'paused' and p_state in ('active', 'ended'))) then
        return jsonb_build_object('outcome', 'conflict');
    end if;
    if p_state = 'active' and (linked_identity is null
        or academy.verified_auth_email(linked_identity) is distinct from profile_email) then
        return jsonb_build_object('outcome', 'conflict');
    end if;

    checked_at := clock_timestamp();
    update academy.enrolments set state = p_state, state_changed_at = checked_at where id = p_id;
    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, previous_state, new_state)
    values (founder, 'founder', 'enrolment.state_changed', 'enrolment', p_id, previous_state, p_state);

    if p_state in ('paused', 'ended') then
        with flagged as (
            update academy.telegram_memberships set state = 'removal_due', changed_at = checked_at, changed_by = founder
            where enrolment_id = p_id and state = 'approved'
            returning class_group_id
        )
        insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id,
            previous_state, new_state)
        select founder, 'founder', 'telegram.removal_due', 'enrolment', p_id, class_group_id, 'approved', 'removal_due'
        from flagged;
    end if;

    return jsonb_build_object('outcome', 'updated', 'entry', academy.admission_enrolment_document(p_id));
end;
$$;

grant create on schema public to tradecortex_admission_admin;
alter function public.update_tc27_enrolment_state(uuid, text, text) owner to tradecortex_admission_admin;
revoke create on schema public from tradecortex_admission_admin;
revoke all on function public.update_tc27_enrolment_state(uuid, text, text) from public, anon, authenticated, service_role;
grant execute on function public.update_tc27_enrolment_state(uuid, text, text) to authenticated;
