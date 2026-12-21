create role tradecortex_student_community nologin noinherit nobypassrls;
create role tradecortex_community_grant nologin noinherit nobypassrls;
grant tradecortex_student_community, tradecortex_community_grant to postgres;
grant usage on schema academy, public to tradecortex_student_community, tradecortex_community_grant;

grant execute on function academy.current_auth_subject(), academy.verified_auth_email(uuid)
    to tradecortex_student_community;
grant execute on function academy.current_admission_founder(), academy.admission_timestamp(timestamptz)
    to tradecortex_community_grant;

grant select (id, auth_user_id, email) on academy.profiles to tradecortex_student_community;
grant select (id, profile_id, cohort_id, state) on academy.enrolments to tradecortex_student_community;
grant select (id, code, name, time_zone) on academy.cohorts to tradecortex_student_community;
grant select (id, cohort_id, join_request_url, retired_at) on academy.telegram_class_groups to tradecortex_student_community;
grant select (enrolment_id, class_group_id, state) on academy.telegram_memberships to tradecortex_student_community;
grant select (code, invite_url) on academy.community_groups to tradecortex_student_community;
grant select (profile_id, community_code, eligible_at, invite_issued_at), update (invite_issued_at)
    on academy.lifetime_entitlements to tradecortex_student_community;

grant select (id) on academy.profiles to tradecortex_community_grant;
grant select (profile_id) on academy.enrolments to tradecortex_community_grant;
grant select (code) on academy.community_groups to tradecortex_community_grant;
grant select (profile_id, community_code, eligible_at, invite_issued_at),
    insert (profile_id, community_code, eligible_at, granted_by)
    on academy.lifetime_entitlements to tradecortex_community_grant;
grant insert on academy.admin_activity to tradecortex_student_community, tradecortex_community_grant;

create policy student_community_profile on academy.profiles for select to tradecortex_student_community
    using (auth_user_id = (select academy.current_auth_subject())
        and email = (select academy.verified_auth_email(academy.current_auth_subject())));
create policy student_community_enrolments on academy.enrolments for select to tradecortex_student_community
    using (profile_id in (select id from academy.profiles));
create policy student_community_cohorts on academy.cohorts for select to tradecortex_student_community
    using (id in (select cohort_id from academy.enrolments));
create policy student_community_current_groups on academy.telegram_class_groups for select to tradecortex_student_community
    using (retired_at is null and cohort_id in (select id from academy.cohorts));
create policy student_community_memberships on academy.telegram_memberships for select to tradecortex_student_community
    using (enrolment_id in (select id from academy.enrolments)
        and class_group_id in (select id from academy.telegram_class_groups));
create policy student_community_grant on academy.lifetime_entitlements for select to tradecortex_student_community
    using (community_code = 'mentees_general' and profile_id in (select id from academy.profiles));
create policy student_community_group on academy.community_groups for select to tradecortex_student_community
    using (code = 'mentees_general' and code in (
        select community_code from academy.lifetime_entitlements where eligible_at <= statement_timestamp()));
create policy student_community_first_issue on academy.lifetime_entitlements for update to tradecortex_student_community
    using (community_code = 'mentees_general' and profile_id in (select id from academy.profiles)
        and eligible_at <= statement_timestamp() and invite_issued_at is null)
    with check (community_code = 'mentees_general' and profile_id in (select id from academy.profiles)
        and invite_issued_at = statement_timestamp());
create policy student_community_activity on academy.admin_activity for insert to tradecortex_student_community
    with check (actor_kind = 'system' and actor_profile_id = target_id
        and target_id in (select id from academy.profiles)
        and action = 'community.invite_issued' and target_kind = 'profile');

create policy founder_community_profile on academy.profiles for select to tradecortex_community_grant
    using ((select academy.current_admission_founder()) is not null);
create policy founder_community_approval on academy.enrolments for select to tradecortex_community_grant
    using ((select academy.current_admission_founder()) is not null);
create policy founder_community_group on academy.community_groups for select to tradecortex_community_grant
    using (code = 'mentees_general' and (select academy.current_admission_founder()) is not null);
create policy founder_community_read on academy.lifetime_entitlements for select to tradecortex_community_grant
    using (community_code = 'mentees_general' and (select academy.current_admission_founder()) is not null);
create policy founder_community_create on academy.lifetime_entitlements for insert to tradecortex_community_grant
    with check (community_code = 'mentees_general' and granted_by = (select academy.current_admission_founder())
        and profile_id in (select enrolment.profile_id from academy.enrolments as enrolment));
create policy founder_community_activity on academy.admin_activity for insert to tradecortex_community_grant
    with check (actor_kind = 'founder' and actor_profile_id = (select academy.current_admission_founder())
        and action = 'community.entitlement_granted' and target_kind = 'profile');

grant execute on function academy.valid_tc_telegram_invite(text) to tradecortex_student_community;

create function public.read_tc27_student_dashboard() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    if not exists (select 1 from academy.profiles) then return jsonb_build_object('outcome', 'unavailable'); end if;
    return (with learner_cohorts as (
        select cohort.code, cohort.name, cohort.time_zone, enrolment.state,
            coalesce(membership.state, 'request_needed') as telegram_state,
            academy.valid_tc_telegram_invite(class_group.join_request_url) as class_invite_configured
        from academy.enrolments as enrolment
        join academy.cohorts as cohort on cohort.id = enrolment.cohort_id
        left join academy.telegram_class_groups as class_group
            on class_group.cohort_id = cohort.id and class_group.retired_at is null
        left join academy.telegram_memberships as membership
            on membership.enrolment_id = enrolment.id and membership.class_group_id = class_group.id
    ) select jsonb_build_object(
        'outcome', 'ok',
        'dashboard', jsonb_build_object(
            'cohorts', (
                select coalesce(jsonb_agg(jsonb_build_object(
                    'code', code, 'name', name, 'timeZone', time_zone, 'state', state, 'telegramState', telegram_state
                ) order by code), '[]'::jsonb)
                from learner_cohorts
            ),
            'communityInviteAvailable', exists (
                select 1 from academy.community_groups
                where code = 'mentees_general' and academy.valid_tc_telegram_invite(invite_url)
            )
        ),
        'joinableCohortCodes', (
            select coalesce(jsonb_agg(code order by code), '[]'::jsonb) from learner_cohorts
            where state = 'active' and class_invite_configured
                and telegram_state in ('request_needed', 'awaiting_approval', 'removed')
        )
    ));
end;
$$;

create function public.issue_tc27_community_invite() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    student uuid;
    destination text;
    checked_at timestamptz := statement_timestamp();
begin
    select id into student from academy.profiles;
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;
    select invite_url into destination from academy.community_groups
    where code = 'mentees_general' and academy.valid_tc_telegram_invite(invite_url);
    if not found then return jsonb_build_object('outcome', 'not_ready'); end if;

    update academy.lifetime_entitlements set invite_issued_at = checked_at
    where profile_id = student and community_code = 'mentees_general'
        and eligible_at <= checked_at and invite_issued_at is null;
    if found then
        insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, new_state)
        values (student, 'system', 'community.invite_issued', 'profile', student, 'issued');
    end if;
    return jsonb_build_object('outcome', 'available', 'location', destination);
end;
$$;

create function public.grant_tc27_community_entitlement(p_profile_id uuid, p_eligible_at timestamptz) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    existing record;
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_eligible_at is null or not isfinite(p_eligible_at) then return jsonb_build_object('outcome', 'invalid'); end if;
    if not exists (select 1 from academy.profiles where id = p_profile_id) then
        return jsonb_build_object('outcome', 'missing');
    end if;
    if not exists (select 1 from academy.enrolments where profile_id = p_profile_id)
        or not exists (select 1 from academy.community_groups where code = 'mentees_general') then
        return jsonb_build_object('outcome', 'conflict');
    end if;

    insert into academy.lifetime_entitlements (profile_id, community_code, eligible_at, granted_by)
    values (p_profile_id, 'mentees_general', p_eligible_at, founder)
    on conflict (profile_id, community_code) do nothing;
    if found then
        insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, new_state)
        values (founder, 'founder', 'community.entitlement_granted', 'profile', p_profile_id, 'granted');
    end if;

    select eligible_at, invite_issued_at into existing from academy.lifetime_entitlements
    where profile_id = p_profile_id and community_code = 'mentees_general';
    if not found or existing.eligible_at is distinct from p_eligible_at then
        return jsonb_build_object('outcome', 'conflict');
    end if;
    return jsonb_build_object('outcome', 'ok', 'entitlement', jsonb_build_object(
        'profileId', p_profile_id, 'eligibleAt', academy.admission_timestamp(existing.eligible_at),
        'inviteIssuedAt', academy.admission_timestamp(existing.invite_issued_at)
    ));
end;
$$;

grant create on schema public to tradecortex_student_community, tradecortex_community_grant;
alter function public.read_tc27_student_dashboard() owner to tradecortex_student_community;
alter function public.issue_tc27_community_invite() owner to tradecortex_student_community;
alter function public.grant_tc27_community_entitlement(uuid, timestamptz) owner to tradecortex_community_grant;
revoke create on schema public from tradecortex_student_community, tradecortex_community_grant;
revoke all on function public.read_tc27_student_dashboard(), public.issue_tc27_community_invite(),
    public.grant_tc27_community_entitlement(uuid, timestamptz) from public, anon, authenticated, service_role;
grant execute on function public.read_tc27_student_dashboard(), public.issue_tc27_community_invite(),
    public.grant_tc27_community_entitlement(uuid, timestamptz) to authenticated;
