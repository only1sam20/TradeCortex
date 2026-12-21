"use client";

import { useRef, useState, type FormEvent } from "react";
import type { AdminEnrolment } from "@/lib/server/admissions";
import { enrolmentLabels } from "@/lib/enrolments";
import { useHydrated } from "@/lib/use-hydrated";
import { readWatDateTime, writeWatDateTime } from "@/lib/wat";
import fields from "@/components/account.module.css";
import styles from "../../enquiries/inbox.module.css";

type Replay = AdminEnrolment["replayEntitlement"];
type Membership = AdminEnrolment["memberships"][number];
type MembershipWrite = { groupId: string; state: "approved" | "removed" };
type Change =
  | { route: "state"; body: { state: "active" | "paused" | "ended" } }
  | { route: "telegram-membership"; body: MembershipWrite }
  | { route: "replay-entitlement"; body: Replay };
type Notice = { text: string; error?: true; reload?: true; area?: "state" };

const replayLabels: Record<Replay["state"], string> = {
  pending: "Pending", revoked: "Revoked", time_limited: "Time-limited", open_ended: "Open-ended",
};
const groupLabels: Record<Membership["state"], string> = {
  request_needed: "Request needed", awaiting_approval: "Awaiting approval", approved: "Approved",
  removal_due: "Removal due", removed: "Removed",
};
const conflictMessage: Record<Change["route"], string> = {
  state: "This change is unavailable for the current enrolment or linked student account.",
  "replay-entitlement": "This grant is unavailable for the current enrolment or replay policy.",
  "telegram-membership": "This Telegram decision is unavailable for the current enrolment or group.",
};

function dateValue(value: string, saved: string | null) {
  return saved && writeWatDateTime(saved) === value ? saved : readWatDateTime(value);
}

function changeError(status: number, route: Change["route"]): Notice {
  if (status === 401) return { error: true, text: "Sign in again to manage student access." };
  if (status === 403) return { error: true, text: "Verify founder access in the Admin Dashboard." };
  if (status === 404 || status === 412 || status === 428) {
    return { error: true, reload: true, text: "The enrolment changed. Reload its current settings before saving." };
  }
  if (status === 409) return { error: true, text: conflictMessage[route] };
  if (status === 422) return { error: true, text: "Check the selected access settings and dates." };
  if (status === 429) return { error: true, text: "Too many requests. Try again shortly." };
  return { error: true, text: "The access settings could not be saved. Try again." };
}

export function StudentAccessControls({ initial, initialTag }: {
  initial: AdminEnrolment;
  initialTag: string;
}) {
  const [entry, setEntry] = useState(initial);
  const [tag, setTag] = useState(initialTag);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [busy, setBusy] = useState(false);
  const [confirmEnd, setConfirmEnd] = useState(false);
  const [replayMode, setReplayMode] = useState(initial.replayEntitlement.state);
  const [starts, setStarts] = useState(writeWatDateTime(initial.replayEntitlement.startsAt ?? null));
  const [ends, setEnds] = useState(writeWatDateTime(initial.replayEntitlement.endsAt ?? null));
  const inFlight = useRef(false);
  const ready = useHydrated();
  const disabled = !ready || busy || Boolean(notice?.reload);

  async function save(change: Change) {
    if (inFlight.current || disabled) return;
    inFlight.current = true;
    setBusy(true);
    setNotice(null);
    const stateChange = change.route === "state";
    const area = stateChange ? "state" : undefined;
    const endpoint = '/api/v1/admin/enrolments/' + entry.id;
    try {
      const response = await fetch(stateChange ? endpoint : endpoint + "/" + change.route, {
        method: stateChange ? "PATCH" : "PUT", headers: { "Content-Type": "application/json", "If-Match": tag },
        body: JSON.stringify(change.body),
      });
      if (response.status !== 200) {
        setNotice({ ...changeError(response.status, change.route), area });
        return;
      }
      const updated: AdminEnrolment = await response.json();
      const nextTag = response.headers.get("ETag");
      if (updated.id !== entry.id || !nextTag || !updated.replayEntitlement || !Array.isArray(updated.memberships)) {
        setNotice({ error: true, reload: true, area, text: "Reload the enrolment to confirm its saved settings." });
        return;
      }
      setEntry(updated);
      setTag(nextTag);
      if (stateChange) {
        setConfirmEnd(false);
        setNotice({ area, text: `Enrolment status updated to ${enrolmentLabels[updated.state].toLowerCase()}.` });
      } else {
        setNotice({ text: change.route === "telegram-membership" ? "Telegram membership recorded." : "Replay access saved." });
      }
    } catch {
      setNotice({ ...changeError(500, change.route), area });
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  function saveReplay(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (replayMode === "pending" || replayMode === "revoked") {
      void save({ route: "replay-entitlement", body: { state: replayMode } });
      return;
    }
    const startsAt = dateValue(starts, entry.replayEntitlement.startsAt ?? null);
    const endsAt = replayMode === "time_limited" ? dateValue(ends, entry.replayEntitlement.endsAt ?? null) : null;
    if (!startsAt || (replayMode === "time_limited" && !endsAt)) {
      setNotice({ error: true, text: "Enter valid dates and times in WAT." });
      return;
    }
    const body: Replay = endsAt ? { state: "time_limited", startsAt, endsAt } : { state: "open_ended", startsAt };
    void save({ route: "replay-entitlement", body });
  }

  const currentGroup = entry.currentClassGroupId;
  const groups = entry.memberships.map(({ groupId, state }) => ({ groupId, state }));
  if (currentGroup && !groups.some(({ groupId }) => groupId === currentGroup)) {
    groups.unshift({ groupId: currentGroup, state: "request_needed" });
  }
  const editReplay = entry.state === "active" || entry.state === "paused";
  const showStart = replayMode === "time_limited" || replayMode === "open_ended";
  const noticeContent = notice && (
    <>
      <p className={notice.error ? styles.error : undefined} role={notice.error ? "alert" : "status"}>{notice.text}</p>
      {notice.reload && <button type="button" className="button button-outline" onClick={() => window.location.reload()}>Reload enrolment</button>}
    </>
  );
  return (
    <>
      <section className={styles.panel} aria-labelledby="enrolment-state-heading" aria-busy={busy}>
        <h2 id="enrolment-state-heading">Class access</h2>
        <dl className={styles.meta}>
          <div><dt>Enrolment status</dt><dd>{enrolmentLabels[entry.state]}</dd></div>
        </dl>
        {editReplay && (
          <>
            {confirmEnd ? (
              <>
                <p>Ending permanently closes this enrolment and stops lesson and replay access.</p>
                <div className={styles.actions}>
                  <button type="button" className="button button-primary" disabled={disabled}
                    onClick={() => save({ route: "state", body: { state: "ended" } })}>Confirm end access</button>
                  <button type="button" className="button button-outline" disabled={busy}
                    onClick={() => setConfirmEnd(false)}>Cancel</button>
                </div>
              </>
            ) : (
              <div className={styles.actions}>
                {entry.state === "active" ? (
                  <button type="button" className="button button-outline" disabled={disabled}
                    onClick={() => save({ route: "state", body: { state: "paused" } })}>Pause class access</button>
                ) : (
                  <button type="button" className="button button-outline" disabled={disabled}
                    onClick={() => save({ route: "state", body: { state: "active" } })}>Restore class access</button>
                )}
                <button type="button" className="button button-outline" disabled={disabled}
                  onClick={() => setConfirmEnd(true)}>End class access</button>
              </div>
            )}
          </>
        )}
        {notice?.area === "state" && noticeContent}
      </section>
      <section className={styles.panel} aria-labelledby="telegram-membership-heading" aria-busy={busy}>
        <h2 id="telegram-membership-heading">Telegram membership</h2>
        {groups.length > 0 ? (
          <>
            <p>Record approval or removal after you confirm it in Telegram.</p>
            <ul className={styles.entries}>
              {groups.map(({ groupId, state }) => {
                const current = groupId === currentGroup;
                return (
                  <li key={groupId} className={styles.panel}>
                    <p><strong>{current ? "Current class group" : "Previous class group"}</strong></p>
                    <p>{groupLabels[state]} · <code>{groupId}</code></p>
                    <div className={styles.actions}>
                      {current && entry.state === "active" && state !== "approved" && (
                        <button type="button" className="button button-outline" disabled={disabled}
                          onClick={() => save({ route: "telegram-membership", body: { groupId, state: "approved" } })}>
                          Record approval
                        </button>
                      )}
                      {state !== "removed" && state !== "request_needed" && (
                        <button type="button" className="button button-outline" disabled={disabled}
                          aria-label={`Record removal for group ${groupId}`}
                          onClick={() => save({ route: "telegram-membership", body: { groupId, state: "removed" } })}>
                          Record removal
                        </button>
                      )}
                    </div>
                  </li>
                );
              })}
            </ul>
          </>
        ) : <p>No private class group is configured for this cohort.</p>}
      </section>
      <section className={styles.panel} aria-labelledby="replay-entitlement-heading">
        <h2 id="replay-entitlement-heading">Replay access</h2>
        <dl className={styles.meta}>
          <div><dt>Saved status</dt><dd>{replayLabels[entry.replayEntitlement.state]}</dd></div>
          {entry.replayEntitlement.startsAt && <div><dt>Starts</dt><dd>{writeWatDateTime(entry.replayEntitlement.startsAt).replace("T", " ")} WAT</dd></div>}
          {entry.replayEntitlement.endsAt && <div><dt>Ends</dt><dd>{writeWatDateTime(entry.replayEntitlement.endsAt).replace("T", " ")} WAT</dd></div>}
        </dl>
        {editReplay && (
          <form className={fields.form} onSubmit={saveReplay} aria-busy={busy || !ready}>
            <label className={fields.field}>
              Access status
              <select value={replayMode} onChange={(event) => setReplayMode(event.currentTarget.value as Replay["state"])} disabled={disabled}>
                {Object.entries(replayLabels).map(([state, label]) => (
                  <option key={state} value={state}
                    disabled={entry.state !== "active" && (state === "time_limited" || state === "open_ended")}>
                    {label}
                  </option>
                ))}
              </select>
            </label>
            {showStart && (
              <label className={fields.field}>Starts at (WAT)
                <input type="datetime-local" required value={starts} onChange={(event) => setStarts(event.currentTarget.value)} disabled={disabled} />
              </label>
            )}
            {replayMode === "time_limited" && (
              <label className={fields.field}>Ends at (WAT)
                <input type="datetime-local" required value={ends} onChange={(event) => setEnds(event.currentTarget.value)} disabled={disabled} />
              </label>
            )}
            <button type="submit" className="button button-primary" disabled={disabled || (entry.state !== "active" && showStart)}>
              Save replay access
            </button>
          </form>
        )}
        {notice?.area !== "state" && noticeContent}
      </section>
    </>
  );
}
