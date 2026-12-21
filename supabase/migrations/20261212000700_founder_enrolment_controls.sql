alter table academy.cohorts
    add column allow_open_ended_replay boolean not null default false;

grant select (allow_open_ended_replay), update (allow_open_ended_replay)
    on academy.cohorts to tradecortex_admission_admin;
grant update (retired_at) on academy.telegram_class_groups to tradecortex_admission_admin;
grant update (replay_state, replay_from, replay_until) on academy.enrolments to tradecortex_admission_admin;
grant insert (enrolment_id, class_group_id, cohort_id, state, changed_at, changed_by), update (state, changed_at, changed_by)
    on academy.telegram_memberships to tradecortex_admission_admin;

-- These policies permit row locks while keeping the group and policy settings read-only to these RPCs.
create policy admissions_replay_policy_lock on academy.cohorts for update to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null) with check (false);
create policy admissions_class_group_lock on academy.telegram_class_groups for update to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null) with check (false);

create policy admissions_replay_entitlement on academy.enrolments for update to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null)
    with check ((select academy.current_admission_founder()) is not null
        and (state = 'active' or replay_state in ('pending', 'revoked')));
create policy admissions_membership_insert on academy.telegram_memberships for insert to tradecortex_admission_admin
    with check (changed_by = (select academy.current_admission_founder()) and state in ('approved', 'removed'));
create policy admissions_membership_update on academy.telegram_memberships for update to tradecortex_admission_admin
    using ((select academy.current_admission_founder()) is not null)
    with check (changed_by = (select academy.current_admission_founder()) and state in ('approved', 'removed', 'removal_due'));
create policy admissions_access_activity on academy.admin_activity for insert to tradecortex_admission_admin
    with check (actor_kind = 'founder' and actor_profile_id = (select academy.current_admission_founder())
        and target_kind = 'enrolment'
        and action in ('telegram.membership_recorded', 'telegram.removal_due', 'enrolment.replay_entitlement_set'));

create function public.set_tc27_telegram_membership(p_id uuid, p_version text, p_group_id uuid, p_state text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    target record;
    group_retired_at timestamptz;
    current_entry jsonb;
    previous_state text;
    checked_at timestamptz;
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_group_id is null or p_state is null or p_state not in ('approved', 'removed') then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    select cohort_id, state into target from academy.enrolments where id = p_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    current_entry := academy.admission_enrolment_document(p_id);
    if current_entry ->> 'version' is distinct from p_version then
        return jsonb_build_object('outcome', 'stale');
    end if;

    select retired_at into group_retired_at from academy.telegram_class_groups
    where id = p_group_id and cohort_id = target.cohort_id for share;
    if not found or (p_state = 'approved' and (target.state <> 'active' or group_retired_at is not null)) then
        return jsonb_build_object('outcome', 'conflict');
    end if;

    select state into previous_state from academy.telegram_memberships
    where enrolment_id = p_id and class_group_id = p_group_id for update;
    if previous_state is not distinct from p_state then
        return jsonb_build_object('outcome', 'updated', 'entry', current_entry);
    end if;

    checked_at := clock_timestamp();
    insert into academy.telegram_memberships (enrolment_id, class_group_id, cohort_id, state, changed_at, changed_by)
    values (p_id, p_group_id, target.cohort_id, p_state, checked_at, founder)
    on conflict (enrolment_id, class_group_id) do update
    set state = p_state, changed_at = checked_at, changed_by = founder;

    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id,
        previous_state, new_state)
    values (founder, 'founder', 'telegram.membership_recorded', 'enrolment', p_id, p_group_id, previous_state, p_state);

    return jsonb_build_object('outcome', 'updated', 'entry', academy.admission_enrolment_document(p_id));
end;
$$;

create function public.set_tc27_replay_entitlement(p_id uuid, p_version text, p_state text,
    p_starts_at timestamptz, p_ends_at timestamptz) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    target record;
    current_entry jsonb;
    open_ended_allowed boolean;
    checked_at timestamptz;
begin
    if founder is null then raise insufficient_privilege; end if;
    if not coalesce(
        (p_state in ('pending', 'revoked') and p_starts_at is null and p_ends_at is null)
        or (p_state = 'time_limited' and isfinite(p_starts_at) and isfinite(p_ends_at) and p_starts_at < p_ends_at)
        or (p_state = 'open_ended' and isfinite(p_starts_at) and p_ends_at is null),
        false) then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    select cohort_id, state, replay_state, replay_from, replay_until into target
    from academy.enrolments where id = p_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    current_entry := academy.admission_enrolment_document(p_id);
    if current_entry ->> 'version' is distinct from p_version then
        return jsonb_build_object('outcome', 'stale');
    end if;
    if p_state in ('time_limited', 'open_ended') and target.state <> 'active' then
        return jsonb_build_object('outcome', 'conflict');
    end if;
    if p_state = 'open_ended' then
        select allow_open_ended_replay into open_ended_allowed from academy.cohorts
        where id = target.cohort_id for share;
        if open_ended_allowed is not true then return jsonb_build_object('outcome', 'conflict'); end if;
    end if;

    if (target.replay_state, target.replay_from, target.replay_until) is not distinct from
        (p_state, p_starts_at, p_ends_at) then
        return jsonb_build_object('outcome', 'updated', 'entry', current_entry);
    end if;

    checked_at := clock_timestamp();
    update academy.enrolments set replay_state = p_state, replay_from = p_starts_at, replay_until = p_ends_at
    where id = p_id;
    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id,
        previous_state, new_state)
    values (founder, 'founder', 'enrolment.replay_entitlement_set', 'enrolment', p_id, target.replay_state, p_state);

    if target.replay_state in ('time_limited', 'open_ended') and target.replay_from <= checked_at
        and (p_state = 'revoked' or (p_state = 'time_limited' and p_ends_at <= checked_at)) then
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
alter function public.set_tc27_telegram_membership(uuid, text, uuid, text) owner to tradecortex_admission_admin;
alter function public.set_tc27_replay_entitlement(uuid, text, text, timestamptz, timestamptz) owner to tradecortex_admission_admin;
revoke create on schema public from tradecortex_admission_admin;

revoke all on function public.set_tc27_telegram_membership(uuid, text, uuid, text),
    public.set_tc27_replay_entitlement(uuid, text, text, timestamptz, timestamptz)
    from public, anon, authenticated, service_role;
grant execute on function public.set_tc27_telegram_membership(uuid, text, uuid, text),
    public.set_tc27_replay_entitlement(uuid, text, text, timestamptz, timestamptz)
    to authenticated;
